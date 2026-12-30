@testable import Voqora
import XCTest

private enum DelayedAudioFailure: Error {
    case deliberatelyUnavailable
}

private enum LibraryLoadFailure: Error {
    case backendUnreachable
}

private actor LibraryLoadFailureSwitch {
    private var shouldFail = true

    func value() -> Bool {
        shouldFail
    }

    func clear() {
        shouldFail = false
    }
}

private actor DelayedAudioLoader {
    private var requested = false
    private var requestWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func load() async throws -> URL {
        requested = true
        requestWaiter?.resume()
        requestWaiter = nil
        await withCheckedContinuation { continuation in
            releaseWaiter = continuation
        }
        throw DelayedAudioFailure.deliberatelyUnavailable
    }

    func waitUntilRequested() async {
        guard !requested else { return }
        await withCheckedContinuation { continuation in
            requestWaiter = continuation
        }
    }

    func release() {
        releaseWaiter?.resume()
        releaseWaiter = nil
    }
}

private actor ResolutionGate {
    private var released = false
    private var releaseWaiter: CheckedContinuation<Void, Never>?
    private var waitingWaiter: CheckedContinuation<Void, Never>?

    func waitForRelease() async {
        guard !released else { return }
        await withCheckedContinuation { continuation in
            releaseWaiter = continuation
            waitingWaiter?.resume()
            waitingWaiter = nil
        }
    }

    func waitUntilWaiting() async {
        guard releaseWaiter == nil else { return }
        await withCheckedContinuation { continuation in
            waitingWaiter = continuation
        }
    }

    func release() {
        released = true
        releaseWaiter?.resume()
        releaseWaiter = nil
    }
}

@MainActor
final class AudiobookPlaybackStateTests: XCTestCase {
    func test_nowPlayingBar_isVisibleOnlyOutsideFullPlayer() {
        let viewModel = AudiobookViewModel(audio: AudioService(startingEngine: false), providers: StudioFixtures.providers(connected: false))
        XCTAssertFalse(viewModel.isNowPlayingBarVisible)

        viewModel.nowPlaying = makeBook()
        XCTAssertTrue(viewModel.isNowPlayingBarVisible)

        viewModel.isPlayerViewActive = true
        XCTAssertFalse(
            viewModel.isNowPlayingBarVisible,
            "The compact player must not render beneath the full audiobook player."
        )

        viewModel.isPlayerViewActive = false
        XCTAssertTrue(viewModel.isNowPlayingBarVisible)
    }

    func test_transportForAnotherBookLeavesThePlayingBookAlone() async {
        let audio = AudioService(startingEngine: false)
        let loader = DelayedAudioLoader()
        let viewModel = AudiobookViewModel(
            audio: audio,
            providers: StudioFixtures.providers(connected: false),
            localAudioURL: { _ in try await loader.load() }
        )
        viewModel.nowPlaying = makeBook(bookID: "playing")
        audio.duration = 100
        audio.currentTime = 50
        let viewed = makeBook(bookID: "viewed")

        viewModel.skip(by: 30, in: viewed)
        viewModel.jumpToPreviousSection(in: viewed)
        viewModel.jumpToNextSection(in: viewed)
        XCTAssertEqual(audio.currentTime, 50)

        viewModel.togglePlayback(of: viewed)
        await loader.waitUntilRequested()
        XCTAssertTrue(viewModel.isLoadingAudio)

        viewModel.stopPlayback()
        await loader.release()
    }

    func test_stopInvalidatesAnyInFlightBookLoad() async {
        let audio = AudioService(startingEngine: false)
        let loader = DelayedAudioLoader()
        let viewModel = AudiobookViewModel(
            audio: audio,
            providers: StudioFixtures.providers(connected: false),
            localAudioURL: { _ in try await loader.load() }
        )
        let before = viewModel.playbackGeneration

        viewModel.play(makeBook())
        await loader.waitUntilRequested()
        XCTAssertTrue(viewModel.isLoadingAudio)
        XCTAssertTrue(viewModel.isPreparingPlayback)

        viewModel.stopPlayback()
        await loader.release()
        try? await Task.sleep(nanoseconds: 25_000_000)

        XCTAssertGreaterThan(viewModel.playbackGeneration, before)
        XCTAssertFalse(viewModel.isLoadingAudio)
        XCTAssertFalse(viewModel.isPreparingPlayback)
        XCTAssertNil(viewModel.nowPlaying)
        XCTAssertNil(viewModel.toast)
        XCTAssertFalse(audio.isPlaying)
    }

