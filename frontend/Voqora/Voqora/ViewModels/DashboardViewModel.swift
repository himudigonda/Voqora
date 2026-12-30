import ApplicationServices
import Combine
import Foundation
import KeyboardShortcuts
import SwiftUI

@MainActor
class DashboardViewModel: ObservableObject {
    private static let voiceDefaultsMigrationVersion = 7
    private static let voiceDefaultsMigrationKey = "voiceDefaultsMigrationVersion"

    private static let supportedVoiceIDs: Set<String> = Set(voiceCatalog.map(\.id))

    private static func isSupportedVoice(_ id: String) -> Bool {
        supportedVoiceIDs.contains(id) || VoiceBlendRules.isBlendID(id) || SpeechEngineID.isDownloadableEngineVoice(id)
    }

    static func applyVoiceDefaultsMigrationIfNeeded(defaults: UserDefaults = .standard) -> Bool {
        let needsReleaseMigration = defaults.integer(forKey: voiceDefaultsMigrationKey) < voiceDefaultsMigrationVersion
        let hasUnsupportedSelectedVoice = !isSupportedVoice(
            defaults.string(forKey: "selectedVoice") ?? "af_bella"
        )
        let hasUnsupportedBookVoice = !isSupportedVoice(
            defaults.string(forKey: "defaultBookVoice") ?? "af_bella"
        )

        guard needsReleaseMigration || hasUnsupportedSelectedVoice || hasUnsupportedBookVoice else {
            return false
        }

        if needsReleaseMigration || hasUnsupportedSelectedVoice {
            defaults.set("af_bella", forKey: "selectedVoice")
        }
        if needsReleaseMigration || hasUnsupportedBookVoice {
            defaults.set("af_bella", forKey: "defaultBookVoice")
        }
        if needsReleaseMigration {
            defaults.set(voiceDefaultsMigrationVersion, forKey: voiceDefaultsMigrationKey)
        }
        return true
    }

    private let backend: BackendService
    private let system: SystemService
    let audio: AudioService
    let speechInterrupts = SpeechInterruptSignal()
    private let history: HistoryManager
    private let defaults: UserDefaults

    @Published var status: AppStatus = .ready
    private var selectionFailuresByApp: [String: Int] = [:]
    @Published var isBackendOnline = false
    @Published var isBackendInitializing = true // Start as initializing
    @Published var isModelLoaded = false // The selected voice's engine is in memory
    private var lastPasteboardChangeCount = NSPasteboard.general.changeCount
    @Published private(set) var backendRecoveryMessage: String?
    @Published var selectedTab: String? = TabKey.home {
        didSet {
            if let canonical = TabKey.canonical(selectedTab), canonical != selectedTab {
                selectedTab = canonical
            }
        }
    }

    @Published var pendingCatalogEngine: String?

    @Published private(set) var actionFeedback: String?

    weak var audiobookVM: AudiobookViewModel?

    @Published private(set) var spokenText: String?
    let speechFollower: TranscriptFollower

    @Published var selectedVoice: String {
        didSet {
            defaults.set(selectedVoice, forKey: "selectedVoice")
        }
    }

    @AppStorage("autoDetectLanguage") var autoDetectLanguage = false
    @AppStorage("speechSpeed") var speechSpeed = 1.0 {
        didSet { objectWillChange.send() }
    }

    private(set) var clipSpeed = 1.0
    @AppStorage("speechVolume") var speechVolume = 1.0 {
        didSet { objectWillChange.send() }
    }

    @AppStorage("speechPauseScale") var speechPauseScale = PauseScale.standard {
        didSet { objectWillChange.send() }
    }

    @AppStorage("mingEmotion") var mingEmotion = ""
    @AppStorage("mingStyle") var mingStyle = ""
    @AppStorage("mingPace") var mingPace = ""
    @AppStorage("mingPitch") var mingPitch = ""
    @AppStorage("mingDialect") var mingDialect = ""
    @AppStorage("enableDucking") var enableDucking = false
    @AppStorage("cleanURLs") var cleanURLs = true
    @AppStorage("appTheme") var appTheme = "system" // system, light, dark
    @AppStorage("selectedFontName") var selectedFontName = "Google Sans"
    @AppStorage("accentColorID") var accentColorID: AccentColorOption = .clay
    @AppStorage("appIconID") var appIconID: AppIconOption = .waveLight {
        didSet { appIconID.apply() }
    }

    @AppStorage("lastSeenAppVersion") var lastSeenAppVersion: String = ""

