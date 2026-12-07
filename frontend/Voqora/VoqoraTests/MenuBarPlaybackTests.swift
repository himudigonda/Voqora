@testable import Voqora
import XCTest

final class MenuBarPlaybackTests: XCTestCase {
    func testIdleHidesPlaybackControls() {
        let state = MenuBarPlayback(status: .ready, audiobookActive: false, audioPlaying: false)
        XCTAssertFalse(state.canToggle)
        XCTAssertFalse(state.canStop)
    }

    func testAudiobookPlaybackIsControllableWhileStatusIsReady() {
        let playing = MenuBarPlayback(status: .ready, audiobookActive: true, audioPlaying: true)
        XCTAssertTrue(playing.canToggle)
        XCTAssertTrue(playing.canStop)
        XCTAssertTrue(playing.isPlaying)
        let paused = MenuBarPlayback(status: .ready, audiobookActive: true, audioPlaying: false)
        XCTAssertFalse(paused.isPlaying)
    }

    func testThinkingCanOnlyStop() {
        let state = MenuBarPlayback(status: .thinking, audiobookActive: false, audioPlaying: false)
        XCTAssertFalse(state.canToggle)
        XCTAssertTrue(state.canStop)
    }

    func testPreviewFlattensNewlinesAndTruncates() {
        XCTAssertEqual(MenuBarPlayback.preview("a\n\nb\tc"), "a b c")
        XCTAssertEqual(MenuBarPlayback.preview(String(repeating: "x", count: 70)), String(repeating: "x", count: 60) + "…")
    }
}