    func test_stopPlayback_withFade_cancelsArmedSleepTimer() {
        let viewModel = AudiobookViewModel(audio: AudioService(startingEngine: false), providers: StudioFixtures.providers(connected: false))
        let book = makeBook(bookID: "b1", status: "done")
        viewModel.nowPlaying = book
        viewModel.startSleepTimer(.endOfBook, currentBook: book)
        XCTAssertTrue(viewModel.sleepUntilEndOfBook, "precondition: sleep timer armed")

        viewModel.stopPlayback(fadeOverSeconds: 0.12)

        XCTAssertFalse(
            viewModel.sleepUntilEndOfBook,
            "an interruption must cancel an armed sleep timer, not leave it running against whatever plays next"
        )
        XCTAssertNil(viewModel.sleepTimerEndsAt)
        XCTAssertNil(viewModel.nowPlaying, "interruption must still clear nowPlaying like a normal stop")
        XCTAssertEqual(viewModel.transcriptState, .idle)
    }

    func test_continueListening_fallsBackToABookWithSavedProgress() {
        let viewModel = AudiobookViewModel(audio: AudioService(startingEngine: false), providers: StudioFixtures.providers(connected: false))
        let fresh = makeBook(bookID: "fresh-book")
        let started = makeBook(bookID: "started-book")
        viewModel.books = [fresh, started]
        let previousLastPlayed = viewModel.lastPlayedBookID
        viewModel.lastPlayedBookID = "deleted-book"
        UserDefaults.standard.set(42.0, forKey: "bookPos_started-book")
        defer {
            UserDefaults.standard.removeObject(forKey: "bookPos_started-book")
            viewModel.lastPlayedBookID = previousLastPlayed
        }

        XCTAssertEqual(viewModel.continueListeningBook?.bookID, "started-book")
    }

    func test_pauseForSpeech_keepsTheExactResumePointAndTheBookToContinue() throws {
        let suiteName = "AudiobookPlaybackStateTests.\(UUID().uuidString)"
        let resumePoints = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let audio = AudioService(startingEngine: false)
        let viewModel = AudiobookViewModel(audio: audio, providers: StudioFixtures.providers(connected: false), resumePoints: resumePoints)
        let book = makeBook(bookID: "speech-pause-book", status: "done")
        viewModel.books = [book]
        viewModel.nowPlaying = book
        audio.duration = 600
        audio.currentTime = 123
        let previousLastPlayed = viewModel.lastPlayedBookID
        viewModel.lastPlayedBookID = "another-book"
        defer {
            resumePoints.discardTestSuite(suiteName)
            viewModel.lastPlayedBookID = previousLastPlayed
        }

        viewModel.pauseForSpeech(fadeOverSeconds: 0.12)

        XCTAssertNil(viewModel.nowPlaying)
        XCTAssertEqual(resumePoints.double(forKey: "bookPos_speech-pause-book"), 123)
        XCTAssertEqual(UserDefaults.standard.double(forKey: "bookPos_speech-pause-book"), 0)
        XCTAssertEqual(viewModel.lastPlayedBookID, "speech-pause-book")
        XCTAssertEqual(viewModel.continueListeningBook?.bookID, "speech-pause-book")
    }

    func test_pauseForSpeech_withNothingPlayingChangesNothing() {
        let viewModel = AudiobookViewModel(audio: AudioService(startingEngine: false), providers: StudioFixtures.providers(connected: false))
        let previousLastPlayed = viewModel.lastPlayedBookID
        viewModel.lastPlayedBookID = "kept-book"
        defer { viewModel.lastPlayedBookID = previousLastPlayed }

        viewModel.pauseForSpeech(fadeOverSeconds: 0.12)

        XCTAssertEqual(viewModel.lastPlayedBookID, "kept-book")
    }

