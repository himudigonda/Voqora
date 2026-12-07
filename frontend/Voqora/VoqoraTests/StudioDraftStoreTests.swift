import Foundation
@testable import Voqora
import XCTest

@MainActor
final class StudioDraftStoreTests: XCTestCase {
    private var url: URL!

    override func setUp() {
        super.setUp()
        url = StudioFixtures.temporaryURL()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        super.tearDown()
    }

    private func settle(_ store: StudioDraftStore) async {
        await StudioFixtures.waitUntil { store.persistedRevision == store.revision }
    }

    func test_savedDraftsReloadNewestFirst() async {
        let store = StudioDraftStore(storageURL: url)
        let older = PodcastDraft(script: StudioFixtures.script(), updatedAt: Date(timeIntervalSince1970: 1000))
        var newerScript = StudioFixtures.script(turns: 3)
        newerScript.title = "Second"
        let newer = PodcastDraft(script: newerScript, updatedAt: Date(timeIntervalSince1970: 2000), basedOnBookID: "book-1")

        store.save(older)
        store.save(newer)
        await settle(store)
        let reloaded = StudioDraftStore(storageURL: url)

        XCTAssertEqual(reloaded.drafts.map(\.id), [newer.id, older.id])
        XCTAssertEqual(reloaded.drafts.first?.script.title, "Second")
        XCTAssertEqual(reloaded.drafts.first?.script.turns.count, 3)
        XCTAssertEqual(reloaded.drafts.first?.basedOnBookID, "book-1")
        XCTAssertNil(reloaded.persistenceError)
    }

    func test_savingMoreThanAHundredScriptsKeepsEveryOne() async {
        let store = StudioDraftStore(storageURL: url)
        let oldest = PodcastDraft(script: StudioFixtures.script(), updatedAt: Date(timeIntervalSince1970: 0))
        store.save(oldest)

        for index in 1 ... 100 {
            store.save(PodcastDraft(script: StudioFixtures.script(), updatedAt: Date(timeIntervalSince1970: Double(index))))
        }
        await settle(store)

        let reloaded = StudioDraftStore(storageURL: url)
        XCTAssertEqual(reloaded.drafts.count, 101)
        XCTAssertNotNil(reloaded.draft(withID: oldest.id))
    }

    func test_savingAgainReplacesTheDraft() async {
        let store = StudioDraftStore(storageURL: url)
        var draft = PodcastDraft(script: StudioFixtures.script())
        store.save(draft)
        draft.script.title = "Renamed"
        draft.updatedAt = Date()

        store.save(draft)
        await settle(store)

        XCTAssertEqual(store.drafts.count, 1)
        XCTAssertEqual(StudioDraftStore(storageURL: url).draft(withID: draft.id)?.script.title, "Renamed")
    }

    func test_deleteRemovesTheDraftFromDisk() async {
        let store = StudioDraftStore(storageURL: url)
        let draft = PodcastDraft(script: StudioFixtures.script())
        store.save(draft)

        store.delete(draft.id)
        await settle(store)

        XCTAssertTrue(store.drafts.isEmpty)
        XCTAssertTrue(StudioDraftStore(storageURL: url).drafts.isEmpty)
    }

