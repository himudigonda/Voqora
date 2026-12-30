import Combine
import CryptoKit
import SwiftUI

func sha256Hex(_ input: String) -> String {
    let digest = SHA256.hash(data: Data(input.utf8))
    return digest.map { String(format: "%02x", $0) }.joined()
}

@MainActor
final class AudiobookViewModel: ObservableObject {
    let service: AudiobookService
    let audio: AudioService
    let providers: LLMProviderStore
    let localAudioURL: @MainActor (String) async throws -> URL

    @Published var books: [Audiobook] = []
    @Published var nowPlaying: Audiobook? = nil
    @Published var loadingError: String? = nil
    @Published var hasLoadedOnce: Bool = false
    @Published var loadFailed: Bool = false

    @Published var pendingSource: AudiobookImportSource? = nil
    @Published var pendingEstimate: AudiobookEstimateResponse? = nil
    @Published var uploadInProgress = false
    @Published var deletingAllBooks = false
    @Published var completionSummary: Audiobook? = nil

    struct QueuedUpload {
        var source: AudiobookImportSource
        var voice: String
        var speed: Double
        let engine: String
        var pauseScale: Double
        var delivery: SpeechDelivery?
        var title: String?
    }

    var observedProcessing: Set<String> = []

    struct ProviderFix: Identifiable, Equatable {
        let book: Audiobook
        let provider: LLMProvider?

        var id: String {
            "\(book.bookID)-\(provider?.rawValue ?? "add")"
        }
    }

    enum RetryPrompt: Identifiable, Equatable {
        case switchProvider(book: Audiobook, startedWith: LLMProvider, active: LLMProvider, startedWithConnected: Bool)
        case needsProvider(book: Audiobook, connected: [LLMProvider])

        var id: String {
            switch self {
            case let .switchProvider(book, _, _, _), let .needsProvider(book, _): book.bookID
            }
        }
    }

    enum RetryDecision: Equatable {
        case proceed(LLMProvider?)
        case confirmSwitch(startedWith: LLMProvider, active: LLMProvider, startedWithConnected: Bool)
        case needsProvider
    }

    @Published var providerFix: ProviderFix?
    @Published var resumeOffer: ProviderFix?
    @Published var retryPrompt: RetryPrompt?
    struct FixSnapshot {
        let connected: [LLMProvider]
        let credential: LLMCredential?
        let saveCount: Int
    }

    struct FinishedFix {
        let fix: ProviderFix
        let before: FixSnapshot
    }

    var finishedFix: FinishedFix?
    var startedFix: FixSnapshot?

    var uploadQueue: [QueuedUpload] = []
    var pendingUpload: QueuedUpload?
    var uploadGeneration = 0
    var estimateTask: Task<Void, Never>?