    func test_endOfSectionSleep_followsPlaybackPositionNotWallClock() {
        let audio = AudioService(startingEngine: false)
        let viewModel = AudiobookViewModel(audio: audio, providers: StudioFixtures.providers(connected: false))
        let book = makeBook(
            bookID: "b1",
            sections: [
                AudiobookSection(title: "One", startPage: 1, endPage: 1, startTime: 0),
                AudiobookSection(title: "Two", startPage: 2, endPage: 2, startTime: 100),
            ],
            totalAudioSeconds: 200
        )
        viewModel.nowPlaying = book
        audio.currentTime = 40

        viewModel.startSleepTimer(.endOfSection, currentBook: book)

        XCTAssertTrue(viewModel.sleepAtEndOfSection)
        XCTAssertNil(viewModel.sleepTimerEndsAt, "a wall-clock deadline drifts while paused or at any speed but 1x")
        XCTAssertEqual(viewModel.sectionEnd(in: book), 100)

        audio.currentTime = 99.5
        XCTAssertNotNil(viewModel.nowPlaying, "a paused player must not be stopped by the section timer")
        XCTAssertTrue(viewModel.sleepAtEndOfSection)

        audio.currentTime = 150
        XCTAssertEqual(viewModel.sectionEnd(in: book), 200, "after a seek the timer follows the new section")
    }

    func test_stopPlayback_defaultParameter_behavesExactlyAsBefore() {
        let viewModel = AudiobookViewModel(audio: AudioService(startingEngine: false), providers: StudioFixtures.providers(connected: false))
        viewModel.nowPlaying = makeBook(bookID: "b1")

        viewModel.stopPlayback()

        XCTAssertNil(viewModel.nowPlaying)
        XCTAssertEqual(viewModel.transcriptState, .idle)
    }

    func test_libraryPollInterval_foreground_matchesExistingSSECadence() {
        XCTAssertEqual(
            AudiobookViewModel.libraryPollInterval(hasActiveSSE: false, isBackgrounded: false),
            5_000_000_000
        )
        XCTAssertEqual(
            AudiobookViewModel.libraryPollInterval(hasActiveSSE: true, isBackgrounded: false),
            15_000_000_000
        )
    }

    func test_libraryPollInterval_backgrounded_widensToSixtySecondFloor() {
        XCTAssertEqual(
            AudiobookViewModel.libraryPollInterval(hasActiveSSE: false, isBackgrounded: true),
            60_000_000_000
        )
        XCTAssertEqual(
            AudiobookViewModel.libraryPollInterval(hasActiveSSE: true, isBackgrounded: true),
            60_000_000_000
        )
    }

    func test_subscribe_supersededSubscriptionCannotApplyEventsOrClearNewerRegistration() async {
        var continuationA: AsyncStream<[String: Any]>.Continuation!
        let streamA = AsyncStream<[String: Any]> { continuationA = $0 }
        var continuationB: AsyncStream<[String: Any]>.Continuation!
        let streamB = AsyncStream<[String: Any]> { continuationB = $0 }
        var callCount = 0
        let viewModel = AudiobookViewModel(
            audio: AudioService(startingEngine: false),
            providers: StudioFixtures.providers(connected: false),
            subscribeToEvents: { _ in
                callCount += 1
                return callCount == 1 ? streamA : streamB
            }
        )

        viewModel.subscribe(to: "book1")
        try? await Task.sleep(nanoseconds: 10_000_000)
        viewModel.subscribe(to: "book1")
        try? await Task.sleep(nanoseconds: 10_000_000)
        XCTAssertNotNil(viewModel.sseTasks["book1"], "a live registration must exist after the second subscribe()")

        continuationA.yield([
            "type": "snapshot", "status": "cleaning",
            "phase_progress": ["page_done": 1, "page_total": 10],
        ])
        try? await Task.sleep(nanoseconds: 15_000_000)
        XCTAssertNil(
            viewModel.processingState["book1"],
            "the superseded subscription must not be able to apply events"
        )

        continuationB.yield([
            "type": "snapshot", "status": "cleaning",
            "phase_progress": ["page_done": 5, "page_total": 10],
        ])
        try? await Task.sleep(nanoseconds: 15_000_000)
        guard case let .cleaning(page, total) = viewModel.processingState["book1"] else {
            XCTFail("expected the current subscription's event to apply, got \(String(describing: viewModel.processingState["book1"]))")
            return
        }
        XCTAssertEqual(page, 5)
        XCTAssertEqual(total, 10)

        continuationA.finish()
        try? await Task.sleep(nanoseconds: 15_000_000)
        XCTAssertNotNil(viewModel.sseTasks["book1"], "an older task's deferred cleanup must not clear a newer registration")

        continuationB.finish()
    }

