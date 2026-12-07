@testable import Voqora
import XCTest

@MainActor
final class SelectionManagerTests: XCTestCase {
    func test_snapshotAndRestore_roundTripsOriginalContent() {
        let pasteboard = NSPasteboard(name: .init("com.himudigonda.Voqora.SelectionManagerTests"))
        pasteboard.clearContents()
        pasteboard.setString("original clipboard contents", forType: .string)

        let snapshot = SelectionManager.snapshotPasteboard(pasteboard)

        pasteboard.clearContents()
        pasteboard.setString("text copied by the Cmd+C fallback", forType: .string)
        XCTAssertEqual(pasteboard.string(forType: .string), "text copied by the Cmd+C fallback")

        SelectionManager.restorePasteboard(snapshot, pasteboard: pasteboard)

        XCTAssertEqual(pasteboard.string(forType: .string), "original clipboard contents")
    }

    func test_restoreIsSafeWhenNothingWasWrittenSinceTheSnapshot() {
        XCTAssertTrue(SelectionManager.isSafeToRestorePasteboard(originalChangeCount: 4, copiedChangeCount: nil, currentChangeCount: 4))
    }

    func test_restoreIsSafeWhenOnlyTheObservedCopyIsOnThePasteboard() {
        XCTAssertTrue(SelectionManager.isSafeToRestorePasteboard(originalChangeCount: 4, copiedChangeCount: 5, currentChangeCount: 5))
    }

    func test_restoreIsSkippedAfterAnUnobservedLateWrite() {
        XCTAssertFalse(SelectionManager.isSafeToRestorePasteboard(originalChangeCount: 4, copiedChangeCount: 5, currentChangeCount: 6))
    }

    func test_restoreIsSkippedWhenACopyLandsAfterTheWindowClosed() {
        XCTAssertFalse(SelectionManager.isSafeToRestorePasteboard(originalChangeCount: 4, copiedChangeCount: nil, currentChangeCount: 5))
    }

    func test_snapshotAndRestore_emptyPasteboardStaysEmpty() {
        let pasteboard = NSPasteboard(name: .init("com.himudigonda.Voqora.SelectionManagerTests.empty"))
        pasteboard.clearContents()

        let snapshot = SelectionManager.snapshotPasteboard(pasteboard)
        XCTAssertTrue(snapshot.isEmpty)

        pasteboard.setString("text copied by the Cmd+C fallback", forType: .string)
        SelectionManager.restorePasteboard(snapshot, pasteboard: pasteboard)

        XCTAssertNil(pasteboard.string(forType: .string))
    }
}
