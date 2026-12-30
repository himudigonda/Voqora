import AppKit
import Combine
import CryptoKit
@testable import Voqora
import XCTest

@MainActor
final class DashboardViewModelTests: XCTestCase {
    private var testDefaults: UserDefaults!
    private let testDefaultsSuite = "DashboardViewModelTests.runtime"

    override func setUp() {
        super.setUp()
        testDefaults = UserDefaults(suiteName: testDefaultsSuite)!
        testDefaults.discardTestSuite(testDefaultsSuite)
    }

    override func tearDown() {
        testDefaults.discardTestSuite(testDefaultsSuite)
        testDefaults = nil
        super.tearDown()
    }

    func test_voiceDefaultsMigration_resetsOldVersionAndUnknownVoicesButKeepsCatalogVoices() throws {
        let suiteName = "DashboardViewModelTests.voiceDefaultsMigration.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.discardTestSuite(suiteName) }

        defaults.set("zf_xiaoxiao", forKey: "selectedVoice")
        defaults.set("zf_xiaoxiao", forKey: "defaultBookVoice")
        defaults.set(6, forKey: "voiceDefaultsMigrationVersion")

        XCTAssertTrue(DashboardViewModel.applyVoiceDefaultsMigrationIfNeeded(defaults: defaults))
        XCTAssertEqual(defaults.string(forKey: "selectedVoice"), "af_bella")
        XCTAssertEqual(defaults.string(forKey: "defaultBookVoice"), "af_bella")

        defaults.set("xx_unknown", forKey: "selectedVoice")
        defaults.set("jf_alpha", forKey: "defaultBookVoice")
        defaults.set(8, forKey: "voiceDefaultsMigrationVersion")
        XCTAssertTrue(DashboardViewModel.applyVoiceDefaultsMigrationIfNeeded(defaults: defaults))
        XCTAssertEqual(defaults.string(forKey: "selectedVoice"), "af_bella")
        XCTAssertEqual(defaults.string(forKey: "defaultBookVoice"), "af_bella")

        defaults.set("zf_xiaoxiao", forKey: "selectedVoice")
        defaults.set("hf_alpha", forKey: "defaultBookVoice")
        XCTAssertFalse(DashboardViewModel.applyVoiceDefaultsMigrationIfNeeded(defaults: defaults))
        XCTAssertEqual(defaults.string(forKey: "selectedVoice"), "zf_xiaoxiao")
        XCTAssertEqual(defaults.string(forKey: "defaultBookVoice"), "hf_alpha")

        defaults.set("bf_emma", forKey: "selectedVoice")
        XCTAssertFalse(DashboardViewModel.applyVoiceDefaultsMigrationIfNeeded(defaults: defaults))
        XCTAssertEqual(defaults.string(forKey: "selectedVoice"), "bf_emma")
    }

    func test_voiceDefaultsMigration_keepsEngineVoicesAcrossLaunch() throws {
        let suiteName = "DashboardViewModelTests.engineVoices.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.discardTestSuite(suiteName) }

        defaults.set(7, forKey: "voiceDefaultsMigrationVersion")
        defaults.set("ming:US_James", forKey: "selectedVoice")
        defaults.set("supertonic:M1", forKey: "defaultBookVoice")

        XCTAssertFalse(DashboardViewModel.applyVoiceDefaultsMigrationIfNeeded(defaults: defaults))
        XCTAssertEqual(defaults.string(forKey: "selectedVoice"), "ming:US_James")
        XCTAssertEqual(defaults.string(forKey: "defaultBookVoice"), "supertonic:M1")
    }

    private func makeVM() -> DashboardViewModel {
        DashboardViewModel(
            backend: BackendService(),
            system: SystemService(),
            audio: AudioService(),
            history: HistoryManager(),
            startsBackgroundWork: false,
            defaults: testDefaults
        )
    }

    private func makeWarmupVM() -> DashboardViewModel {
        DashboardViewModel(
            backend: BackendService(
                connection: BackendConnection(baseURL: TestLinks.url("http://127.0.0.1:9"), token: "warm-token"),
                warmSession: LibraryStubURLProtocol.makeSession()
            ),
            system: SystemService(),
            audio: AudioService(),
            history: HistoryManager(),
            startsBackgroundWork: false,
            defaults: testDefaults
        )
    }