    @Published var toast: Toast? = nil
    var toastDismissTask: Task<Void, Never>?

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let message: String
        let kind: Kind
        enum Kind: Equatable { case error, info, success }
    }

    @AppStorage("defaultBookSpeed") var defaultBookSpeed: Double = 1.0
    @AppStorage("audiobookPlaybackRate") var playbackRate: Double = 1.0
    @AppStorage("defaultBookVoice") var defaultBookVoice: String = "af_bella" {
        didSet { objectWillChange.send() }
    }

    @AppStorage("defaultBookPauseScale") var defaultBookPauseScale: Double = PauseScale.standard
    @AppStorage("lastPlayedBookID") var lastPlayedBookID: String = ""

    @Published var startingProcessing: Bool = false

    @Published var processingState: [String: ProcessingStatus] = [:]
    var sseTasks: [String: Task<Void, Never>] = [:]
    var sseGeneration: [String: UUID] = [:]
    var refreshGeneration = 0
    var completionGeneration = 0

    var pollTask: Task<Void, Never>?

    @Published var transcriptState: TranscriptState = .idle
    let follower: TranscriptFollower
    var transcriptTask: Task<Void, Never>?

    enum TranscriptState: Equatable {
        case idle
        case loading
        case loaded
        case unavailable
    }

    @Published var libraryPath: [AudiobookRoute] = []
    @Published var chapters: [AudiobookSection] = []
    private(set) lazy var exports = AudiobookExportController(dependencies: .live(service: service, viewModel: self))

    @Published var isPlayerViewActive = false

    @Published var sleepTimerEndsAt: Date? = nil
    @Published var sleepUntilEndOfBook: Bool = false
    @Published var sleepAtEndOfSection: Bool = false
    var sleepTimerTask: Task<Void, Never>?

    private var completionObserver: AnyCancellable?
    private var resumePointSaver: AnyCancellable?
    private var sectionSleepObserver: AnyCancellable?
    private var listeningObservers: Set<AnyCancellable> = []

    let resumePoints: UserDefaults
    let subscribeToEvents: @MainActor (String) -> AsyncStream<[String: Any]>
    let listBooks: @MainActor () async throws -> [Audiobook]

    init(
        service: AudiobookService? = nil,
        audio: AudioService,
        providers: LLMProviderStore? = nil,
        resumePoints: UserDefaults = .standard,
        localAudioURL: (@MainActor (String) async throws -> URL)? = nil,
        subscribeToEvents: (@MainActor (String) -> AsyncStream<[String: Any]>)? = nil,
        listBooks: (@MainActor () async throws -> [Audiobook])? = nil
    ) {
        let resolvedService = service ?? AudiobookService()
        self.service = resolvedService
        self.audio = audio
        self.resumePoints = resumePoints
        self.providers = providers ?? LLMProviderStore()
        self.localAudioURL = localAudioURL ?? { bookID in
            try await resolvedService.ensureLocalAudio(for: bookID)
        }
        self.subscribeToEvents = subscribeToEvents ?? { bookID in resolvedService.subscribe(to: bookID) }
        self.listBooks = listBooks ?? { try await resolvedService.list() }
        follower = TranscriptFollower(audio: audio)
        completionObserver = audio.$playbackCompleted
            .filter(\.self)
            .sink { [weak self] _ in
                guard let self, let bookID = self.audio.completedSessionID else { return }
                self.resumePoints.set(finishedPosition(for: bookID), forKey: resumeKey(for: bookID))
                if lastPlayedBookID == bookID {
                    lastPlayedBookID = ""
                }
                if sleepUntilEndOfBook {
                    cancelSleepTimer()
                }
                MetricsService.shared.trackAudiobookPlay(
                    bookIDHash: sha256Hex(bookID),
                    secondsPlayed: self.audio.currentTime
                )
                UsageStatsStore.shared.recordBookFinished()
                MetricsService.shared.trackAudiobookFinished()
            }
        resumePointSaver = audio.$currentTime
            .throttle(for: .seconds(5), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in
                guard let self, audio.isPlaying else { return }
                saveResumePoint()
            }
        sectionSleepObserver = audio.$currentTime
            .sink { [weak self] time in
                guard let self, sleepAtEndOfSection, audio.isPlaying,
                      let book = nowPlaying, let end = sectionEnd(in: book), time >= end - 1
                else { return }
                pauseForSleep(fadeOverSeconds: 1)
            }
        audio.$currentTime
            .sink { [weak self] _ in self?.tickListening() }
            .store(in: &listeningObservers)
        audio.$isPlaying
            .removeDuplicates()
            .sink { [weak self] playing in self?.tickListening(isPlaying: playing) }
            .store(in: &listeningObservers)
    }

    private func tickListening(isPlaying: Bool? = nil) {
        UsageStatsStore.shared.listeningTick(bookID: nowPlaying?.bookID, isPlaying: isPlaying ?? audio.isPlaying)
    }

    static let missingProviderMessage = "Add an AI provider in Settings first."

    @Published var isLoadingAudio: Bool = false
    var playbackGeneration = 0
    var pendingPlaybackBookID: String?

    enum SleepDuration: String, Identifiable, CaseIterable {
        case fiveMinutes = "5m"
        case fifteenMinutes = "15m"
        case thirtyMinutes = "30m"
        case sixtyMinutes = "1h"
        case endOfSection = "End of section"
        case endOfBook = "End of book"

        var id: String {
            rawValue
        }

        var menuTitle: String {
            switch self {
            case .fiveMinutes: "5 Minutes"
            case .fifteenMinutes: "15 Minutes"
            case .thirtyMinutes: "30 Minutes"
            case .sixtyMinutes: "1 Hour"
            case .endOfSection: "End of Section"
            case .endOfBook: "End of Book"
            }
        }

        var seconds: TimeInterval? {
            switch self {
            case .fiveMinutes: 300
            case .fifteenMinutes: 900
            case .thirtyMinutes: 1800
            case .sixtyMinutes: 3600
            default: nil
            }
        }
    }
}