    func test_refresh_doesNotOverwriteProcessingState_forBookWithActiveSSE() async {
        let book = makeBook(bookID: "b1", status: "cleaning", pageDone: 1, pageTotal: 10)
        let viewModel = AudiobookViewModel(
            audio: AudioService(startingEngine: false),
            providers: StudioFixtures.providers(connected: false),
            subscribeToEvents: { _ in AsyncStream { _ in } }, // never yields; stays "active"
            listBooks: { [book] }
        )
        viewModel.subscribe(to: "b1")
        try? await Task.sleep(nanoseconds: 10_000_000)
        viewModel.processingState["b1"] = .generating(page: 9, total: 10)

        await viewModel.refresh()

        guard case let .generating(page, total) = viewModel.processingState["b1"] else {
            XCTFail("SSE-owned state must survive a poll refresh, got \(String(describing: viewModel.processingState["b1"]))")
            return
        }
        XCTAssertEqual(page, 9)
        XCTAssertEqual(total, 10)
    }

    func test_refresh_overlappingCalls_onlyNewerGenerationApplies() async {
        let staleBook = makeBook(bookID: "b1", status: "cleaning", pageDone: 1, pageTotal: 10)
        let freshBook = makeBook(bookID: "b1", status: "cleaning", pageDone: 5, pageTotal: 10)
        let gate = ResolutionGate()
        var callCount = 0
        let viewModel = AudiobookViewModel(
            audio: AudioService(startingEngine: false),
            providers: StudioFixtures.providers(connected: false),
            subscribeToEvents: { _ in AsyncStream { _ in } },
            listBooks: {
                callCount += 1
                if callCount == 1 {
                    await gate.waitForRelease() // first call: held open
                    return [staleBook]
                }
                return [freshBook] // second call: resolves immediately
            }
        )

        let firstRefresh = Task { await viewModel.refresh() }
        await gate.waitUntilWaiting()
        let secondRefresh = Task { await viewModel.refresh() }
        await secondRefresh.value
        await gate.release()
        await firstRefresh.value

        guard case let .cleaning(page, _) = viewModel.processingState["b1"] else {
            XCTFail("expected .cleaning, got \(String(describing: viewModel.processingState["b1"]))")
            return
        }
        XCTAssertEqual(page, 5, "the older, later-resolving refresh must not overwrite the newer one's result")
    }

    func test_applyCompletion_receiptOrderWins_notResolutionOrder() {
        let viewModel = AudiobookViewModel(audio: AudioService(startingEngine: false), providers: StudioFixtures.providers(connected: false))
        let bookA = makeBook(bookID: "A", status: "done")
        let bookB = makeBook(bookID: "B", status: "done")

        let generationA = viewModel.beginCompletionFetch()
        let generationB = viewModel.beginCompletionFetch()

        viewModel.applyCompletion(bookB, generation: generationB) // resolves first
        viewModel.applyCompletion(bookA, generation: generationA) // resolves later, but stale

        XCTAssertEqual(
            viewModel.completionSummary?.bookID, "B",
            "completionSummary must reflect the event received last (B), not whichever fetch resolved last (A)"
        )
    }