    private func warmRequests() -> [LibraryStubURLProtocol.Recorded] {
        LibraryStubURLProtocol.requests.filter { $0.method == "POST" && $0.path == "/prewarm" }
    }

    private func waitForWarmRequests(_ count: Int) async {
        var attempts = 0
        while warmRequests().count < count, attempts < 100 {
            attempts += 1
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func test_selectingAnyVoiceWarmsItWithTheSentenceItsSampleSpeaks() async throws {
        for voice in ["af_heart", "supertonic:F2", "ming:US_James"] {
            LibraryStubURLProtocol.install { _ in .json(200, #"{"status":"warming"}"#) }
            defer { LibraryStubURLProtocol.reset() }
            let vm = makeWarmupVM()
            vm.speechSpeed = 1.25
            vm.selectedVoice = voice
            vm.isBackendOnline = true
            await waitForWarmRequests(1)

            let request = try XCTUnwrap(warmRequests().first, voice)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
            XCTAssertEqual(body["voice"] as? String, voice)
            XCTAssertEqual(body["speed"] as? Double, 1.25)
            XCTAssertEqual(body["text"] as? String, "The quick brown fox jumps over the lazy dog.")
        }
    }

    func test_rapidVoiceChangesWarmOnlyTheLastVoice() async throws {
        LibraryStubURLProtocol.install { _ in .json(200, #"{"status":"warming"}"#) }
        defer { LibraryStubURLProtocol.reset() }
        let vm = makeWarmupVM()
        vm.isBackendOnline = true
        vm.selectedVoice = "ming:US_James"
        vm.selectedVoice = "af_heart"
        await waitForWarmRequests(1)
        try? await Task.sleep(nanoseconds: 500_000_000)

        XCTAssertEqual(warmRequests().count, 1)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(warmRequests().first).body) as? [String: Any])
        XCTAssertEqual(body["voice"] as? String, "af_heart")
    }

    func test_backendLaunchReturnsAnUnloadedModelsMemory() {
        let environment = BackendService.launchEnvironment(base: ["HOME": "/Users/test", "VOQORA_IPC_TOKEN": "stale"], token: "fresh")

        XCTAssertEqual(environment["MallocLargeCache"], "0")
        XCTAssertEqual(environment["VOQORA_IPC_TOKEN"], "fresh")
        XCTAssertEqual(environment["HOME"], "/Users/test")
    }

    func test_healthNamesEveryLoadedEngine() {
        XCTAssertEqual(BackendService.loadedEngines(in: Data(#"{"loaded":false,"loaded_engines":["ming"]}"#.utf8)), ["ming"])
        XCTAssertEqual(BackendService.loadedEngines(in: Data(#"{"loaded":true}"#.utf8)), [])
    }

    func test_preparingLabelShowsHowMuchIsBuffered() {
        XCTAssertEqual(DashboardViewModel.preparingLabel(buffered: nil), "Preparing…")
        XCTAssertEqual(DashboardViewModel.preparingLabel(buffered: 0.428), "Buffering 42%")
    }

    func test_fastFailedBackendDoesNotRetainDeadProcessOwnership() {
        let temporarySupport = FileManager.default.temporaryDirectory
            .appendingPathComponent("voqora-backend-fast-exit-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporarySupport) }

        let backend = BackendService(
            executableOverride: URL(fileURLWithPath: "/usr/bin/false"),
            applicationSupportOverride: temporarySupport
        )
        backend.start()

        let exited = expectation(description: "fast failing backend releases ownership")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.25) {
            XCTAssertFalse(backend.hasOwnedProcess)
            XCTAssertFalse(backend.isLaunching)
            XCTAssertEqual(backend.lastLaunchFailure, "The local speech engine stopped unexpectedly.")
            exited.fulfill()
        }
        wait(for: [exited], timeout: 2)
    }

    func test_backgroundWork_startsOnlyOnceAfterExplicitLaunchPreparation() {
        let vm = makeVM()
        XCTAssertFalse(vm.backgroundWorkStarted)

        vm.startBackgroundWork()
        XCTAssertTrue(vm.backgroundWorkStarted)

        vm.startBackgroundWork()
        XCTAssertTrue(vm.backgroundWorkStarted)
        vm.stopHeartbeat()
    }

    func test_backendResponseValidation_acceptsOnlySuccessfulWavStreams() throws {
        let ok = try XCTUnwrap(try HTTPURLResponse(
            url: XCTUnwrap(URL(string: "http://localhost/speak")),
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "audio/wav"]
        ))
        let serverError = try XCTUnwrap(try HTTPURLResponse(
            url: XCTUnwrap(URL(string: "http://localhost/speak")),
            statusCode: 500,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        ))

        XCTAssertTrue(BackendService.isExpectedAudioResponse(ok))
        XCTAssertFalse(BackendService.isExpectedAudioResponse(serverError))
        XCTAssertFalse(BackendService.isExpectedAudioResponse(nil))
    }

    func test_speechFailureCopyDistinguishesValidationFromConnectivity() {
        XCTAssertEqual(
            DashboardViewModel.speechFailureMessage(for: BackendService.StreamError.rejectedResponse(statusCode: 422)),
            "That selection is empty or too long. Try a shorter passage."
        )
        XCTAssertEqual(
            DashboardViewModel.speechFailureMessage(for: BackendService.StreamError.rejectedResponse(statusCode: 503)),
            "Voqora's local speech engine is still warming up. Try again in a moment."
        )
        XCTAssertEqual(
            DashboardViewModel.speechFailureMessage(for: BackendService.StreamError.unexpectedResponse),
            "Voqora could not reach the local speech engine. Try again."
        )
    }

    func test_backendMarker_usesArchiveIdentity_andPreservesOlderBuildFallback() {
        XCTAssertEqual(
            LaunchManager.backendMarker(bundleVersion: "1.0.2", archiveBuildID: "abc123\n"),
            "archive:abc123"
        )
        XCTAssertEqual(
            LaunchManager.backendMarker(bundleVersion: "1.0.2", archiveBuildID: "  "),
            "version:1.0.2"
        )
        XCTAssertEqual(
            LaunchManager.backendMarker(bundleVersion: "1.0.2", archiveBuildID: nil),
            "version:1.0.2"
        )
    }

    func test_backendStagingCleanup_removesOnlyOldMatchingDirectories() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoqoraLaunchManagerTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let oldStaging = root.appendingPathComponent(".backend-staging-old", isDirectory: true)
        let newStaging = root.appendingPathComponent(".backend-staging-new", isDirectory: true)
        let unrelated = root.appendingPathComponent("audiobooks", isDirectory: true)
        try FileManager.default.createDirectory(at: oldStaging, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: newStaging, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: true)

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-3600)],
            ofItemAtPath: oldStaging.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-30)],
            ofItemAtPath: newStaging.path
        )

        LaunchManager.removeStaleBackendStagingDirectories(
            in: root,
            fileManager: .default,
            now: now,
            minimumAge: 60
        )

        XCTAssertFalse(FileManager.default.fileExists(atPath: oldStaging.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: newStaging.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }

    func test_installValidatedBackend_replacesOnlyAfterStagedServerExists() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoqoraBackendInstallTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let installed = root.appendingPathComponent("VoqoraServer", isDirectory: true)
        let installedExecutable = installed.appendingPathComponent("VoqoraServer")
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: installedExecutable)

        let missingStaged = root.appendingPathComponent("missing", isDirectory: true)
        XCTAssertThrowsError(
            try LaunchManager.installValidatedBackend(
                from: missingStaged,
                to: installed,
                fileManager: .default
            )
        )
        XCTAssertEqual(try String(contentsOf: installedExecutable, encoding: .utf8), "old")

        let staged = root.appendingPathComponent("staged", isDirectory: true)
        let stagedExecutable = staged.appendingPathComponent("VoqoraServer")
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: stagedExecutable)

        try LaunchManager.installValidatedBackend(from: staged, to: installed, fileManager: .default)
        XCTAssertEqual(
            try String(contentsOf: installed.appendingPathComponent("VoqoraServer"), encoding: .utf8),
            "new"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
    }

    func test_runtimeValidationRejectsTamperedAndUnexpectedFiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoqoraRuntimeValidationTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let runtime = root.appendingPathComponent("VoqoraServer", isDirectory: true)
        try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true)

        let original = Data("verified executable".utf8)
        let executable = runtime.appendingPathComponent("VoqoraServer")
        try original.write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let hash = SHA256.hash(data: original).map { String(format: "%02x", $0) }.joined()
        let manifest = LaunchManager.RuntimeManifest(
            format: 1,
            version: "1.2.3",
            archiveSHA256: String(repeating: "a", count: 64),
            root: "VoqoraServer",
            files: [.init(path: "VoqoraServer", sha256: hash, mode: 0o755)]
        )

        XCTAssertNoThrow(try LaunchManager.validateInstalledRuntime(at: runtime, manifest: manifest))

        try Data("tampered".utf8).write(to: executable)
        XCTAssertThrowsError(try LaunchManager.validateInstalledRuntime(at: runtime, manifest: manifest))

        try original.write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        try Data("unexpected".utf8).write(to: runtime.appendingPathComponent("extra"))
        XCTAssertThrowsError(try LaunchManager.validateInstalledRuntime(at: runtime, manifest: manifest))
    }

    func test_togglePlayback_with_zero_duration_sets_error() {
        let vm = makeVM()
        XCTAssertEqual(vm.audio.duration, 0)

        vm.togglePlayback()

        if case let .error(msg) = vm.status {
            XCTAssertTrue(msg.contains("Nothing to play"), "expected error pill, got: \(msg)")
        } else {
            XCTFail("expected .error status, got \(vm.status)")
        }
    }

    func test_stopPlayback_returnsTheTTSStateToReady() {
        let vm = makeVM()
        vm.status = .thinking

        vm.stopPlayback()

        XCTAssertEqual(vm.status, .ready)
    }

    func test_pauseSpeechForDictation_stopsPendingSpeech() {
        let vm = makeVM()
        vm.status = .thinking

        vm.pauseSpeechForDictation()

        XCTAssertEqual(vm.status, .ready)
    }

    func test_pauseSpeechForDictation_leavesIdlePlaybackAlone() {
        let vm = makeVM()
        let before = vm.status

        vm.pauseSpeechForDictation()

        XCTAssertEqual(vm.status, before)
    }

    func test_stopPlayback_whenAudiobookPlaying_resetsDashboardStatusToReady() {
        let audio = AudioService(startingEngine: false)
        let vm = DashboardViewModel(
            backend: BackendService(),
            system: SystemService(),
            audio: audio,
            history: HistoryManager(),
            startsBackgroundWork: false,
            defaults: testDefaults
        )
        let audiobookVM = AudiobookViewModel(audio: audio, providers: StudioFixtures.providers(connected: false))
        vm.audiobookVM = audiobookVM

        audiobookVM.nowPlaying = Audiobook(
            bookID: "b1",
            title: "Regression Book",
            createdAt: "2026-07-30T00:00:00Z",
            pageCount: 1,
            status: "done",
            phaseProgress: PhaseProgress(pageDone: 1, pageTotal: 1),
            sections: [],
            pageToTime: [:],
            totalAudioSeconds: 0,
            failedPages: [],
            estimated: nil,
            actual: nil,
            engine: "kokoro",
            voice: "af_bella",
            speed: 1,
            usesLLMCleanup: false,
            budget: nil,
            error: nil
        )
        audio.isPlaying = true
        XCTAssertEqual(vm.status, .speaking, "precondition: sink reports speaking while audio.isPlaying")

        vm.stopPlayback()

        XCTAssertNil(audiobookVM.nowPlaying, "the audiobook must actually stop")
        XCTAssertEqual(
            vm.status, .ready,
            "status must not stay stuck at .paused after a manual audiobook stop routed through DashboardViewModel"
        )
    }

    func test_anAudioOutputFailureIsShownToTheUser() {
        let audio = AudioService(startingEngine: false, offlineRendering: true, startEngine: { _ in throw CocoaError(.featureUnsupported) })
        let vm = DashboardViewModel(
            backend: BackendService(),
            system: SystemService(),
            audio: audio,
            history: HistoryManager(),
            startsBackgroundWork: false,
            defaults: testDefaults
        )

        audio.prepareForStream()
        audio.playChunk(Data(count: 48044), volume: 1)
        audio.finishStream()

        XCTAssertEqual(vm.status, .error(DashboardViewModel.outputFailureMessage))
    }

    func test_isPlayingDoesNotFlipToSpeakingUntilFirstChunkArrives() {
        let audio = AudioService()
        let vm = DashboardViewModel(
            backend: BackendService(),
            system: SystemService(),
            audio: audio,
            history: HistoryManager(),
            startsBackgroundWork: false,
            defaults: testDefaults
        )
        vm.awaitingFirstChunk = true

        audio.isPlaying = true
        XCTAssertNotEqual(vm.status, .speaking, "the loading state must hold until the first chunk arrives")

        audio.isPlaying = false
        vm.awaitingFirstChunk = false
        audio.isPlaying = true
        XCTAssertEqual(vm.status, .speaking)
    }

    func test_stopPlaybackClearsAwaitingFirstChunk() {
        let vm = makeVM()
        vm.awaitingFirstChunk = true

        vm.stopPlayback()

        XCTAssertFalse(vm.awaitingFirstChunk)
    }

    func test_togglePlayback_error_current_reset_returns_to_ready() {
        let vm = makeVM()
        vm.togglePlayback() // sets .error

        vm.resetPlaybackError(for: vm.errorResetGeneration)

        XCTAssertEqual(vm.status, .ready)
    }

    func test_togglePlayback_twice_in_a_row_does_not_double_schedule_clear() {
        let vm = makeVM()
        vm.togglePlayback() // .error #1
        let firstGeneration = vm.errorResetGeneration
        vm.togglePlayback() // .error #2
        let secondGeneration = vm.errorResetGeneration

        if case .error = vm.status {} else {
            XCTFail("expected .error after two toggles; got \(vm.status)")
        }

        vm.resetPlaybackError(for: firstGeneration)
        if case .error = vm.status {} else {
            XCTFail("the cancelled reset cleared the second error too early")
        }

        vm.resetPlaybackError(for: secondGeneration)
        XCTAssertEqual(vm.status, .ready)
    }

    func test_currentVoiceDisplay_humanizes_voice_id() {
        let vm = makeVM()
        vm.selectedVoice = "af_bella"
        XCTAssertEqual(vm.currentVoiceDisplay, "Bella")

        vm.selectedVoice = "bm_george"
        XCTAssertEqual(vm.currentVoiceDisplay, "George")
    }

    func test_selectedVoice_startsBellaThenPersistsAnIntentionalChoice() {
        let initial = makeVM()
        XCTAssertEqual(initial.selectedVoice, "af_bella")

        initial.selectedVoice = "bf_emma"
        let restored = makeVM()

        XCTAssertEqual(restored.selectedVoice, "bf_emma")
    }

    func test_selectedNonEnglishVoice_survivesRelaunch() {
        let initial = makeVM()
        initial.selectedVoice = "hf_alpha"
        let restored = makeVM()

        XCTAssertEqual(restored.selectedVoice, "hf_alpha")
        XCTAssertEqual(restored.currentVoiceDisplay, "Aanya")
    }

    func test_voiceName_usesCatalogNameWhenKnownAndHumanizesOtherwise() {
        XCTAssertEqual(DashboardViewModel.voiceName(for: "hf_alpha"), "Aanya")
        XCTAssertEqual(DashboardViewModel.voiceName(for: "zm_yunyang"), "Yunyang")
        XCTAssertEqual(DashboardViewModel.voiceName(for: "xx_nobody"), "Nobody")
    }

    func test_voiceCatalog_hasTwentyEightVoicesInEightLanguages() {
        XCTAssertEqual(DashboardViewModel.voiceCatalog.count, 28)
        XCTAssertEqual(DashboardViewModel.availableVoices.count, 28)
        let languages = Set(DashboardViewModel.voiceCatalog.map { DashboardViewModel.langCode(forVoice: $0.id) })
        XCTAssertEqual(languages, ["en-us", "en-gb", "es", "fr-fr", "it", "pt-br", "hi", "cmn"])
    }

    func test_voiceCatalog_keepsOriginalEnglishVoices() {
        let ids = Set(DashboardViewModel.voiceCatalog.map(\.id))
        for id in ["af_bella", "af_sarah", "am_adam", "am_michael", "bf_emma", "bf_isabella", "bm_george", "bm_lewis"] {
            XCTAssertTrue(ids.contains(id), "\(id) dropped")
        }
    }

    func test_voiceCatalog_hasNoJapaneseVoices() {
        for voice in DashboardViewModel.voiceCatalog {
            XCTAssertFalse(voice.id.hasPrefix("j"), "\(voice.id) must not be exposed")
        }
    }

    func test_voiceCatalog_idsAreUniqueAndLabelled() {
        let ids = DashboardViewModel.voiceCatalog.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
        for voice in DashboardViewModel.voiceCatalog {
            XCTAssertFalse(voice.name.isEmpty)
            XCTAssertTrue(voice.id.contains("_"))
        }
    }

    func test_languageGroups_coverEveryVoiceExactlyOnce() {
        let grouped = DashboardViewModel.languageGroups.flatMap { $0.voices.map(\.id) }
        XCTAssertEqual(grouped.sorted(), DashboardViewModel.voiceCatalog.map(\.id).sorted())
        XCTAssertEqual(DashboardViewModel.languageGroups.map(\.id), [
            "English (US)", "English (UK)", "Spanish", "French", "Italian", "Portuguese", "Hindi", "Mandarin",
        ])
    }

    func test_onlyMandarinGroupIsBeta() {
        for group in DashboardViewModel.languageGroups {
            XCTAssertEqual(group.beta, group.id == "Mandarin", group.id)
        }
        XCTAssertEqual(DashboardViewModel.voicesByID["zf_xiaoxiao"]?.display, "🇨🇳 Xiaoxiao (Beta)")
        XCTAssertEqual(DashboardViewModel.voicesByID["ff_siwis"]?.display, "🇫🇷 Siwis")
    }

    func test_sampleSentence_isNativeToTheVoiceLanguage() {
        XCTAssertEqual(DashboardViewModel.sampleSentence(forVoice: "af_bella"), "The quick brown fox jumps over the lazy dog.")
        XCTAssertTrue(DashboardViewModel.sampleSentence(forVoice: "ff_siwis").hasPrefix("Le vif renard"))
        XCTAssertTrue(DashboardViewModel.sampleSentence(forVoice: "zf_xiaoxiao").contains("狐狸"))
    }

    func test_isOnline_reflects_isBackendOnline() {
        let vm = makeVM()
        XCTAssertFalse(vm.isOnline)
        vm.isBackendOnline = true
        XCTAssertTrue(vm.isOnline)
        vm.isBackendOnline = false
        XCTAssertFalse(vm.isOnline)
    }

    func test_status_equality_for_all_cases() {
        XCTAssertEqual(AppStatus.ready, AppStatus.ready)
        XCTAssertEqual(AppStatus.error("hi"), AppStatus.error("hi"))
        XCTAssertNotEqual(AppStatus.error("a"), AppStatus.error("b"))
        XCTAssertNotEqual(AppStatus.ready, AppStatus.speaking)
    }

    func test_heartbeatDelay_foreground_matchesExistingOnlineOfflineCadence() {
        XCTAssertEqual(DashboardViewModel.heartbeatDelay(isOnline: true, isBackgrounded: false), 5_000_000_000)
        XCTAssertEqual(DashboardViewModel.heartbeatDelay(isOnline: false, isBackgrounded: false), 500_000_000)
    }

    func test_heartbeatDelay_backgrounded_widensToThirtySecondFloor() {
        XCTAssertEqual(DashboardViewModel.heartbeatDelay(isOnline: true, isBackgrounded: true), 30_000_000_000)
        XCTAssertEqual(DashboardViewModel.heartbeatDelay(isOnline: false, isBackgrounded: true), 30_000_000_000)
    }

    func test_heartbeatDelay_beforeFirstConnectionIgnoresBackgroundFloor() {
        XCTAssertEqual(DashboardViewModel.heartbeatDelay(isOnline: false, isBackgrounded: true, hasConnected: false), 500_000_000)
    }

    func test_heartbeatDelay_offlineStaysFastThroughColdStartThenBacksOff() {
        let limit = DashboardViewModel.offlineFastPollFailures
        XCTAssertEqual(DashboardViewModel.heartbeatDelay(isOnline: false, isBackgrounded: false, consecutiveFailures: limit), 500_000_000)
        XCTAssertEqual(DashboardViewModel.heartbeatDelay(isOnline: false, isBackgrounded: false, consecutiveFailures: limit + 1), 1_000_000_000)
        XCTAssertEqual(DashboardViewModel.heartbeatDelay(isOnline: false, isBackgrounded: false, consecutiveFailures: 10000), 30_000_000_000)
        XCTAssertEqual(DashboardViewModel.heartbeatDelay(isOnline: true, isBackgrounded: false, consecutiveFailures: 10000), 5_000_000_000)
    }

    func test_heartbeatOutcome_singleMissWhileOnline_isDebouncedNotReportedOffline() {
        let outcome = DashboardViewModel.heartbeatOutcome(
            rawOnline: false, wasOnline: true, previousConsecutiveFailures: 0
        )
        XCTAssertTrue(outcome.isOnline, "one missed poll must not flip the app to OFFLINE / cancel playback")
        XCTAssertEqual(outcome.consecutiveFailures, 1)
        XCTAssertFalse(outcome.shouldForceRestart)
    }

    func test_heartbeatOutcome_secondConsecutiveMissWhileOnline_reportsOffline() {
        let outcome = DashboardViewModel.heartbeatOutcome(
            rawOnline: false, wasOnline: true, previousConsecutiveFailures: 1
        )
        XCTAssertFalse(outcome.isOnline)
        XCTAssertEqual(outcome.consecutiveFailures, 2)
    }

    func test_heartbeatOutcome_recoveryIsImmediate_noDebounceOnTheWayBackOnline() {
        let outcome = DashboardViewModel.heartbeatOutcome(
            rawOnline: true, wasOnline: false, previousConsecutiveFailures: 5
        )
        XCTAssertTrue(outcome.isOnline)
        XCTAssertEqual(outcome.consecutiveFailures, 0)
    }

    func test_heartbeatOutcome_alreadyOffline_reportsRawStateImmediately() {
        let outcome = DashboardViewModel.heartbeatOutcome(
            rawOnline: false, wasOnline: false, previousConsecutiveFailures: 0
        )
        XCTAssertFalse(outcome.isOnline)
    }

    func test_heartbeatOutcome_sustainedFailuresPastInterval_requestsForceRestartOnce() {
        let atThreshold = DashboardViewModel.heartbeatOutcome(
            rawOnline: false, wasOnline: false, previousConsecutiveFailures: 9,
            hungProcessRestartInterval: 10
        )
        XCTAssertEqual(atThreshold.consecutiveFailures, 10)
        XCTAssertTrue(atThreshold.shouldForceRestart, "a live-but-unresponsive backend must eventually be force-restarted, not stay OFFLINE forever")

        let justPast = DashboardViewModel.heartbeatOutcome(
            rawOnline: false, wasOnline: false, previousConsecutiveFailures: 10,
            hungProcessRestartInterval: 10
        )
        XCTAssertFalse(justPast.shouldForceRestart, "should not fire again until the next interval boundary")
    }

    func test_shouldPrewarmOnPasteboardChange_firesOnNewTextCopyWhileColdAndOnline() {
        XCTAssertTrue(DashboardViewModel.shouldPrewarmOnPasteboardChange(
            currentChangeCount: 2, lastChangeCount: 1,
            isBackendOnline: true, isModelLoaded: false, hasReadableStringContent: true
        ))
    }

    func test_shouldPrewarmOnPasteboardChange_skipsWhenModelAlreadyLoaded() {
        XCTAssertFalse(DashboardViewModel.shouldPrewarmOnPasteboardChange(
            currentChangeCount: 2, lastChangeCount: 1,
            isBackendOnline: true, isModelLoaded: true, hasReadableStringContent: true
        ))
    }

    func test_shouldPrewarmOnPasteboardChange_skipsWhenBackendOffline() {
        XCTAssertFalse(DashboardViewModel.shouldPrewarmOnPasteboardChange(
            currentChangeCount: 2, lastChangeCount: 1,
            isBackendOnline: false, isModelLoaded: false, hasReadableStringContent: true
        ))
    }

    func test_shouldPrewarmOnPasteboardChange_skipsWhenChangeCountUnchanged() {
        XCTAssertFalse(DashboardViewModel.shouldPrewarmOnPasteboardChange(
            currentChangeCount: 1, lastChangeCount: 1,
            isBackendOnline: true, isModelLoaded: false, hasReadableStringContent: true
        ))
    }

    func test_shouldPrewarmOnPasteboardChange_skipsNonTextCopiesLikeImagesOrFiles() {
        XCTAssertFalse(DashboardViewModel.shouldPrewarmOnPasteboardChange(
            currentChangeCount: 2, lastChangeCount: 1,
            isBackendOnline: true, isModelLoaded: false, hasReadableStringContent: false
        ))
    }

    func test_diagnosticContextRedactsSecretsAndSourceContent() {
        let canary = "CANARY_SOURCE_PROSE_do_not_export"
        let key = "AIzaSyDUMMY-should-never-reach-a-log"
        let token = String(repeating: "a", count: 64)

        let safe = VoqoraLog.redactedContext([
            "text": canary,
            "apiKey": key,
            "ipcToken": token,
            "page": "4",
        ])

        XCTAssertEqual(safe["text_redacted"], "true")
        XCTAssertEqual(safe["apiKey_redacted"], "true")
        XCTAssertEqual(safe["ipcToken_redacted"], "true")
        XCTAssertEqual(safe["page"], "4")
        XCTAssertFalse(safe.values.contains(canary))
        XCTAssertFalse(safe.values.contains(key))
        XCTAssertFalse(safe.values.contains(token))
    }

    private func makeAppearanceViewModel() -> DashboardViewModel {
        DashboardViewModel(
            backend: BackendService(),
            system: SystemService(),
            audio: AudioService(startingEngine: false),
            history: HistoryManager(),
            startsBackgroundWork: false,
            defaults: testDefaults
        )
    }

    private func assertAppearanceChangePublishes(
        _ label: String,
        mutate: (DashboardViewModel) -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let vm = makeAppearanceViewModel()
        var published = 0
        let token = vm.objectWillChange.sink { _ in published += 1 }
        defer { token.cancel() }

        mutate(vm)

        XCTAssertGreaterThan(
            published, 0,
            "Changing \(label) must republish, or views holding the view model keep the previous appearance until relaunch.",
            file: file, line: line
        )
    }

    func test_appearancePreferenceChangesRepublishToObservingViews() {
        let originalAccent = UserDefaults.standard.string(forKey: "accentColorID")
        let originalFont = UserDefaults.standard.string(forKey: "selectedFontName")
        let originalTheme = UserDefaults.standard.string(forKey: "appTheme")
        defer {
            restoreStandardDefault("accentColorID", to: originalAccent)
            restoreStandardDefault("selectedFontName", to: originalFont)
            restoreStandardDefault("appTheme", to: originalTheme)
        }

        assertAppearanceChangePublishes("accentColorID") { vm in
            vm.accentColorID = vm.accentColorID == .sage ? .teal : .sage
        }
        assertAppearanceChangePublishes("selectedFontName") { vm in
            vm.selectedFontName = vm.selectedFontName == "System Rounded" ? "Menlo" : "System Rounded"
        }
        assertAppearanceChangePublishes("appTheme") { vm in
            vm.appTheme = vm.appTheme == "dark" ? "light" : "dark"
        }
    }

    private func restoreStandardDefault(_ key: String, to value: String?) {
        if let value {
            UserDefaults.standard.set(value, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    func test_focusedTextInputKeepsEditingShortcutPrecedence() {
        XCTAssertTrue(VoqoraApp.focusedTextInputOwnsShortcut(responder: NSTextView()))
        XCTAssertFalse(VoqoraApp.focusedTextInputOwnsShortcut(responder: NSView()))
    }
}