    func appFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        switch selectedFontName {
        case "System Rounded":
            .system(size: size, weight: weight, design: .rounded)
        case "System Mono":
            .system(size: size, weight: weight, design: .monospaced)
        case "System Serif":
            .system(size: size, weight: weight, design: .serif)
        case "System Standard":
            .system(size: size, weight: weight, design: .default)
        case "Poppins":
            .custom(Self.poppinsPostScriptName(for: weight), size: size)
        case "Google Sans":
            .custom(Self.googleSansPostScriptName(for: weight), size: size)
        default:
            .custom(selectedFontName, size: size).weight(weight)
        }
    }

    private static func poppinsPostScriptName(for weight: Font.Weight) -> String {
        switch weight {
        case .black, .heavy: "Poppins-Black"
        case .bold: "Poppins-Bold"
        case .semibold, .medium: "Poppins-Medium"
        case .light, .thin, .ultraLight: "Poppins-Light"
        default: "Poppins-Regular"
        }
    }

    private static func googleSansPostScriptName(for weight: Font.Weight) -> String {
        switch weight {
        case .black, .heavy: "GoogleSansFlex24pt-Black"
        case .bold: "GoogleSans17pt-Bold"
        case .semibold, .medium: "GoogleSans17pt-Medium"
        case .light, .thin, .ultraLight: "GoogleSansFlex24pt-Light"
        default: "GoogleSans17pt-Regular"
        }
    }

    struct VoiceOption: Identifiable, Hashable {
        let id: String
        let name: String
        let flag: String
        let language: String
        let beta: Bool

        var display: String {
            beta ? "\(flag) \(name) (Beta)" : "\(flag) \(name)"
        }
    }

    struct LanguageGroup: Identifiable, Hashable {
        let id: String
        let flag: String
        let beta: Bool
        let voices: [VoiceOption]
    }

    nonisolated static let voiceCatalog: [VoiceOption] = [
        .init(id: "af_bella", name: "Bella", flag: "🇺🇸", language: "English (US)", beta: false),
        .init(id: "af_sarah", name: "Sarah", flag: "🇺🇸", language: "English (US)", beta: false),
        .init(id: "am_adam", name: "Adam", flag: "🇺🇸", language: "English (US)", beta: false),
        .init(id: "am_michael", name: "Michael", flag: "🇺🇸", language: "English (US)", beta: false),
        .init(id: "af_heart", name: "Heart", flag: "🇺🇸", language: "English (US)", beta: false),
        .init(id: "af_nicole", name: "Nicole", flag: "🇺🇸", language: "English (US)", beta: false),
        .init(id: "af_aoede", name: "Aoede", flag: "🇺🇸", language: "English (US)", beta: false),
        .init(id: "af_kore", name: "Kore", flag: "🇺🇸", language: "English (US)", beta: false),
        .init(id: "am_fenrir", name: "Fenrir", flag: "🇺🇸", language: "English (US)", beta: false),
        .init(id: "am_puck", name: "Puck", flag: "🇺🇸", language: "English (US)", beta: false),
        .init(id: "bf_emma", name: "Emma", flag: "🇬🇧", language: "English (UK)", beta: false),
        .init(id: "bf_isabella", name: "Isabella", flag: "🇬🇧", language: "English (UK)", beta: false),
        .init(id: "bm_george", name: "George", flag: "🇬🇧", language: "English (UK)", beta: false),
        .init(id: "bm_lewis", name: "Lewis", flag: "🇬🇧", language: "English (UK)", beta: false),
        .init(id: "bm_fable", name: "Fable", flag: "🇬🇧", language: "English (UK)", beta: false),
        .init(id: "ef_dora", name: "Dora", flag: "🇪🇸", language: "Spanish", beta: false),
        .init(id: "em_alex", name: "Alex", flag: "🇪🇸", language: "Spanish", beta: false),
        .init(id: "ff_siwis", name: "Siwis", flag: "🇫🇷", language: "French", beta: false),
        .init(id: "if_sara", name: "Sara", flag: "🇮🇹", language: "Italian", beta: false),
        .init(id: "im_nicola", name: "Nicola", flag: "🇮🇹", language: "Italian", beta: false),
        .init(id: "pf_dora", name: "Dora", flag: "🇧🇷", language: "Portuguese", beta: false),
        .init(id: "pm_alex", name: "Alex", flag: "🇧🇷", language: "Portuguese", beta: false),
        .init(id: "hf_alpha", name: "Aanya", flag: "🇮🇳", language: "Hindi", beta: false),
        .init(id: "hf_beta", name: "Diya", flag: "🇮🇳", language: "Hindi", beta: false),
        .init(id: "hm_omega", name: "Arjun", flag: "🇮🇳", language: "Hindi", beta: false),
        .init(id: "hm_psi", name: "Kabir", flag: "🇮🇳", language: "Hindi", beta: false),
        .init(id: "zf_xiaoxiao", name: "Xiaoxiao", flag: "🇨🇳", language: "Mandarin", beta: true),
        .init(id: "zm_yunyang", name: "Yunyang", flag: "🇨🇳", language: "Mandarin", beta: true),
    ]

    static let languageGroups: [LanguageGroup] = {
        var order: [String] = []
        var byLanguage: [String: [VoiceOption]] = [:]
        for voice in voiceCatalog {
            if byLanguage[voice.language] == nil {
                order.append(voice.language)
            }
            byLanguage[voice.language, default: []].append(voice)
        }
        return order.map { language in
            let voices = byLanguage[language] ?? []
            return LanguageGroup(
                id: language,
                flag: voices.first?.flag ?? "",
                beta: voices.first?.beta ?? false,
                voices: voices
            )
        }
    }()

    static let availableVoices: [(id: String, display: String)] =
        voiceCatalog.map { ($0.id, $0.display) }

    static let voicesByID: [String: VoiceOption] =
        Dictionary(uniqueKeysWithValues: voiceCatalog.map { ($0.id, $0) })

    nonisolated static let voicePrefixToLang: [Character: String] = [
        "a": "en-us", "b": "en-gb", "e": "es", "f": "fr-fr",
        "h": "hi", "i": "it", "p": "pt-br", "z": "cmn",
    ]

    nonisolated static func langCode(forVoice id: String) -> String {
        if VoiceBlendRules.isBlendID(id) {
            return langCode(forVoice: VoiceBlendDirectory.shared.fallbackVoice(for: id) ?? VoiceBlendRules.fallbackVoice)
        }
        if SpeechEngineID.isMingVoice(id) {
            let lang = EngineVoiceDirectory.shared.summary(for: id)?.lang ?? ""
            return EngineVoiceLanguage.appCode(forEngineLanguage: lang) ?? "en-us"
        }
        guard let first = id.first else { return "en-us" }
        return voicePrefixToLang[first] ?? "en-us"
    }

    nonisolated static func defaultVoice(forLang code: String) -> String? {
        voiceCatalog.first { langCode(forVoice: $0.id) == code }?.id
    }

    nonisolated static func sampleSentence(forVoice id: String) -> String {
        switch langCode(forVoice: id) {
        case "es": "El veloz zorro marrón salta sobre el perro perezoso."
        case "fr-fr": "Le vif renard brun saute par-dessus le chien paresseux."
        case "it": "La rapida volpe marrone salta sopra il cane pigro."
        case "pt-br": "A rápida raposa marrom salta sobre o cão preguiçoso."
        case "hi": "तेज़ भूरी लोमड़ी आलसी कुत्ते के ऊपर कूद जाती है।"
        case "cmn": "敏捷的棕色狐狸跳过了那只懒狗。"
        default: "The quick brown fox jumps over the lazy dog."
        }
    }

    var availableVoices: [(id: String, display: String)] {
        Self.availableVoices
    }

    var currentVoiceDisplay: String {
        Self.voiceName(for: selectedVoice)
    }

    static func preparingLabel(buffered: Double?) -> String {
        buffered.map { "Buffering \(Int(($0 * 100).rounded(.down)))%" } ?? "Preparing…"
    }

    static func voiceName(for id: String) -> String {
        if let option = voicesByID[id] {
            return option.name
        }
        if VoiceBlendRules.isBlendID(id) {
            return VoiceBlendDirectory.shared.name(for: id) ?? "Custom Voice"
        }
        if let engineVoice = SpeechEngineCatalog.displayName(
            forVoice: id,
            in: SpeechEngineStore.shared.engines,
            directory: .shared
        ) {
            return engineVoice
        }
        let name = id.split(separator: "_").last.map(String.init) ?? id
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    func showLibrary() {
        audiobookVM?.libraryPath = []
        selectedTab = TabKey.books
    }

    func openAudiobook(_ bookID: String) {
        audiobookVM?.openPlayer(for: bookID)
        selectedTab = TabKey.books
    }

    func openNowPlaying() {
        if let book = audiobookVM?.nowPlaying {
            openAudiobook(book.bookID)
        } else {
            selectedTab = TabKey.home
        }
    }

    var isOnline: Bool {
        isBackendOnline
    }

    private var currentSpeakTask: Task<Void, Never>?
    private var pendingSpeechStat: (renderedSeconds: Double, record: (Double) -> Void)?
    private var speakGeneration = 0
    private var heartbeatTask: Task<Void, Never>?
    private(set) var backgroundWorkStarted = false
    private var unduckTask: Task<Void, Never>?
    private var errorResetTask: Task<Void, Never>?
    private(set) var errorResetGeneration = 0
    var awaitingFirstChunk = false
    private var streamRates: [String: Double] = [:]
    private var actionFeedbackTask: Task<Void, Never>?

    private var cancellables = Set<AnyCancellable>()

    init(
        backend: BackendService,
        system: SystemService,
        audio: AudioService,
        history: HistoryManager,
        startsBackgroundWork: Bool = true,
        defaults: UserDefaults = .standard
    ) {
        self.defaults = defaults
        _ = Self.applyVoiceDefaultsMigrationIfNeeded(defaults: defaults)
        selectedVoice = defaults.string(forKey: "selectedVoice") ?? "af_bella"
        self.backend = backend
        self.system = system
        self.audio = audio
        self.history = history
        speechFollower = TranscriptFollower(audio: audio)

        setupBindings()
        setupEngineWarmup()
        if startsBackgroundWork {
            startBackgroundWork()
        }
    }

    static var speakShortcutLabel: String {
        KeyboardShortcuts.getShortcut(for: .playText).map { "\($0)" } ?? "your Voqora shortcut"
    }

    func startBackgroundWork() {
        guard !backgroundWorkStarted else { return }
        backgroundWorkStarted = true
        startHeartbeat()
        startPrewarmObservers()
    }

    private func setupEngineWarmup() {
        Publishers.CombineLatest($selectedVoice, $isBackendOnline)
            .map { voice, isOnline in isOnline ? voice : nil }
            .removeDuplicates()
            .compactMap(\.self)
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] voice in
                self?.prewarm(voice: voice, text: Self.sampleSentence(forVoice: voice))
            }
            .store(in: &cancellables)
    }

    private func prewarm(voice: String, text: String? = nil) {
        let speed = speechSpeed
        let delivery = speechDelivery(forVoice: voice)
        let spoken = text.map(spokenForm(of:))
        Task { [backend] in
            await backend.prewarm(voice: voice, speed: speed, text: spoken, delivery: delivery)
        }
    }

    private func spokenForm(of text: String) -> String {
        TextProcessor.sanitize(text, options: .init(cleanURLs: cleanURLs, cleanHandles: true, fixLigatures: true, expandAbbr: true, expandNumbers: true, stripMarkdown: true))
    }

    private func setupBindings() {
        audio.$outputFailed
            .filter(\.self)
            .sink { [weak self] _ in
                guard let self else { return }
                currentSpeakTask?.cancel()
                showTransientError(Self.outputFailureMessage)
            }
            .store(in: &cancellables)

        audio.$isPlaying
            .sink { [weak self] isPlaying in
                guard let self else { return }
                if isPlaying, let audiobookVM, audiobookVM.nowPlaying != nil || audiobookVM.isPreparingPlayback {
                    flushSpeechStat()
                    spokenText = nil
                    speechFollower.clear()
                }
                if isPlaying {
                    if !awaitingFirstChunk {
                        status = .speaking
                    }
                    if enableDucking {
                        system.beginDucking { [weak self] message in
                            self?.showTransientError(message)
                        }
                    }
                    unduckTask?.cancel()
                    unduckTask = nil
                } else {
                    if audio.playbackCompleted {
                        flushSpeechStat()
                    }
                    if status == .speaking || status == .paused {
                        status = audio.playbackCompleted ? .ready : .paused
                    }

                    if enableDucking {
                        unduckTask?.cancel()
                        unduckTask = Task { [weak self] in
                            try? await Task.sleep(nanoseconds: 1_000_000_000)
                            guard !Task.isCancelled, let self else { return }
                            if !audio.isPlaying {
                                system.endDucking()
                            }
                        }
                    }
                }
            }
            .store(in: &cancellables)
    }

    private enum AudiobookHandoff {
        case stop
        case pause
    }

    func speakSelection() async {
        VoqoraLog.info("DashboardViewModel", "speakSelection triggered")
        let frontApp = NSWorkspace.shared.frontmostApplication
        let frontAppName = frontApp?.localizedName ?? frontApp?.bundleIdentifier ?? "unknown"

        guard let text = await SelectionManager.getSelectedText(), !text.isEmpty else {
            VoqoraLog.warn("DashboardViewModel", "No text found in selection", ["axTrusted": AXIsProcessTrusted() ? "true" : "false", "app": frontAppName])
            if !AXIsProcessTrusted() {
                showTransientError("Voqora needs Accessibility access. Opening System Settings…")
                NSApp.activate(ignoringOtherApps: true)
                PermissionsService.shared.requestAccessibility()
            } else {
                let failures = (selectionFailuresByApp[frontAppName] ?? 0) + 1
                selectionFailuresByApp[frontAppName] = failures
                if failures >= 2 {
                    showTransientError("Voqora couldn't read text from \(frontAppName). Some apps (games, custom-rendered viewers) don't support this.")
                } else {
                    showTransientError("Select text in any app, then press \(Self.speakShortcutLabel) to hear it.")
                }
            }
            return
        }
        selectionFailuresByApp[frontAppName] = 0
        VoqoraLog.info("DashboardViewModel", "Sending selection to backend", ["chars": "\(text.count)"])
        PermissionsService.shared.scheduleNotification(
            title: "Voqora is speaking",
            body: "Reading your selection."
        )
        await SpeechSource.$current.withValue(.selection) {
            await speak(text: text)
        }
    }

    func speak(text: String, voice: String? = nil) async {
        await speak(text: text, voice: voice, audiobook: .stop)
    }

    func speak(text: String, bookID: String?) async {
        await speak(text: text, voice: nil, audiobook: .stop, bookID: bookID)
    }

    func speakAIResult(text: String, voice: String?) async {
        await SpeechSource.$current.withValue(.ai) {
            await speak(text: text, voice: voice, audiobook: .pause)
        }
    }

    private func speak(text: String, voice: String?, audiobook: AudiobookHandoff, bookID: String? = nil) async {
        flushSpeechStat()
        speechInterrupts.fire()
        clearActionFeedback()
        guard isBackendOnline else {
            backend.start()
            showTransientError("Voqora is still starting. Try again in a moment.")
            return
        }

        speakGeneration &+= 1
        let generation = speakGeneration
        currentSpeakTask?.cancel()
        let source = SpeechSource.current

        if let avm = audiobookVM, avm.nowPlaying != nil {
            switch audiobook {
            case .stop: avm.stopPlayback(fadeOverSeconds: 0.12)
            case .pause: avm.pauseForSpeech(fadeOverSeconds: 0.12)
            }
        }

        currentSpeakTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if generation == self.speakGeneration {
                    self.awaitingFirstChunk = false
                }
                if Task.isCancelled, generation == self.speakGeneration {
                    if self.status == .thinking {
                        self.status = .ready
                    }
                    self.audio.stop()
                }
                if generation == self.speakGeneration {
                    self.currentSpeakTask = nil
                }
            }
            status = .thinking
            awaitingFirstChunk = true

            let cleaned = spokenForm(of: text)
            let preferredVoice = autoDetectLanguage
                ? LanguageDetector.voiceForText(cleaned, fallback: selectedVoice)
                : selectedVoice
            let effectiveVoice = voice ?? preferredVoice
            let engine = VoiceBlendRules.isBlendID(effectiveVoice) ? "blend" : SpeechEngineID.engine(forVoice: effectiveVoice)
            VoqoraLog.debug("DashboardViewModel", "Starting new speak task", ["voice": effectiveVoice, "speed": "\(speechSpeed)", "volume": "\(speechVolume)"])
            spokenText = text.trimmingCharacters(in: .whitespacesAndNewlines)

            audio.prepareForStream(expectedRate: streamRates[engine])
            clipSpeed = speechSpeed
            audio.setEstimatedDuration(textLength: cleaned.count, speed: speechSpeed)
            speechFollower.follow(spokenText: spokenText)

            var receivedAudio = false
            do {
                let speed = speechSpeed
                let volume = speechVolume
                let pauseScale = speechPauseScale
                let delivery = speechDelivery(forVoice: effectiveVoice)
                let stream = ChunkedSpeechStream.make(chunks: SpeechTextChunker.chunks(of: cleaned)) { [backend] chunk in
                    backend.streamAudio(
                        text: chunk,
                        voice: effectiveVoice,
                        speed: speed,
                        volume: volume,
                        pauseScale: pauseScale,
                        bookID: bookID,
                        delivery: delivery
                    )
                }
                let streamStart = ContinuousClock.now
                var firstAudioMs: Double?
                let playbackStarted = {
                    guard firstAudioMs == nil else { return }
                    SoundPlayer.shared.play(.speechStart)
                    firstAudioMs = streamStart.duration(to: .now) / .milliseconds(1)
                    self.awaitingFirstChunk = false
                    if self.status == .thinking {
                        self.status = .speaking
                    }
                }

                for try await chunk in stream {
                    guard !Task.isCancelled, generation == speakGeneration else {
                        return
                    }
                    audio.playChunk(chunk, volume: audio.volume)
                    guard !audio.outputFailed else { return }
                    receivedAudio = true
                    if audio.bufferingProgress == nil {
                        playbackStarted()
                    }
                }

                guard !Task.isCancelled, generation == speakGeneration else { return }
                let renderSeconds = streamStart.duration(to: .now) / .seconds(1)
                guard receivedAudio else {
                    VoqoraLog.error("DashboardViewModel", "Stream completed with zero audio chunks", ["chars": "\(cleaned.count)", "voice": effectiveVoice])
                    UsageStatsStore.shared.recordSpeechFailure(engine: engine)
                    MetricsService.shared.trackSpeechFailed(engine: engine, source: source.rawValue, failureCode: "empty_audio")
                    audio.stop()
                    showTransientError("Voqora could not generate audio. Try again.")
                    return
                }

                audio.finishStream()
                guard !audio.outputFailed else { return }
                playbackStarted()
                if let rate = audio.streamRate {
                    streamRates[engine] = rate
                }
                if let spokenText {
                    loadTranscript(of: spokenText, duration: audio.duration, speed: speechSpeed, generation: generation)
                }
                if source.isKeptInHistory {
                    history.log(text: spokenText ?? cleaned, voice: effectiveVoice)
                }
                MetricsService.shared.trackGeneration(
                    chars: cleaned.count,
                    voice: VoiceBlendRules.telemetryVoice(effectiveVoice),
                    speed: speechSpeed,
                    audioSeconds: audio.renderedAudioSeconds,
                    engine: engine,
                    source: source.rawValue,
                    firstAudioMs: firstAudioMs.map { Int($0.rounded()) },
                    renderMs: Int((renderSeconds * 1000).rounded()),
                    words: UsageLedger.wordCount(spokenText ?? cleaned)
                )
                let statText = spokenText ?? cleaned
                let statSpeed = speechSpeed
                let statRun = SpeechRun(engine: engine, source: source, firstAudioMs: firstAudioMs, renderSeconds: renderSeconds)
                let renderedSeconds = audio.renderedAudioSeconds
                pendingSpeechStat = (renderedSeconds, { heardSeconds in
                    UsageStatsStore.shared.recordSpeech(
                        text: UsageLedger.heardPrefix(of: statText, heardSeconds: heardSeconds, renderedSeconds: renderedSeconds),
                        voice: effectiveVoice,
                        speed: statSpeed,
                        audioSeconds: heardSeconds,
                        run: statRun
                    )
                })
                if audio.playbackCompleted {
                    flushSpeechStat()
                }
            } catch {
                guard !Task.isCancelled, generation == speakGeneration else { return }
                VoqoraLog.error("DashboardViewModel", "speak() failed", ["failureCode": "speech_request_failed", "voice": effectiveVoice, "chars": "\(cleaned.count)", "partial": "\(receivedAudio)"])
                awaitingFirstChunk = false
                if receivedAudio {
                    audio.finishStream()
                } else {
                    audio.stop()
                }
                UsageStatsStore.shared.recordSpeechFailure(engine: engine)
                MetricsService.shared.trackSpeechFailed(
                    engine: engine,
                    source: source.rawValue,
                    failureCode: MetricsService.Bucket.speechFailureCode(for: error)
                )
                showTransientError(Self.speechFailureMessage(for: error, voice: effectiveVoice))
                if Self.isMissingBlendFailure(error, voice: effectiveVoice) {
                    Task { await VoiceBlendStore.shared.refresh() }
                }
            }
        }
    }

    static let outputFailureMessage = "Voqora could not start audio output. Check your sound output and try again."

    private func loadTranscript(of text: String, duration: TimeInterval, speed: Double, generation: Int) {
        Task { [weak self, audio] in
            let pauses = await audio.streamPauses()
            guard let self, generation == speakGeneration else { return }
            speechFollower.load(TranscriptDocument(spokenText: text, duration: duration, pauses: pauses, speed: speed))
        }
    }

    static func speechFailureMessage(for error: Error, voice: String? = nil) -> String {
        guard let streamError = error as? BackendService.StreamError else {
            return "Voqora could not reach the local speech engine. Try again."
        }
        if isMissingBlendFailure(streamError, voice: voice) {
            return "That custom voice is no longer available. Choose another voice in Voices."
        }
        switch streamError {
        case let .rejectedResponse(statusCode) where statusCode == 422:
            return "That selection is empty or too long. Try a shorter passage."
        case let .rejectedResponse(statusCode) where statusCode == 503:
            return "Voqora's local speech engine is still warming up. Try again in a moment."
        case .emptyAudio:
            return "Voqora did not receive playable audio. Try the selection again."
        default:
            return "Voqora could not reach the local speech engine. Try again."
        }
    }

    static func isMissingBlendFailure(_ error: Error, voice: String?) -> Bool {
        guard let voice, VoiceBlendRules.isBlendID(voice) else { return false }
        return (error as? BackendService.StreamError) == .rejectedResponse(statusCode: 422)
    }

    func playSpokenText(from line: TranscriptLine) {
        audio.seek(toSeconds: speechFollower.startTime(of: line))
        if !audio.isPlaying {
            applySpeechRate()
            audio.resume()
        }
    }

    func skipSpeech(by seconds: TimeInterval) {
        audio.skip(by: seconds)
    }

    func speechDelivery(forVoice voice: String, engines: SpeechEngineStore? = nil) -> SpeechDelivery? {
        guard SpeechEngineID.isMingVoice(voice) else { return nil }
        return SpeechDelivery(
            emotionRaw: mingEmotion,
            style: mingStyle,
            paceRaw: mingPace,
            pitchRaw: mingPitch,
            dialectRaw: mingDialect
        ).tailored(forVoice: voice, known: (engines ?? .shared).voice(id: voice))
    }

    func setSpeechSpeed(_ speed: Double) {
        speechSpeed = min(2.0, max(0.5, speed))
        if audiobookVM?.nowPlaying == nil, audio.hasMedia {
            applySpeechRate()
        }
    }

    var effectiveSpeechSpeed: Double {
        guard audio.hasMedia else { return speechSpeed }
        return clipSpeed * Double(AudioService.clampedPlaybackRate(Float(speechSpeed / clipSpeed)))
    }

    private func applySpeechRate() {
        audio.setPlaybackRate(Float(speechSpeed / clipSpeed))
    }

    #if DEBUG
        func setClipSpeedForTesting(_ speed: Double) {
            clipSpeed = speed
        }
    #endif

    func togglePlayback() {
        if let audiobookVM, audiobookVM.nowPlaying != nil {
            audiobookVM.togglePlayback()
            return
        }
        if audio.duration == 0 {
            showTransientError("Nothing to play. Select text and press \(Self.speakShortcutLabel) to hear it.")
        } else {
            if !audio.isPlaying {
                applySpeechRate()
            }
            audio.togglePause()
        }
    }

    private func flushSpeechStat() {
        guard let pending = pendingSpeechStat else { return }
        pendingSpeechStat = nil
        let heard = audio.playbackCompleted ? pending.renderedSeconds : min(pending.renderedSeconds, audio.currentTime)
        pending.record(max(0, heard))
    }

    func stopPlayback() {
        flushSpeechStat()
        speechInterrupts.fire()
        speakGeneration &+= 1
        currentSpeakTask?.cancel()
        currentSpeakTask = nil
        awaitingFirstChunk = false

        if let audiobookVM, audiobookVM.nowPlaying != nil || audiobookVM.isPreparingPlayback {
            audiobookVM.stopPlayback()
        } else {
            audio.stop()
        }

        clearActionFeedback()
        if status == .speaking || status == .paused || status == .thinking {
            status = .ready
        }
    }

    func showTransientError(_ message: String) {
        clearActionFeedback()
        status = .error(message)
        errorResetTask?.cancel()
        errorResetGeneration &+= 1
        let resetGeneration = errorResetGeneration
        errorResetTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, let self else { return }
            resetPlaybackError(for: resetGeneration)
        }
    }

    func resetPlaybackError(for generation: Int) {
        guard generation == errorResetGeneration else { return }
        if case .error = status {
            status = .ready
        }
    }

    func exportLastClip() {
        guard audio.canExportLastClip else { return }
        Task {
            do {
                let url = try await audio.exportToDesktop()
                showActionFeedback("Saved \(url.lastPathComponent) to Desktop")
            } catch {
                showTransientError(error.localizedDescription)
            }
        }
    }

    func exportLogs() {
        do {
            let urls = try backend.exportLogs()
            NSWorkspace.shared.activateFileViewerSelecting(urls)
            showActionFeedback("Saved \(urls.count) debug log\(urls.count == 1 ? "" : "s") to Desktop")
        } catch {
            VoqoraLog.error("DashboardViewModel", "exportLogs failed", ["failureCode": "log_export_failed"])
            showTransientError(error.localizedDescription)
        }
    }

    private func showActionFeedback(_ message: String) {
        actionFeedbackTask?.cancel()
        actionFeedback = message
        actionFeedbackTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, let self else { return }
            actionFeedback = nil
        }
    }

    private func clearActionFeedback() {
        actionFeedbackTask?.cancel()
        actionFeedbackTask = nil
        actionFeedback = nil
    }

    /// Offline polls stay at 0.5 s for 40 failures (a ~20 s cold start), then double up to a 30 s cap.
    static let offlineFastPollFailures = 40

    static func heartbeatDelay(isOnline: Bool, isBackgrounded: Bool, consecutiveFailures: Int = 0, hasConnected: Bool = true) -> UInt64 {
        var baseDelay: UInt64 = isOnline ? 5_000_000_000 : 500_000_000
        if !isOnline, consecutiveFailures > offlineFastPollFailures {
            let doublings = min(consecutiveFailures - offlineFastPollFailures, 6)
            baseDelay = min(500_000_000 << UInt64(doublings), 30_000_000_000)
        }
        return isBackgrounded && hasConnected ? max(baseDelay, 30_000_000_000) : baseDelay
    }

    struct HeartbeatOutcome: Equatable {
        let isOnline: Bool
        let consecutiveFailures: Int
        let shouldForceRestart: Bool
    }

    static func heartbeatOutcome(
        rawOnline: Bool,
        wasOnline: Bool,
        previousConsecutiveFailures: Int,
        crashThreshold: Int = 2,
        hungProcessRestartInterval: Int = 10
    ) -> HeartbeatOutcome {
        let consecutiveFailures = rawOnline ? 0 : previousConsecutiveFailures + 1
        let isNowOnline = rawOnline || (wasOnline && consecutiveFailures < crashThreshold)
        let shouldForceRestart = !isNowOnline
            && consecutiveFailures > 0
            && consecutiveFailures % hungProcessRestartInterval == 0
        return HeartbeatOutcome(isOnline: isNowOnline, consecutiveFailures: consecutiveFailures, shouldForceRestart: shouldForceRestart)
    }

    static let hungProcessStartupGrace: TimeInterval = 180

    static func shouldRestartHungProcess(_ outcome: HeartbeatOutcome, processUptime: TimeInterval?) -> Bool {
        guard outcome.shouldForceRestart, let processUptime else { return false }
        return processUptime >= hungProcessStartupGrace
    }

    func startHeartbeat() {
        guard heartbeatTask == nil else { return }
        heartbeatTask = Task { [weak self] in
            guard let self else { return }
            var wasOnline = false
            var hasConnected = false
            var consecutiveFailures = 0

            while !Task.isCancelled {
                let health = await backend.checkHealth()
                let outcome = Self.heartbeatOutcome(
                    rawOnline: health.isOnline,
                    wasOnline: wasOnline,
                    previousConsecutiveFailures: consecutiveFailures
                )
                consecutiveFailures = outcome.consecutiveFailures
                let isNowOnline = outcome.isOnline
                isBackendOnline = isNowOnline
                isModelLoaded = health.loadedEngines.contains(SpeechEngineID.engine(forVoice: selectedVoice))

                if wasOnline, !isNowOnline {
                    VoqoraLog.error("DashboardViewModel", "Backend crash detected, cancelling in-flight stream", ["status": "\(status)"])
                    currentSpeakTask?.cancel()
                    currentSpeakTask = nil
                    if status == .speaking || status == .paused || status == .thinking {
                        status = .ready
                    }
                    if let avm = audiobookVM, avm.nowPlaying != nil {
                        avm.stopPlayback()
                    } else {
                        audio.stop()
                    }
                }

                wasOnline = isNowOnline

                if isNowOnline {
                    hasConnected = true
                    isBackendInitializing = false
                    backend.clearLaunchFailure()
                    backendRecoveryMessage = nil
                } else {
                    if Self.shouldRestartHungProcess(outcome, processUptime: backend.ownedProcessUptime) {
                        VoqoraLog.error("DashboardViewModel", "Backend unresponsive with a live process handle, forcing restart", ["consecutiveFailures": "\(consecutiveFailures)"])
                        await backend.forceRestart()
                    }
                    backend.start()
                    let failure = backend.lastLaunchFailure
                    isBackendInitializing = backend.isLaunching || (!hasConnected && failure == nil)
                    backendRecoveryMessage = failure
                }

                let delay = Self.heartbeatDelay(
                    isOnline: isNowOnline,
                    isBackgrounded: AppActivityMonitor.shared.isBackgrounded,
                    consecutiveFailures: consecutiveFailures,
                    hasConnected: hasConnected
                )
                try? await Task.sleep(nanoseconds: delay)
            }
        }
    }

    func stopHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
    }

    static func shouldPrewarmOnPasteboardChange(
        currentChangeCount: Int,
        lastChangeCount: Int,
        isBackendOnline: Bool,
        isModelLoaded: Bool,
        hasReadableStringContent: Bool
    ) -> Bool {
        guard isBackendOnline, !isModelLoaded, currentChangeCount != lastChangeCount else { return false }
        return hasReadableStringContent
    }

    private func startPrewarmObservers() {
        $isBackendOnline
            .combineLatest($isModelLoaded)
            .map { online, loaded in online && !loaded }
            .removeDuplicates()
            .map { [weak self] needsPrewarm -> AnyPublisher<Date, Never> in
                if needsPrewarm {
                    self?.lastPasteboardChangeCount = NSPasteboard.general.changeCount
                }
                return needsPrewarm
                    ? Timer.publish(every: 1.0, tolerance: 0.5, on: .main, in: .common).autoconnect().eraseToAnyPublisher()
                    : Empty().eraseToAnyPublisher()
            }
            .switchToLatest()
            .sink { [weak self] _ in
                guard let self else { return }
                let pasteboard = NSPasteboard.general
                let current = pasteboard.changeCount
                defer { self.lastPasteboardChangeCount = current }
                guard current != lastPasteboardChangeCount, isBackendOnline, !isModelLoaded else { return }
                let shouldPrewarm = Self.shouldPrewarmOnPasteboardChange(
                    currentChangeCount: current,
                    lastChangeCount: lastPasteboardChangeCount,
                    isBackendOnline: isBackendOnline,
                    isModelLoaded: isModelLoaded,
                    hasReadableStringContent: pasteboard.canReadItem(withDataConformingToTypes: [NSPasteboard.PasteboardType.string.rawValue])
                )
                guard shouldPrewarm else { return }
                prewarm(voice: selectedVoice)
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                guard let self, isBackendOnline, !self.isModelLoaded else { return }
                prewarm(voice: selectedVoice)
            }
            .store(in: &cancellables)
    }

    func showFontPanel() {
        NSFontManager.shared.target = self
        NSFontManager.shared.action = #selector(changeFont(_:))
        NSFontPanel.shared.orderFront(nil)
        NSFontPanel.shared.isEnabled = true
    }

    @objc func changeFont(_ sender: Any?) {
        guard let fontManager = sender as? NSFontManager else { return }
        let newFont = fontManager.convert(.systemFont(ofSize: 12))
        selectedFontName = newFont.familyName ?? "System Standard"
    }
}
