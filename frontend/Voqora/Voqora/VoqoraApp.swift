import Combine
import KeyboardShortcuts
import Sparkle
import SwiftUI

@main
struct VoqoraApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    @StateObject private var audio: AudioService
    @StateObject private var history: HistoryManager
    @StateObject private var launchManager: LaunchManager

    @StateObject private var dashboardVM: DashboardViewModel

    @StateObject private var audiobookVM: AudiobookViewModel

    @StateObject private var onboarding: OnboardingCoordinator

    @StateObject private var identity: IdentityService

    @StateObject private var permissions = PermissionsService.shared

    @StateObject private var updater: AppUpdater

    @StateObject private var installer: GuidedInstallerService
    @StateObject private var providers: LLMProviderStore
    @StateObject private var dictation: DictationController
    @StateObject private var dictationTranscripts: DictationTranscriptStore
    @StateObject private var inbox: InboxViewModel
    @StateObject private var studio: StudioViewModel
    @StateObject private var localAPI: LocalAPIController
    @StateObject private var shelfSettings: AudiobookshelfSettingsStore
    @StateObject private var shelfUploads: AudiobookshelfUploadController

    private let backend: BackendService
    private let systemMedia: SystemMediaSession?
    private let dictationStats: DictationStatsObserver

    init() {
        let runningTests = RuntimeEnvironment.isRunningTests
        if !runningTests, AppDelegate.standDownIfAlreadyRunning() {
            exit(0)
        }
        if !runningTests {
            let bundleID = Bundle.main.bundleIdentifier ?? "com.himudigonda.Voqora"
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(bundleID)

            try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)

            let logURL = appSupport.appendingPathComponent("frontend.log")

            let previousLogURL = appSupport.appendingPathComponent("frontend.prev.log")
            if FileManager.default.fileExists(atPath: logURL.path) {
                try? FileManager.default.removeItem(at: previousLogURL)
                try? FileManager.default.moveItem(at: logURL, to: previousLogURL)
            }
            freopen(logURL.path, "a", stdout)
            freopen(logURL.path, "a", stderr)
            setbuf(stdout, nil)

            let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
            let buildNumber = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
            let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
            VoqoraLog.info("VoqoraApp", "Frontend log started", ["version": appVersion, "build": buildNumber, "os": osVersion])
        }

        _ = AppActivityMonitor.shared

        let audioInstance = AudioService(startingEngine: !runningTests)
        let historyInstance = HistoryManager()
        let launchInstance = LaunchManager()
        let backendInstance = BackendService()
        let systemInstance = SystemService()
        let updaterInstance = AppUpdater()
        let installerInstance = GuidedInstallerService()
        let testDefaults = runningTests ? RuntimeEnvironment.testDefaults() : nil
        let onboardingInstance = OnboardingCoordinator(defaults: testDefaults ?? .standard)
        let identityInstance = runningTests
            ? IdentityService(defaults: testDefaults!)
            : IdentityService.shared

        let vmInstance = DashboardViewModel(
            backend: backendInstance,
            system: systemInstance,
            audio: audioInstance,
            history: historyInstance,
            startsBackgroundWork: false
        )

        let providersInstance = LLMProviderStore(defaults: testDefaults ?? .standard)
        let audiobookInstance = AudiobookViewModel(audio: audioInstance, providers: providersInstance)
        let inboxInstance = InboxViewModel(
            store: InboxStore(),
            dependencies: .live(dashboard: vmInstance, library: audiobookInstance)
        )
        let localAPIInstance = LocalAPIController.live(
            speaker: vmInstance,
            announce: { [weak audiobookInstance] message in audiobookInstance?.showToast(message, kind: .info) },
            interrupts: vmInstance.speechInterrupts,
            defaults: testDefaults ?? .standard
        )
        let shelfClient = AudiobookshelfClient()
        let shelfSettingsInstance = AudiobookshelfSettingsStore(client: shelfClient, secrets: .keychain, defaults: testDefaults ?? .standard)
        let shelfUploadsInstance = AudiobookshelfUploadController(dependencies: .live(
            renderer: .live(service: AudiobookService(), viewModel: audiobookInstance),
            settings: shelfSettingsInstance,
            client: shelfClient,
            notify: { [weak audiobookInstance] message, kind in audiobookInstance?.showToast(message, kind: kind) }
        ))
        let dictationInstance = DictationController(
            transcripts: DictationTranscriptStore(),
            dependencies: .system(defaults: testDefaults ?? .standard)
        )

        dictationStats = DictationStatsObserver(controller: dictationInstance)
        _audio = StateObject(wrappedValue: audioInstance)
        _history = StateObject(wrappedValue: historyInstance)
        _launchManager = StateObject(wrappedValue: launchInstance)
        _dashboardVM = StateObject(wrappedValue: vmInstance)
        _audiobookVM = StateObject(wrappedValue: audiobookInstance)
        _onboarding = StateObject(wrappedValue: onboardingInstance)
        _identity = StateObject(wrappedValue: identityInstance)
        _updater = StateObject(wrappedValue: updaterInstance)
        _installer = StateObject(wrappedValue: installerInstance)
        _providers = StateObject(wrappedValue: providersInstance)
        _dictation = StateObject(wrappedValue: dictationInstance)
        _dictationTranscripts = StateObject(wrappedValue: dictationInstance.transcripts)
        _inbox = StateObject(wrappedValue: inboxInstance)
        let studioInstance = StudioViewModel(providers: providersInstance, library: .live(audiobookInstance))
        studioInstance.currentTab = { [weak vmInstance] in vmInstance?.selectedTab }
        _studio = StateObject(wrappedValue: studioInstance)
        _localAPI = StateObject(wrappedValue: localAPIInstance)
        _shelfSettings = StateObject(wrappedValue: shelfSettingsInstance)
        _shelfUploads = StateObject(wrappedValue: shelfUploadsInstance)

        vmInstance.audiobookVM = audiobookInstance
        let inputsInstance = SpeechInputCoordinator(
            speaker: vmInstance,
            library: audiobookInstance,
            presentNewAudiobook: { [weak vmInstance] source in
                vmInstance?.showNewAudiobook(with: source)
                WindowPresenter.shared.show()
            }
        )

        backend = backendInstance
        systemMedia = runningTests ? nil : SystemMediaSession.live(dashboard: vmInstance, audiobooks: audiobookInstance)
        appDelegate.stopOwnedBackend = { [backendInstance] in
            backendInstance.stop()
        }
        appDelegate.flushHistory = { [historyInstance] in
            historyInstance.flush()
        }
        appDelegate.flushStudioDrafts = { [studioInstance] in
            studioInstance.flushForTermination()
        }
        appDelegate.flushDictation = { [dictationInstance] in
            MainActor.assumeIsolated { dictationInstance.flushForTermination() }
        }

        if !runningTests {
            // The dashboard window may never appear (login item, hidden Dock); start the backend here.
            Task { @MainActor [launchInstance, vmInstance] in
                await launchInstance.prepare()
                if launchInstance.isReady {
                    vmInstance.startBackgroundWork()
                }
            }
            inputsInstance.activate()
            appDelegate.servicesProvider = VoqoraServicesProvider(inputs: inputsInstance, inbox: inboxInstance)
            let aiSelection = AISelectionCoordinator(
                speaker: vmInstance,
                credential: { [weak providersInstance] in providersInstance?.activeCredential },
                dependencies: .live(openAIPreferences: {
                    AppWindows.openSettings(tab: .ai)
                })
            )
            setupShortcuts(vm: vmInstance, inputs: inputsInstance, aiSelection: aiSelection)
            systemMedia?.start()
            dictationInstance.installSystemIntegrations(dashboard: vmInstance)
            LocalSpeechModelStore.warmUp(DictationPreferences(defaults: .standard).engine)
            localAPIInstance.observeEngine(vmInstance.$isBackendOnline.eraseToAnyPublisher())
            UsageStatsStore.shared.importHistoryIfNeeded(historyInstance.history)
            UsageStatsStore.shared.recordLaunch()

            MetricsService.shared.trackLaunch()
            Task { @MainActor in
                MetricsFlushDriver.shared.observe()
            }
            Task { await identityInstance.retryPendingRemoval() }
            Task { await identityInstance.retryPendingSubmission() }
            Task { await updaterInstance.checkGitHubReleaseAtLaunch() }
            checkRunningLocation()
        }
    }

    private func checkRunningLocation() {
        let path = Bundle.main.bundlePath
        if path.contains("/Volumes/") {
            let alert = NSAlert()
            alert.messageText = "Move to Applications"
            alert.informativeText = "Drag Voqora into Applications in the installer window, then open it from Applications. Running it from the disk image prevents reliable updates."
            alert.addButton(withTitle: "Open Applications")
            alert.addButton(withTitle: "Quit")

            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications"))
                NSApplication.shared.terminate(nil)
            } else {
                NSApplication.shared.terminate(nil)
            }
        }
    }

    private func setupShortcuts(vm: DashboardViewModel, inputs: SpeechInputCoordinator, aiSelection: AISelectionCoordinator) {
        VoqoraLog.info("KeyboardShortcuts", "Initializing registration")

        KeyboardShortcuts.onKeyUp(for: .playText) {
            Task { @MainActor in
                guard Self.shortcutAllowed("playText") else { return }
                VoqoraLog.info("KeyboardShortcuts", "playText triggered")
                await vm.speakSelection()
            }
        }

        KeyboardShortcuts.onKeyUp(for: .togglePause) {
            Task { @MainActor in
                guard Self.shortcutAllowed("togglePause") else { return }
                VoqoraLog.info("KeyboardShortcuts", "togglePause triggered")
                vm.togglePlayback()
            }
        }

        KeyboardShortcuts.onKeyUp(for: .stopText) {
            Task { @MainActor in
                guard Self.shortcutAllowed("stopText") else { return }
                VoqoraLog.info("KeyboardShortcuts", "stopText triggered")
                vm.stopPlayback()
            }
        }

        KeyboardShortcuts.onKeyUp(for: .exportAudio) {
            Task { @MainActor in
                guard Self.shortcutAllowed("exportAudio") else { return }
                VoqoraLog.info("KeyboardShortcuts", "exportAudio triggered")
                vm.exportLastClip()
            }
        }

        KeyboardShortcuts.onKeyUp(for: .speakScreenText) {
            Task { @MainActor in
                guard Self.shortcutAllowed("speakScreenText") else { return }
                VoqoraLog.info("KeyboardShortcuts", "speakScreenText triggered")
                await inputs.speakScreenText()
            }
        }

        KeyboardShortcuts.onKeyUp(for: .speakClipboard) {
            Task { @MainActor in
                guard Self.shortcutAllowed("speakClipboard") else { return }
                VoqoraLog.info("KeyboardShortcuts", "speakClipboard triggered")
                await inputs.speakClipboard()
            }
        }

        KeyboardShortcuts.onKeyUp(for: .summarizeSelection) {
            Task { @MainActor in
                guard Self.shortcutAllowed("summarizeSelection") else { return }
                VoqoraLog.info("KeyboardShortcuts", "summarizeSelection triggered")
                await aiSelection.summarizeSelection()
            }
        }

        KeyboardShortcuts.onKeyUp(for: .translateSelection) {
            Task { @MainActor in
                guard Self.shortcutAllowed("translateSelection") else { return }
                VoqoraLog.info("KeyboardShortcuts", "translateSelection triggered")
                await aiSelection.translateSelection()
            }
        }

        VoqoraLog.info("KeyboardShortcuts", "All shortcuts registered")
    }

    @MainActor
    private static func shortcutAllowed(_ name: String) -> Bool {
        guard focusedTextInputOwnsShortcut() else { return true }
        VoqoraLog.info("KeyboardShortcuts", "\(name) left to the focused text field")
        return false
    }

    @MainActor
    static func focusedTextInputOwnsShortcut() -> Bool {
        focusedTextInputOwnsShortcut(responder: NSApp.keyWindow?.firstResponder)
    }

    @MainActor
    static func focusedTextInputOwnsShortcut(responder: NSResponder?) -> Bool {
        var current = responder
        while let responder = current {
            if responder is NSTextView {
                return true
            }
            current = responder.nextResponder
        }
        return false
    }

    @AppStorage("showMenuBarIcon") var showMenuBarIcon = true

    private func environmentObjects(_ root: some View) -> some View {
        root
            .environmentObject(dashboardVM)
            .environmentObject(audio)
            .environmentObject(history)
            .environmentObject(launchManager)
            .environmentObject(audiobookVM)
            .environmentObject(onboarding)
            .environmentObject(identity)
            .environmentObject(permissions)
            .environmentObject(updater)
            .environmentObject(installer)
            .environmentObject(providers)
            .environmentObject(UsageStatsStore.shared)
            .environmentObject(dictation)
            .environmentObject(dictationTranscripts)
            .environmentObject(inbox)
            .environmentObject(studio)
            .environmentObject(localAPI)
            .environmentObject(shelfSettings)
            .environmentObject(shelfUploads)
    }

    private var menuPlayback: MenuBarPlayback {
        MenuBarPlayback(
            status: dashboardVM.status,
            audiobookActive: audiobookVM.nowPlaying != nil || audiobookVM.isPreparingPlayback,
            audioPlaying: audio.isPlaying
        )
    }

    var body: some Scene {
        WindowGroup(id: "dashboard") {
            Group {
                if RuntimeEnvironment.isRunningTests {
                    EmptyView()
                } else {
                    environmentObjects(VoqoraWindow())
                }
            }
        }
        .windowStyle(.hiddenTitleBar)
        .handlesExternalEvents(matching: ["dashboard"])
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appInfo) {
                Button("About Voqora") { AppWindows.openAbout() }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { AppWindows.openSettings(tab: .general) }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .help) {
                Button("Send Feedback…") { AppWindows.openFeedback() }
            }
        }

        Window(ReadingModeWindow.title, id: ReadingModeWindow.id) {
            Group {
                if RuntimeEnvironment.isRunningTests {
                    EmptyView()
                } else {
                    ReadingModeView()
                        .environmentObject(dashboardVM)
                        .environmentObject(audio)
                        .environmentObject(audiobookVM)
                }
            }
        }
        .defaultSize(width: 900, height: 720)

        MenuBarExtra(isInserted: Binding(
            get: { showMenuBarIcon },
            set: { AppPresence.setShowMenuBarIcon($0) }
        )) {
            Button {
                Task { await dashboardVM.speakSelection() }
            } label: {
                Label("Speak Selection", systemImage: "text.bubble")
            }

            if !dictationTranscripts.transcripts.isEmpty {
                Button("Paste Last Dictation", systemImage: "text.insert") { Task { await dictation.pasteLastTranscript() } }
            }

            if menuPlayback.canToggle || menuPlayback.canStop {
                Divider()
                if menuPlayback.canToggle {
                    Button {
                        dashboardVM.togglePlayback()
                    } label: {
                        if menuPlayback.isPlaying {
                            Label("Pause", systemImage: "pause.fill")
                        } else {
                            Label("Resume", systemImage: "play.fill")
                        }
                    }
                }
                if menuPlayback.canStop {
                    Button {
                        dashboardVM.stopPlayback()
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                    }
                }
            }

            Divider()

            if audio.canExportLastClip {
                Button {
                    dashboardVM.exportLastClip()
                } label: {
                    Label("Save Last Clip to Desktop", systemImage: "square.and.arrow.down")
                }
            }

            if let lastEntry = history.history.first {
                Button {
                    history.toggleFavorite(entry: lastEntry)
                } label: {
                    Label(
                        lastEntry.isFavorite ? "Unlike Last Clip" : "Like Last Clip",
                        systemImage: lastEntry.isFavorite ? "heart.fill" : "heart"
                    )
                }
            }

            Divider()

            Menu("Recent") {
                if history.history.isEmpty {
                    Text("No history yet")
                } else {
                    ForEach(history.history.prefix(5)) { entry in
                        Button(MenuBarPlayback.preview(entry.text)) {
                            Task { await SpeechSource.$current.withValue(.history) { await dashboardVM.speak(text: entry.text) } }
                        }
                    }
                    Divider()
                    Button("Clear History") { history.clearHistory() }
                }
            }

            if let book = audiobookVM.continueListeningBook {
                Button {
                    dashboardVM.openAudiobook(book.bookID)
                    WindowPresenter.shared.show()
                } label: {
                    Label("Continue: \(book.displayTitle)", systemImage: "book.fill")
                }
            }

            Button {
                dashboardVM.showLibrary()
                WindowPresenter.shared.show()
            } label: {
                Label("Open Audiobooks", systemImage: "books.vertical")
            }

            ReadingModeMenuButton()

            Divider()

            Button {
                dashboardVM.selectedTab = TabKey.home
                WindowPresenter.shared.show()
            } label: {
                Label("Open Voqora", systemImage: "macwindow")
            }

            Button {
                AppWindows.openSettings()
            } label: {
                Label("Settings…", systemImage: "gearshape")
            }

            Button {
                AppWindows.openAbout()
                Task { await updater.checkGitHubReleaseForUpdate() }
            } label: {
                Label(
                    updater.isCheckingForUpdates ? "Checking for Updates…" : "Check for Updates…",
                    systemImage: "arrow.triangle.2.circlepath"
                )
            }
            .disabled(updater.isCheckingForUpdates)

            Toggle(isOn: $launchManager.isLaunchAtLoginEnabled) {
                Label("Launch at Login", systemImage: "power")
            }

            Divider()

            Button("Quit Voqora") {
                dashboardVM.stopHeartbeat()
                backend.stop()
                NSApplication.shared.terminate(nil)
            }
        } label: {
            switch dashboardVM.status {
            case .thinking:
                Label("Processing", systemImage: "waveform.circle")
            case .speaking:
                Label("Speaking", systemImage: "waveform.circle.fill")
            default:
                Image("MenuBarIcon")
                    .accessibilityLabel("Voqora")
            }
        }
    }
}

struct MenuBarPlayback: Equatable {
    let status: AppStatus
    let audiobookActive: Bool
    let audioPlaying: Bool

    var canToggle: Bool {
        audiobookActive || status == .speaking || status == .paused
    }

    var canStop: Bool {
        canToggle || status == .thinking
    }

    var isPlaying: Bool {
        audiobookActive ? audioPlaying : status == .speaking
    }

    static func preview(_ text: String, limit: Int = 60) -> String {
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return flat.count > limit ? String(flat.prefix(limit)) + "…" : flat
    }
}