    func test_unreadableFileIsSetAsideWithAMessage() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: url)

        let store = StudioDraftStore(storageURL: url)

        XCTAssertTrue(store.drafts.isEmpty)
        XCTAssertNotNil(store.persistenceError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let siblings = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        XCTAssertTrue(siblings.contains { $0.contains("unreadable") })
    }

    func test_corruptEntriesAreSkipped() async throws {
        let store = StudioDraftStore(storageURL: url)
        let draft = PodcastDraft(script: StudioFixtures.script())
        store.save(draft)
        await settle(store)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var drafts = try XCTUnwrap(object["drafts"] as? [Any])
        drafts.append(["id": "nope"])
        object["drafts"] = drafts
        try JSONSerialization.data(withJSONObject: object).write(to: url)

        let reloaded = StudioDraftStore(storageURL: url)

        XCTAssertEqual(reloaded.drafts.map(\.id), [draft.id])
        XCTAssertNil(reloaded.persistenceError)
    }

    func test_unwritableLocationReportsError() async throws {
        let blocker = url.deletingLastPathComponent()
        try Data("file".utf8).write(to: blocker)
        let store = StudioDraftStore(storageURL: url)

        store.save(PodcastDraft(script: StudioFixtures.script()))
        await StudioFixtures.waitUntil { store.persistenceError != nil }

        XCTAssertNotNil(store.persistenceError)
        try? FileManager.default.removeItem(at: blocker)
    }

    func test_retryPersistenceWritesOnceTheLocationIsWritable() async throws {
        let blocker = url.deletingLastPathComponent()
        try Data("file".utf8).write(to: blocker)
        let store = StudioDraftStore(storageURL: url)
        let draft = PodcastDraft(script: StudioFixtures.script())
        store.save(draft)
        await StudioFixtures.waitUntil { store.persistenceError != nil }
        try FileManager.default.removeItem(at: blocker)

        store.retryPersistence()
        await StudioFixtures.waitUntil { store.persistenceError == nil && store.persistedRevision == store.revision }

        XCTAssertNil(store.persistenceError)
        XCTAssertEqual(StudioDraftStore(storageURL: url).draft(withID: draft.id)?.id, draft.id)
    }

    func test_fileWriterNeverReplacesNewerDataWithAnOlderWrite() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let writer = DraftFileWriter(url: url)

        try writer.write(Data("newer".utf8), revision: 2)
        try writer.write(Data("older".utf8), revision: 1)

        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "newer")
    }

    func test_eraseAllClearsMemoryAndFileAndIsIdempotent() async throws {
        let store = StudioDraftStore(storageURL: url)
        store.save(PodcastDraft(script: StudioFixtures.script()))
        await settle(store)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        try store.eraseAll()

        XCTAssertTrue(store.drafts.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNoThrow(try store.eraseAll())
        XCTAssertTrue(StudioDraftStore(storageURL: url).drafts.isEmpty)
    }

    func test_eraseAllDiscardsAPendingAutosave() async throws {
        let store = StudioDraftStore(storageURL: url, writeDelayNanoseconds: 20_000_000)
        store.autosave(PodcastDraft(script: StudioFixtures.script()))

        try store.eraseAll()
        try await Task.sleep(nanoseconds: 120_000_000)

        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func test_autosaveUpdatesMemoryNowAndWritesTheFileLater() async {
        let store = StudioDraftStore(storageURL: url, writeDelayNanoseconds: 40_000_000)
        let draft = PodcastDraft(script: StudioFixtures.script())

        store.autosave(draft)

        XCTAssertEqual(store.drafts.map(\.id), [draft.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        await StudioFixtures.waitUntil { FileManager.default.fileExists(atPath: url.path) }
        XCTAssertEqual(StudioDraftStore(storageURL: url).drafts.map(\.id), [draft.id])
    }

    func test_rapidAutosavesCoalesceIntoOneWriteOfTheLatestDraft() async {
        let store = StudioDraftStore(storageURL: url, writeDelayNanoseconds: 60_000_000)
        var draft = PodcastDraft(script: StudioFixtures.script())
        for index in 0 ..< 20 {
            draft.script.title = "Edit \(index)"
            draft.updatedAt = Date()
            store.autosave(draft)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        await StudioFixtures.waitUntil { FileManager.default.fileExists(atPath: url.path) }

        XCTAssertEqual(StudioDraftStore(storageURL: url).drafts.first?.script.title, "Edit 19")
    }

    func test_flushWritesPendingAutosaveImmediately() {
        let store = StudioDraftStore(storageURL: url, writeDelayNanoseconds: 60_000_000_000)
        let draft = PodcastDraft(script: StudioFixtures.script())
        store.autosave(draft)

        store.flush()

        XCTAssertEqual(StudioDraftStore(storageURL: url).drafts.map(\.id), [draft.id])
        XCTAssertNil(store.persistenceError)
    }

    func test_flushWithNothingPendingDoesNotTouchTheFile() {
        let store = StudioDraftStore(storageURL: url)

        store.flush()

        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func test_explicitSaveFlushesEarlierAutosavesToo() async {
        let store = StudioDraftStore(storageURL: url, writeDelayNanoseconds: 60_000_000_000)
        let first = PodcastDraft(script: StudioFixtures.script(), updatedAt: Date(timeIntervalSince1970: 1000))
        let second = PodcastDraft(script: StudioFixtures.script(), updatedAt: Date(timeIntervalSince1970: 2000))
        store.autosave(first)

        store.save(second)
        await settle(store)

        XCTAssertEqual(StudioDraftStore(storageURL: url).drafts.map(\.id), [second.id, first.id])
    }
}