    func test_delete_cancelsAndRemovesSSETask_lateEventIsNoOp() async {
        var continuation: AsyncStream<[String: Any]>.Continuation!
        let stream = AsyncStream<[String: Any]> { continuation = $0 }
        let book = makeBook(bookID: "b1", status: "cleaning")
        let viewModel = AudiobookViewModel(
            audio: AudioService(startingEngine: false),
            providers: StudioFixtures.providers(connected: false),
            subscribeToEvents: { _ in stream }
        )

        viewModel.subscribe(to: "b1")
        try? await Task.sleep(nanoseconds: 10_000_000)
        XCTAssertNotNil(viewModel.sseTasks["b1"], "precondition: an active SSE task exists before delete()")

        viewModel.delete(book)
        XCTAssertNil(viewModel.sseTasks["b1"], "delete() must cancel and remove the book's SSE task")

        continuation.yield([
            "type": "snapshot", "status": "cleaning",
            "phase_progress": ["page_done": 3, "page_total": 10],
        ])
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertNil(
            viewModel.processingState["b1"],
            "a late SSE event after delete() must not resurrect processingState"
        )
        continuation.finish()
    }

    func test_completionObserver_attributesToTheSessionThatCompleted_notCurrentNowPlaying() {
        let bookPosKeyA = "bookPos_t10-book-a"
        let bookPosKeyB = "bookPos_t10-book-b"
        UserDefaults.standard.removeObject(forKey: bookPosKeyA)
        UserDefaults.standard.removeObject(forKey: bookPosKeyB)
        defer {
            UserDefaults.standard.removeObject(forKey: bookPosKeyA)
            UserDefaults.standard.removeObject(forKey: bookPosKeyB)
        }

        let audio = AudioService(startingEngine: false)
        let viewModel = AudiobookViewModel(audio: audio, providers: StudioFixtures.providers(connected: false))
        UserDefaults.standard.set(42.0, forKey: bookPosKeyA)
        UserDefaults.standard.set(7.0, forKey: bookPosKeyB)

        audio.duration = 600
        audio.completedSessionID = "t10-book-a"
        viewModel.nowPlaying = makeBook(bookID: "t10-book-b")

        audio.playbackCompleted = true

        XCTAssertEqual(
            UserDefaults.standard.double(forKey: bookPosKeyA), 600,
            "the session that actually completed (A) must be stored as finished at its full duration"
        )
        XCTAssertEqual(
            UserDefaults.standard.double(forKey: bookPosKeyB), 7.0,
            "book B's resume position must be untouched -- it did not complete"
        )
    }

    func test_completionMarksTheBookFinishedAndClearsItAsLastPlayed() throws {
        let suiteName = "AudiobookPlaybackStateTests.\(UUID().uuidString)"
        let resumePoints = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let audio = AudioService(startingEngine: false)
        let viewModel = AudiobookViewModel(audio: audio, providers: StudioFixtures.providers(connected: false), resumePoints: resumePoints)
        let book = makeBook(bookID: "finished-book", status: "done", totalAudioSeconds: 600)
        viewModel.books = [book]
        let previousLastPlayed = viewModel.lastPlayedBookID
        viewModel.lastPlayedBookID = book.bookID
        defer {
            resumePoints.discardTestSuite(suiteName)
            viewModel.lastPlayedBookID = previousLastPlayed
        }
        audio.duration = 600
        audio.completedSessionID = book.bookID

        audio.playbackCompleted = true

        XCTAssertEqual(viewModel.lastPlayedBookID, "")
        XCTAssertEqual(resumePoints.double(forKey: "bookPos_finished-book"), 600)
        XCTAssertEqual(viewModel.listenedFraction(for: book), 1)
        XCTAssertNil(viewModel.continueListeningBook, "a finished book must not be offered as Up next")
    }

    func test_continueListeningSkipsAFinishedLastPlayedBook() throws {
        let suiteName = "AudiobookPlaybackStateTests.\(UUID().uuidString)"
        let resumePoints = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let viewModel = AudiobookViewModel(
            audio: AudioService(startingEngine: false),
            providers: StudioFixtures.providers(connected: false),
            resumePoints: resumePoints
        )
        let finished = makeBook(bookID: "finished-book", status: "done", totalAudioSeconds: 600)
        let started = makeBook(bookID: "started-book", status: "done", totalAudioSeconds: 600)
        viewModel.books = [finished, started]
        resumePoints.set(600, forKey: "bookPos_finished-book")
        resumePoints.set(42, forKey: "bookPos_started-book")
        let previousLastPlayed = viewModel.lastPlayedBookID
        viewModel.lastPlayedBookID = finished.bookID
        defer {
            resumePoints.discardTestSuite(suiteName)
            viewModel.lastPlayedBookID = previousLastPlayed
        }

        XCTAssertEqual(viewModel.continueListeningBook?.bookID, "started-book")
    }

