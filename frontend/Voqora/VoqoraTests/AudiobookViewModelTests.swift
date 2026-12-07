import Combine
@testable import Voqora
import XCTest

@MainActor
final class AudiobookViewModelTests: XCTestCase {
    private enum PlaybackFailure: Error {
        case unavailable
    }

    override func setUp() {
        super.setUp()
        BackendConnection.shared.invalidate()
    }

    private func makeVM(localAudioURL: (@MainActor (String) async throws -> URL)? = nil) -> AudiobookViewModel {
        AudiobookViewModel(audio: AudioService(startingEngine: false), providers: StudioFixtures.providers(connected: false), localAudioURL: localAudioURL)
    }

    private func makeBook(id: String = "book-1", status: String = "done") -> Audiobook {
        Audiobook(
            bookID: id,
            title: "Test Book.pdf",
            createdAt: "2026-01-01T00:00:00Z",
            pageCount: 10,
            status: status,
            phaseProgress: PhaseProgress(pageDone: 10, pageTotal: 10),
            sections: [],
            pageToTime: [:],
            totalAudioSeconds: 600,
            failedPages: [],
            estimated: nil,
            actual: nil,
            engine: "kokoro",
            voice: "af_bella",
            speed: 1.0,
            usesLLMCleanup: false,
            budget: nil,
            error: nil
        )
    }

    private func makeEstimate(bookID: String) -> AudiobookEstimateResponse {
        AudiobookEstimateResponse(
            bookID: bookID, title: "A", pageCount: 1, wordCountEstimate: 1,
            estimatedProcessingSeconds: 1, estimatedAudioSeconds: 1, estimatedCostUsd: 0,
            maximumCostUsd: nil, estimatedTokenCount: 1, isImageOnly: false, costWarning: false,
            duplicateOfBookID: nil, duplicateOfTitle: nil
        )
    }

    private func makeTempFile(named name: String, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data("content".utf8).write(to: url)
        return url
    }

