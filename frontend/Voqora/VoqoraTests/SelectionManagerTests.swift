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

    func test_getSelectedText_readsAccessibilityOffTheMainThread() async {
        let original = SelectionManager.axSelectedTextReader
        defer { SelectionManager.axSelectedTextReader = original }
        let observed = LockedBox<Bool?>(nil)
        SelectionManager.axSelectedTextReader = { _ in
            observed.set(Thread.isMainThread)
            return "selected"
        }

        let text = await SelectionManager.getSelectedText()

        XCTAssertEqual(text, "selected")
        XCTAssertEqual(observed.value, false)
    }

    func test_getSelectedText_keepsMainActorResponsiveWhileReaderBlocks() async {
        let original = SelectionManager.axSelectedTextReader
        defer { SelectionManager.axSelectedTextReader = original }
        let release = DispatchSemaphore(value: 0)
        let started = DispatchSemaphore(value: 0)
        SelectionManager.axSelectedTextReader = { _ in
            started.signal()
            release.wait()
            return "slow"
        }

        let pending = Task { await SelectionManager.getSelectedText() }
        let didStart = await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: started.wait(timeout: .now() + 5) == .success) }
        }
        XCTAssertTrue(didStart)

        var mainActorTurns = 0
        for _ in 0 ..< 5 {
            await Task.yield()
            mainActorTurns += 1
        }
        XCTAssertEqual(mainActorTurns, 5)

        release.signal()
        let text = await pending.value
        XCTAssertEqual(text, "slow")
    }
}

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) {
        stored = value
    }

    var value: Value {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func set(_ newValue: Value) {
        lock.lock()
        stored = newValue
        lock.unlock()
    }
}
