import Combine
import Foundation

@MainActor
final class UsageStatsStore: ObservableObject {
    static let shared = UsageStatsStore(
        storageURL: RuntimeEnvironment.isRunningTests
            ? FileManager.default.temporaryDirectory.appendingPathComponent("voqora-usage-\(UUID().uuidString).json")
            : nil
    )

    @Published private(set) var ledger = UsageLedger() {
        didSet { ledgerRevision += 1 }
    }

    @Published private(set) var persistenceError: String?

    let calendar: Calendar
    private let storageURL: URL
    private let saveDelay: Duration
    private var saveTask: Task<Void, Never>?
    private var listeningBookID: String?
    private var lastListeningTick: Date?
    private var pendingListening: Double = 0
    private var isErased = false
    private var ledgerRevision = 0
    private var aggregateCache: [StatsRange: CachedAggregates] = [:]
    private(set) var aggregateBuildCount = 0
    #if DEBUG
        private(set) var isDemo = false
    #endif
    static let maxTickGap: TimeInterval = 5
    static let listeningCommitSeconds: Double = 15

    private struct CachedAggregates {
        let revision: Int
        let day: Date
        let value: StatsAggregates
    }

    private static func defaultStorageURL() -> URL {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.himudigonda.Voqora"
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(bundleID)
            .appendingPathComponent("usage-stats.json")
    }

    init(storageURL: URL? = nil, calendar: Calendar = .current, saveDelay: Duration = .seconds(2)) {
        self.storageURL = storageURL ?? Self.defaultStorageURL()
        self.calendar = calendar
        self.saveDelay = saveDelay
        #if DEBUG
            if UsageStatsDemo.isRequested, !RuntimeEnvironment.isRunningTests {
                isDemo = true
                ledger = UsageStatsDemo.ledger(now: Date(), calendar: calendar, variant: UsageStatsDemo.variant ?? .full)
                return
            }
        #endif
        load()
    }

    func aggregates(for range: StatsRange, now: Date = Date()) -> StatsAggregates {
        let day = calendar.startOfDay(for: now)
        if let cached = aggregateCache[range], cached.revision == ledgerRevision, cached.day == day {
            return cached.value
        }
        aggregateBuildCount += 1
        let value = StatsAggregates.make(ledger: ledger, range: range, now: now, calendar: calendar)
        aggregateCache[range] = CachedAggregates(revision: ledgerRevision, day: day, value: value)
        return value
    }

    func recordSpeech(text: String, voice: String, speed: Double, audioSeconds: Double, run: SpeechRun? = nil, at date: Date = Date()) {
        mutate { $0.recordSpeech(SpeechSample(text: text, voice: voice, speed: speed, audioSeconds: audioSeconds), run: run, at: date, calendar: calendar) }
    }

    func recordSpeechFailure(engine: String, at date: Date = Date()) {
        mutate { $0.recordSpeechFailure(engine: engine, at: date, calendar: calendar) }
    }

    func recordRelay(client: String, at date: Date = Date()) {
        mutate { $0.recordRelay(client: client, at: date, calendar: calendar) }
    }

    func recordDictation(_ session: DictationSession, at date: Date = Date()) {
        mutate { $0.recordDictation(session, at: date, calendar: calendar) }
    }

    func recordDictationCancelled(at date: Date = Date()) {
        mutate { $0.recordDictationCancelled(at: date, calendar: calendar) }
    }

    func importDictationHistoryIfNeeded(_ transcripts: [DictationTranscript]) {
        guard !ledger.importedDictation else { return }
        mutate { $0.importDictationHistory(transcripts, calendar: calendar) }
    }

    func recordRecoveredDictation(_ transcript: DictationTranscript) {
        guard ledger.importedDictation else { return }
        let language = transcript.localeIdentifier.flatMap { Locale(identifier: $0).language.languageCode?.identifier }
        recordDictation(
            DictationSession(text: transcript.text, seconds: nil, outcome: "recovered", language: language, app: nil, tidied: false),
            at: transcript.createdAt
        )
    }

    func recordAI(_ run: AIRun, at date: Date = Date()) {
        mutate { $0.recordAI(run, at: date, calendar: calendar) }
    }