    private func makeTempDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoqoraViewModelTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func waitUntil(_ condition: () -> Bool, attempts: Int = 100) async {
        for _ in 0 ..< attempts {
            if condition() {
                return
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func test_playerViewFlag_defaultsFalse() {
        XCTAssertFalse(makeVM().isPlayerViewActive)
    }

    func test_nowPlayingBar_hiddenWhenNothingPlayingRegardlessOfPlayerFlag() {
        let vm = makeVM()
        XCTAssertNil(vm.nowPlaying)
        XCTAssertFalse(vm.isNowPlayingBarVisible)

        vm.isPlayerViewActive = true
        XCTAssertFalse(vm.isNowPlayingBarVisible)
    }

    func test_nowPlayingBar_truthTable() {
        let vm = makeVM()
        vm.nowPlaying = makeBook()

        vm.isPlayerViewActive = false
        XCTAssertTrue(vm.isNowPlayingBarVisible)

        vm.isPlayerViewActive = true
        XCTAssertFalse(vm.isNowPlayingBarVisible)

        vm.isPlayerViewActive = false
        XCTAssertTrue(vm.isNowPlayingBarVisible)
    }

    func test_applyPhase_sectioning_isDistinctFromQueuedAndStaleCleaning() {
        let vm = makeVM()
        vm.applyPhase(bookID: "b", phase: "cleaning", page: 10, total: 10)
        vm.applyPhase(bookID: "b", phase: "sectioning", page: 0, total: 0)

        XCTAssertNotEqual(vm.processingState["b"], .cleaning(page: 10, total: 10))
        XCTAssertNotEqual(vm.processingState["b"], .queued)
        XCTAssertEqual(vm.processingState["b"], .sectioning(page: 0, total: 0))
    }

    func test_applyStatus_doneAndTerminalStatesReplaceProcessingState() {
        let vm = makeVM()
        vm.applyStatus(bookID: "b", status: "tts", pageDone: 3, pageTotal: 10, error: nil)
        XCTAssertEqual(vm.processingState["b"], .generating(page: 3, total: 10))

        vm.applyStatus(bookID: "b", status: "failed", pageDone: 3, pageTotal: 10, error: "boom")
        XCTAssertEqual(vm.processingState["b"], .failed(reason: "boom"))

        vm.applyStatus(bookID: "b", status: "done", pageDone: 0, pageTotal: 0, error: nil)
        XCTAssertEqual(vm.processingState["b"], .ready)
    }

    func test_applyPhase_unknownPhaseLeavesStateUntouched() {
        let vm = makeVM()
        vm.applyPhase(bookID: "b", phase: "tts", page: 4, total: 10)
        vm.applyPhase(bookID: "b", phase: "mystery", page: 0, total: 0)
        XCTAssertEqual(vm.processingState["b"], .generating(page: 4, total: 10))
    }

    func test_fullProcessingLifecycle_neverFallsBackToAnEarlierPhaseOrQueued() {
        let vm = makeVM()
        let bookID = "book-lifecycle"
        var seen: [ProcessingStatus] = []

        for phase in ["extracting", "cleaning", "sectioning", "tts"] {
            vm.applyPhase(bookID: bookID, phase: phase, page: 0, total: 0)
            for page in 1 ... 10 {
                vm.applyPhase(bookID: bookID, phase: phase, page: page, total: 10)
                seen.append(vm.processingState[bookID] ?? .queued)
            }
        }
        XCTAssertFalse(seen.contains(.queued))
        XCTAssertEqual(vm.processingState[bookID], .generating(page: 10, total: 10))

        vm.applyPhase(bookID: bookID, phase: "concatenating", page: 0, total: 0)
        XCTAssertEqual(vm.processingState[bookID], .finishing)
        XCTAssertTrue(vm.processingState[bookID]?.isProcessing ?? false)

        vm.applyStatus(bookID: bookID, status: "done", pageDone: 0, pageTotal: 0, error: nil)
        XCTAssertEqual(vm.processingState[bookID], .ready)
    }

    func test_playDifferentBook_savesOutgoingPositionAndCancelsItsSleepTimer() {
        let vm = makeVM { _ in throw PlaybackFailure.unavailable }
        let bookA = makeBook(id: "book-a-\(UUID().uuidString)")
        let bookB = makeBook(id: "book-b-\(UUID().uuidString)")
        let positionKey = "bookPos_\(bookA.bookID)"
        defer { UserDefaults.standard.removeObject(forKey: positionKey) }

        vm.nowPlaying = bookA
        vm.audio.currentTime = 42.0
        vm.audio.duration = 600.0
        vm.audio.isPlaying = true
        vm.audio.playbackCompleted = false
        vm.startSleepTimer(.fifteenMinutes, currentBook: bookA)
        XCTAssertNotNil(vm.sleepTimerEndsAt)

        vm.play(bookB)

        XCTAssertEqual(UserDefaults.standard.double(forKey: positionKey), 42.0)
        XCTAssertNil(vm.sleepTimerEndsAt)
        XCTAssertNil(vm.nowPlaying)
    }

    func test_playFailureAfterLocalAudioResolves_doesNotCommitNowPlaying() async {
        let vm = makeVM { _ in
            FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).wav")
        }
        let priorLastPlayed = vm.lastPlayedBookID

        vm.play(makeBook(id: "book-corrupt-\(UUID().uuidString)"))
        await waitUntil { !vm.isLoadingAudio }

        XCTAssertFalse(vm.isLoadingAudio)
        XCTAssertNil(vm.nowPlaying)
        XCTAssertEqual(vm.lastPlayedBookID, priorLastPlayed)
        XCTAssertEqual(vm.toast?.kind, .error)
    }

    func test_stopPlaybackImmediatelyAfterPlay_preventsResurrection() async {
        let vm = makeVM { _ in
            FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).wav")
        }
        vm.play(makeBook(id: "book-race-\(UUID().uuidString)"))
        vm.stopPlayback()

        try? await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertNil(vm.nowPlaying)
        XCTAssertFalse(vm.isLoadingAudio)
        XCTAssertNil(vm.toast)
    }

    func test_cancelUpload_duringInFlightUpload_preventsStaleStateAfterCompletion() async throws {
        let vm = makeVM()
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let document = try makeTempFile(named: "book.pdf", in: directory)

        vm.presentEstimate(for: document, voice: "af_bella", speed: 1.0, engine: "kokoro")
        XCTAssertEqual(vm.pendingDocument, document)
        XCTAssertTrue(vm.uploadInProgress)

        vm.cancelUpload()
        XCTAssertNil(vm.pendingDocument)
        XCTAssertNil(vm.pendingEstimate)
        XCTAssertFalse(vm.uploadInProgress)

        try? await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertNil(vm.pendingDocument)
        XCTAssertNil(vm.pendingEstimate)
        XCTAssertNil(vm.loadingError)
        XCTAssertNil(vm.toast)
    }

    func test_cancelUpload_presentsTheNextQueuedDocument() throws {
        let vm = makeVM()
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try makeTempFile(named: "first.pdf", in: directory)
        let second = try makeTempFile(named: "second.pdf", in: directory)

        vm.presentEstimate(for: first, voice: "af_bella", speed: 1.0, engine: "kokoro")
        vm.presentEstimate(for: second, voice: "af_bella", speed: 1.0, engine: "kokoro")
        XCTAssertEqual(vm.queuedUploadCount, 1)

        vm.cancelUpload()

        XCTAssertEqual(vm.queuedUploadCount, 0)
        XCTAssertEqual(vm.pendingDocument, second)
        vm.cancelUpload()
    }

    func test_startProcessingFailure_stillFlushesQueuedUpload() async throws {
        let vm = makeVM()
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let queued = try makeTempFile(named: "queued.pdf", in: directory)

        vm.pendingDocument = try makeTempFile(named: "a.pdf", in: directory)
        vm.pendingEstimate = makeEstimate(bookID: "book-a-\(UUID().uuidString)")
        vm.presentEstimate(for: queued, voice: "af_bella", speed: 1.0, engine: "kokoro")
        XCTAssertEqual(vm.queuedUploadCount, 1)

        vm.startProcessing(useCleanup: false)
        await waitUntil { !vm.startingProcessing && vm.queuedUploadCount == 0 }

        XCTAssertEqual(vm.queuedUploadCount, 0)
        XCTAssertEqual(vm.pendingDocument, queued)
        vm.cancelUpload()
    }

    func test_dropOfSeveralFiles_importsEverySupportedFile() async throws {
        let vm = makeVM()
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let urls = try ["one.pdf", "two.txt", "three.md"].map { try makeTempFile(named: $0, in: directory) }
        let providers = urls.map { NSItemProvider(object: $0 as NSURL) }

        XCTAssertTrue(vm.importDroppedDocuments(providers, defaultVoice: "af_bella", defaultSpeed: 1.0))
        await waitUntil { vm.pendingDocument != nil && vm.queuedUploadCount == 2 }

        XCTAssertEqual(vm.pendingDocument?.lastPathComponent, "one.pdf")
        XCTAssertEqual(vm.queuedUploadCount, 2)
        vm.cancelUpload()
        vm.cancelUpload()
        vm.cancelUpload()
    }

    func test_dropMixingSupportedAndUnsupportedFiles_importsTheSupportedOnesAndWarnsOnce() async throws {
        let vm = makeVM()
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let urls = try ["photo.png", "one.pdf", "song.mp3", "two.docx"].map { try makeTempFile(named: $0, in: directory) }
        let providers = urls.map { NSItemProvider(object: $0 as NSURL) }

        XCTAssertTrue(vm.importDroppedDocuments(providers, defaultVoice: "af_bella", defaultSpeed: 1.0))
        await waitUntil { vm.pendingDocument != nil && vm.queuedUploadCount == 1 && vm.toast?.kind == .info
            && vm.toast?.message.contains("support") == true
        }

        XCTAssertEqual(vm.pendingDocument?.lastPathComponent, "one.pdf")
        XCTAssertEqual(vm.queuedUploadCount, 1)
        XCTAssertTrue(vm.toast?.message.contains(AudiobookImportStaging.supportedFormatsDescription) ?? false)
        vm.cancelUpload()
        vm.cancelUpload()
    }

    func test_dropWithoutFileProviders_isNotHandled() {
        let vm = makeVM()
        XCTAssertFalse(vm.importDroppedDocuments([], defaultVoice: "af_bella", defaultSpeed: 1.0))
        let textOnly = NSItemProvider(object: "hello" as NSString)
        XCTAssertFalse(vm.importDroppedDocuments([textOnly], defaultVoice: "af_bella", defaultSpeed: 1.0))
    }

    func test_applyStalled_setsReconnectingState() {
        let vm = makeVM()
        vm.applyStalled(bookID: "book-stalled")
        XCTAssertEqual(vm.processingState["book-stalled"], .reconnecting)
        XCTAssertTrue(ProcessingStatus.reconnecting.isProcessing)
    }

    func test_applyStalled_isSupersededByNextRealEvent() {
        let vm = makeVM()
        vm.applyStalled(bookID: "book-recovering")
        vm.applyStatus(bookID: "book-recovering", status: "tts", pageDone: 3, pageTotal: 10, error: nil)
        XCTAssertEqual(vm.processingState["book-recovering"], .generating(page: 3, total: 10))
    }

    func test_cancelBook_showsToastOnFailure() async {
        let vm = makeVM()
        XCTAssertNil(vm.toast)

        vm.cancel(makeBook(id: "book-cancel-fail-\(UUID().uuidString)"))
        await waitUntil { vm.toast != nil }

        XCTAssertEqual(vm.toast?.kind, .error)
    }

    func test_aFinishedBookLeavesItsProcessingRingWhenTheStreamSaysDone() async {
        LibraryStubURLProtocol.install { _ in .json(200, "{}") }
        defer { LibraryStubURLProtocol.reset() }
        let done = makeBook(id: "book-done", status: "done")
        let (stream, continuation) = AsyncStream<[String: Any]>.makeStream()
        let vm = AudiobookViewModel(
            service: LibraryStubURLProtocol.makeService(),
            audio: AudioService(startingEngine: false),
            providers: StudioFixtures.providers(connected: false),
            subscribeToEvents: { _ in stream },
            listBooks: { [done] }
        )
        vm.subscribe(to: "book-done")
        vm.applyStatus(bookID: "book-done", status: "tts", pageDone: 10, pageTotal: 10, error: nil)

        continuation.yield(["type": "done"])
        await waitUntil { vm.processingState["book-done"] == .ready }

        XCTAssertEqual(vm.processingState["book-done"], .ready)
        continuation.finish()
    }

    func test_aPollCancelledByLeavingTheLibraryShowsNoError() async {
        let gate = ListGate()
        let vm = AudiobookViewModel(
            audio: AudioService(startingEngine: false),
            providers: StudioFixtures.providers(connected: false),
            listBooks: {
                await gate.wait()
                throw URLError(.cancelled)
            }
        )

        vm.startPolling()
        await gate.waitUntilWaiting()
        vm.stopPolling()
        gate.release()
        try? await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertNil(vm.toast)
        XCTAssertFalse(vm.loadFailed)
    }

    func test_repeatedLibraryLoadFailuresShowOneToast() async {
        let vm = AudiobookViewModel(
            audio: AudioService(startingEngine: false),
            providers: StudioFixtures.providers(connected: false),
            listBooks: { throw URLError(.cannotConnectToHost) }
        )

        await vm.refresh()
        let first = vm.toast?.id
        await vm.refresh()

        XCTAssertNotNil(first)
        XCTAssertEqual(vm.toast?.id, first)
        XCTAssertTrue(vm.loadFailed)
    }

    func test_deleteRemovesTheBookResumePointFromTheInjectedDefaults() async throws {
        LibraryStubURLProtocol.install { _ in .json(200, "{}") }
        defer { LibraryStubURLProtocol.reset() }
        let suiteName = "AudiobookViewModelTests.\(UUID().uuidString)"
        let resumePoints = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { resumePoints.discardTestSuite(suiteName) }
        let book = makeBook(id: "deleted-book")
        let vm = AudiobookViewModel(
            service: LibraryStubURLProtocol.makeService(),
            audio: AudioService(startingEngine: false),
            providers: StudioFixtures.providers(connected: false),
            resumePoints: resumePoints,
            listBooks: { [] }
        )
        vm.nowPlaying = book
        vm.audio.duration = 600
        vm.audio.currentTime = 120

        vm.delete(book)

        XCTAssertNil(resumePoints.object(forKey: "bookPos_deleted-book"), "stopping must not rewrite a deleted book's position")
        await waitUntil { LibraryStubURLProtocol.requests.contains { $0.method == "DELETE" } }
    }

    func test_refreshOfAnUnchangedLibraryDoesNotRepublishBooks() async {
        let book = makeBook(id: "steady-book")
        let vm = AudiobookViewModel(
            audio: AudioService(startingEngine: false),
            providers: StudioFixtures.providers(connected: false),
            listBooks: { [book] }
        )
        await vm.refresh()
        var publishes = 0
        let subscription = vm.$books.dropFirst().sink { _ in publishes += 1 }
        defer { subscription.cancel() }

        await vm.refresh()

        XCTAssertEqual(publishes, 0)
        XCTAssertEqual(vm.books, [book])
    }

    func test_applyStatusAndPhaseWithTheSameValueDoNotRepublishProcessingState() {
        let vm = makeVM()
        vm.applyStatus(bookID: "b1", status: "tts", pageDone: 3, pageTotal: 10, error: nil)
        var publishes = 0
        let subscription = vm.$processingState.dropFirst().sink { _ in publishes += 1 }
        defer { subscription.cancel() }

        vm.applyStatus(bookID: "b1", status: "tts", pageDone: 3, pageTotal: 10, error: nil)
        vm.applyPhase(bookID: "b1", phase: "tts", page: 3, total: 10)

        XCTAssertEqual(publishes, 0)
        XCTAssertEqual(vm.processingState["b1"], .generating(page: 3, total: 10))
    }

    func test_aRefreshInFlightDuringDeleteAllDoesNotBringBooksBack() async {
        LibraryStubURLProtocol.install { _ in .json(200, "{}") }
        defer { LibraryStubURLProtocol.reset() }
        let gate = ListGate()
        let book = makeBook()
        let vm = AudiobookViewModel(
            service: LibraryStubURLProtocol.makeService(),
            audio: AudioService(startingEngine: false),
            providers: StudioFixtures.providers(connected: false),
            listBooks: { await gate.wait(); return [book] }
        )

        let refresh = Task { await vm.refresh() }
        await gate.waitUntilWaiting()
        let deleted = await vm.deleteAllBooksForErasure()
        gate.release()
        await refresh.value

        XCTAssertTrue(deleted)
        XCTAssertTrue(vm.books.isEmpty, "A library listing taken before the erase must not repopulate it")
    }
}

@MainActor
private final class ListGate {
    private var waiter: CheckedContinuation<Void, Never>?
    private var waitingSignal: CheckedContinuation<Void, Never>?

    func wait() async {
        await withCheckedContinuation { continuation in
            waiter = continuation
            waitingSignal?.resume()
            waitingSignal = nil
        }
    }

    func waitUntilWaiting() async {
        guard waiter == nil else { return }
        await withCheckedContinuation { waitingSignal = $0 }
    }

    func release() {
        waiter?.resume()
        waiter = nil
    }
}