    func test_stoppingWithinFiveSecondsOfTheEndKeepsTheBookFinished() throws {
        let suiteName = "AudiobookPlaybackStateTests.\(UUID().uuidString)"
        let resumePoints = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let audio = AudioService(startingEngine: false)
        let viewModel = AudiobookViewModel(audio: audio, providers: StudioFixtures.providers(connected: false), resumePoints: resumePoints)
        let book = makeBook(bookID: "near-end-book", status: "done", totalAudioSeconds: 100)
        defer { resumePoints.discardTestSuite(suiteName) }
        viewModel.books = [book]
        viewModel.nowPlaying = book
        audio.duration = 100
        audio.currentTime = 98

        viewModel.stopPlayback()

        XCTAssertEqual(resumePoints.double(forKey: "bookPos_near-end-book"), 100)
        XCTAssertEqual(viewModel.listenedFraction(for: book), 1)
    }

    func test_resumingAFinishedBookStartsFromTheBeginning() {
        XCTAssertEqual(AudiobookViewModel.resumeStart(savedSeconds: 600, totalSeconds: 600), 0)
        XCTAssertEqual(AudiobookViewModel.resumeStart(savedSeconds: 590, totalSeconds: 600), 0)
        XCTAssertEqual(AudiobookViewModel.resumeStart(savedSeconds: 300, totalSeconds: 600), 300)
        XCTAssertEqual(AudiobookViewModel.resumeStart(savedSeconds: 1, totalSeconds: 600), 0)
    }

    func test_refresh_catchPath_setsLoadFailedFlag() async {
        let viewModel = AudiobookViewModel(
            audio: AudioService(startingEngine: false),
            providers: StudioFixtures.providers(connected: false),
            listBooks: { throw LibraryLoadFailure.backendUnreachable }
        )
        XCTAssertFalse(viewModel.loadFailed, "precondition: no failure yet")

        await viewModel.refresh()

        XCTAssertTrue(viewModel.loadFailed, "a failed refresh() must set a distinguishable flag")
        XCTAssertTrue(viewModel.hasLoadedOnce)
        XCTAssertNotNil(viewModel.toast, "the existing transient toast must still fire")
    }

    func test_refresh_clearsLoadFailedFlag_onNextSuccess() async {
        let failureSwitch = LibraryLoadFailureSwitch()
        let book = makeBook(bookID: "b1", status: "done")
        let viewModel = AudiobookViewModel(
            audio: AudioService(startingEngine: false),
            providers: StudioFixtures.providers(connected: false),
            subscribeToEvents: { _ in AsyncStream { _ in } },
            listBooks: {
                if await failureSwitch.value() {
                    throw LibraryLoadFailure.backendUnreachable
                }
                return [book]
            }
        )

        await viewModel.refresh()
        XCTAssertTrue(viewModel.loadFailed)

        await failureSwitch.clear()
        await viewModel.refresh()

        XCTAssertFalse(viewModel.loadFailed, "a subsequent successful refresh() must clear the flag")
    }

    func test_displayStatus_sectioning_returnsDistinctCase_notQueued() {
        let book = makeBook(status: "sectioning", pageDone: 3, pageTotal: 10)
        guard case let .sectioning(page, total) = book.displayStatus else {
            XCTFail("expected .sectioning, got \(book.displayStatus)")
            return
        }
        XCTAssertEqual(page, 3)
        XCTAssertEqual(total, 10)
        XCTAssertTrue(book.displayStatus.isProcessing)
    }