    func recordBookGenerated(chapters: Int, audioSeconds: Double, renderSeconds: Double, at date: Date = Date()) {
        mutate { $0.recordBookGenerated(chapters: chapters, audioSeconds: audioSeconds, renderSeconds: renderSeconds, at: date, calendar: calendar) }
    }

    func recordBookFinished(at date: Date = Date()) {
        mutate { $0.recordBookFinished(at: date, calendar: calendar) }
    }

    func recordPodcastScript(at date: Date = Date()) {
        mutate { $0.recordPodcastScript(at: date, calendar: calendar) }
    }

    func recordPodcastRender(speakers: Int, audioSeconds: Double, at date: Date = Date()) {
        mutate { $0.recordPodcastRender(speakers: speakers, audioSeconds: audioSeconds, at: date, calendar: calendar) }
    }

    func recordM4BExport(at date: Date = Date()) {
        mutate { $0.recordM4BExport(at: date, calendar: calendar) }
    }

    func recordImport(kind: String, at date: Date = Date()) {
        mutate { $0.recordImport(kind: kind, at: date, calendar: calendar) }
    }

    func recordExport(at date: Date = Date()) {
        mutate { $0.recordExport(at: date, calendar: calendar) }
    }

    func recordDocumentAdded(pages: Int, at date: Date = Date()) {
        mutate { $0.recordDocumentAdded(pages: pages, at: date, calendar: calendar) }
    }

    func recordLaunch(at date: Date = Date()) {
        mutate { $0.recordLaunch(at: date, calendar: calendar) }
    }

    func importHistoryIfNeeded(_ entries: [HistoryEntry]) {
        guard !ledger.importedHistory else { return }
        mutate { $0.importHistory(entries, calendar: calendar) }
    }

    func listeningTick(bookID: String?, isPlaying: Bool, now: Date = Date()) {
        if let bookID, bookID == listeningBookID, let last = lastListeningTick {
            let delta = now.timeIntervalSince(last)
            if delta > 0, delta <= Self.maxTickGap {
                pendingListening += delta
            }
        }
        if bookID != listeningBookID || !isPlaying || pendingListening >= Self.listeningCommitSeconds {
            commitListening(at: now)
        }
        listeningBookID = isPlaying ? bookID : nil
        lastListeningTick = isPlaying && bookID != nil ? now : nil
    }

    func commitListening(at date: Date = Date()) {
        guard let bookID = listeningBookID, pendingListening > 0 else {
            pendingListening = 0
            return
        }
        let seconds = pendingListening
        pendingListening = 0
        mutate { $0.recordListening(bookID: bookID, seconds: seconds, at: date, calendar: calendar) }
    }

    func reset() {
        #if DEBUG
            if isDemo {
                return
            }
        #endif
        listeningBookID = nil
        lastListeningTick = nil
        pendingListening = 0
        ledger = UsageLedger(importedHistory: true, importedDictation: true)
        saveNow()
    }

    func eraseAll() throws {
        #if DEBUG
            if isDemo {
                return
            }
        #endif
        saveTask?.cancel()
        saveTask = nil
        listeningBookID = nil
        lastListeningTick = nil
        pendingListening = 0
        ledger = UsageLedger()
        persistenceError = nil
        isErased = true
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        try FileManager.default.removeItem(at: storageURL)
    }

    func resumeAfterFailedErase() {
        isErased = false
    }

    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        guard !isErased else { return }
        #if DEBUG
            if isDemo {
                return
            }
        #endif
        do {
            try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(ledger).write(to: storageURL, options: .atomic)
            persistenceError = nil
        } catch {
            persistenceError = "Stats could not be saved on this Mac."
        }
    }

    private func mutate(_ change: (inout UsageLedger) -> Void) {
        guard !isErased else { return }
        #if DEBUG
            if isDemo {
                return
            }
        #endif
        change(&ledger)
        scheduleSave()
    }

    private func scheduleSave() {
        #if DEBUG
            if isDemo {
                return
            }
        #endif
        guard saveTask == nil else { return }
        let delay = saveDelay
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.saveTask = nil
            self?.saveNow()
        }
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            ledger = try decoder.decode(UsageLedger.self, from: Data(contentsOf: storageURL))
        } catch {
            let backup = storageURL.deletingPathExtension()
                .appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: storageURL, to: backup)
            persistenceError = "Earlier stats could not be read. New activity is still counted."
        }
    }
}