    func test_uploadedButUnstartedBook_isNotShownAsProcessing() {
        let book = makeBook(status: "ready", pageDone: 0, pageTotal: 11)
        XCTAssertEqual(book.displayStatus, .notStarted)
        XCTAssertFalse(book.displayStatus.isProcessing, "an unstarted upload must not look queued or keep polling")
    }

    func test_concatenating_isFinishing_notStillNarrating() {
        let book = makeBook(status: "concatenating", pageDone: 11, pageTotal: 11)
        XCTAssertEqual(book.displayStatus, .finishing)
        XCTAssertTrue(book.displayStatus.isProcessing)

        let viewModel = AudiobookViewModel(audio: AudioService(startingEngine: false), providers: StudioFixtures.providers(connected: false))
        viewModel.applyPhase(bookID: "b1", phase: "concatenating", page: 11, total: 11)
        XCTAssertEqual(viewModel.processingState["b1"], .finishing)
        viewModel.applyStatus(bookID: "b2", status: "concatenating", pageDone: 11, pageTotal: 11, error: nil)
        XCTAssertEqual(viewModel.processingState["b2"], .finishing)
    }

    func test_applyStatus_sectioning_setsSectioningState() {
        let viewModel = AudiobookViewModel(audio: AudioService(startingEngine: false), providers: StudioFixtures.providers(connected: false))
        viewModel.applyStatus(bookID: "b1", status: "sectioning", pageDone: 2, pageTotal: 5, error: nil)
        guard case let .sectioning(page, total) = viewModel.processingState["b1"] else {
            XCTFail("expected .sectioning, got \(String(describing: viewModel.processingState["b1"]))")
            return
        }
        XCTAssertEqual(page, 2)
        XCTAssertEqual(total, 5)
    }

    func test_applyPhase_sectioning_setsSectioningState_doesNotFreezeAtPriorPhase() {
        let viewModel = AudiobookViewModel(audio: AudioService(startingEngine: false), providers: StudioFixtures.providers(connected: false))
        viewModel.applyPhase(bookID: "b1", phase: "cleaning", page: 1, total: 5)
        viewModel.applyPhase(bookID: "b1", phase: "sectioning", page: 5, total: 5)
        guard case let .sectioning(page, total) = viewModel.processingState["b1"] else {
            XCTFail(
                "applyPhase(sectioning) must not silently no-op and leave the prior phase's " +
                    "state frozen, got \(String(describing: viewModel.processingState["b1"]))"
            )
            return
        }
        XCTAssertEqual(page, 5)
        XCTAssertEqual(total, 5)
    }

    func test_displayStatus_costApprovalCarriesPersistedAbsoluteCap() {
        let approval = CleanupBudget.CostApproval(
            requiredCapUsd: 2.75,
            currentCapUsd: 1.00,
            tier: "standard"
        )
        let book = makeBook(
            status: "needs_cost_approval",
            budget: CleanupBudget(capUsd: 1, actualUsd: 0.4, reservedUsd: 0.6, costApproval: approval)
        )

        guard case let .needsCostApproval(requiredCap) = book.displayStatus else {
            XCTFail("expected cost approval state, got \(book.displayStatus)")
            return
        }
        XCTAssertEqual(requiredCap, 2.75)
        XCTAssertFalse(book.displayStatus.isProcessing)
    }

    private func makeBook(
        bookID: String = "in-flight-book",
        status: String = "done",
        pageDone: Int = 1,
        pageTotal: Int = 1,
        budget: CleanupBudget? = nil,
        sections: [AudiobookSection] = [],
        totalAudioSeconds: Double = 0
    ) -> Audiobook {
        Audiobook(
            bookID: bookID,
            title: "In-flight book",
            createdAt: "2026-07-30T00:00:00Z",
            pageCount: 1,
            status: status,
            phaseProgress: PhaseProgress(pageDone: pageDone, pageTotal: pageTotal),
            sections: sections,
            pageToTime: [:],
            totalAudioSeconds: totalAudioSeconds,
            failedPages: [],
            estimated: nil,
            actual: nil,
            engine: "kokoro",
            voice: "af_bella",
            speed: 1,
            usesLLMCleanup: false,
            budget: budget,
            error: nil
        )
    }
}
