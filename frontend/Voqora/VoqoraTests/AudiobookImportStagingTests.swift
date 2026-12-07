import UniformTypeIdentifiers
@testable import Voqora
import XCTest

final class AudiobookImportStagingTests: XCTestCase {
    func test_stageDocument_preservesFilenameAndUsesUniqueDirectories() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoqoraImportTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let source = root.appendingPathComponent("reading.pdf")
        try Data("%PDF-test".utf8).write(to: source)
        let stagingRoot = root.appendingPathComponent("staging", isDirectory: true)

        let first = try AudiobookImportStaging.stageDocument(from: source, in: stagingRoot)
        let second = try AudiobookImportStaging.stageDocument(from: source, in: stagingRoot)

        XCTAssertEqual(first.lastPathComponent, "reading.pdf")
        XCTAssertEqual(try Data(contentsOf: first), Data("%PDF-test".utf8))
        XCTAssertNotEqual(first.deletingLastPathComponent(), second.deletingLastPathComponent())

        AudiobookImportStaging.discard(first, in: stagingRoot)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func test_stageDocumentInBackground_copiesTheFileAndRejectsUnsupportedFiles() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoqoraImportTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let source = root.appendingPathComponent("notes.md")
        try Data("# Notes".utf8).write(to: source)
        let staged = try await AudiobookImportStaging.stageDocumentInBackground(from: source, in: root.appendingPathComponent("staging", isDirectory: true))

        XCTAssertEqual(staged.lastPathComponent, "notes.md")
        XCTAssertEqual(try Data(contentsOf: staged), Data("# Notes".utf8))

        let unsupported = root.appendingPathComponent("notes.rtf")
        try Data("notes".utf8).write(to: unsupported)
        do {
            _ = try await AudiobookImportStaging.stageDocumentInBackground(from: unsupported, in: root)
            XCTFail("Unsupported files must not stage")
        } catch {
            XCTAssertTrue(error is AudiobookImportStaging.StagingError)
        }
    }

    func test_stageDocument_rejectsUnsupportedFilesAndDiscardProtectsUnrelatedData() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoqoraImportTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let textFile = root.appendingPathComponent("notes.txt")
        try Data("notes".utf8).write(to: textFile)
        XCTAssertNoThrow(try AudiobookImportStaging.stageDocument(from: textFile, in: root))

        let unsupported = root.appendingPathComponent("notes.rtf")
        try Data("notes".utf8).write(to: unsupported)
        XCTAssertThrowsError(try AudiobookImportStaging.stageDocument(from: unsupported, in: root))

        let unrelated = root.appendingPathComponent("other-temp", isDirectory: true)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: true)
        let unrelatedFile = unrelated.appendingPathComponent("keep.pdf")
        try Data("keep".utf8).write(to: unrelatedFile)
        AudiobookImportStaging.discard(unrelatedFile, in: root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelatedFile.path))
    }

    func test_supportedFormatsAreOneExplicitProductContract() {
        for ext in ["pdf", "epub", "txt", "docx", "md", "html", "htm", "EPUB", "HTML"] {
            XCTAssertTrue(AudiobookImportStaging.supports(URL(fileURLWithPath: "/tmp/book.\(ext)")))
        }
        XCTAssertFalse(AudiobookImportStaging.supports(URL(fileURLWithPath: "/tmp/book.rtf")))
        XCTAssertFalse(AudiobookImportStaging.supports(URL(fileURLWithPath: "/tmp/book.mobi")))
        XCTAssertTrue(AudiobookImportStaging.supportedFormatsDescription.contains("Markdown"))
        XCTAssertTrue(AudiobookImportStaging.supportedFormatsDescription.contains("EPUB"))
        XCTAssertTrue(AudiobookImportStaging.supportedFormatsDescription.contains("HTML"))
    }

    func test_openPanelOffersEPUBAndWebPages() {
        let types = AudiobookImportStaging.documentTypes
        XCTAssertTrue(types.contains(.epub))
        XCTAssertTrue(types.contains(.html))
        XCTAssertTrue(types.contains(.pdf))
    }

    func test_displayNameStripsTheNewExtensions() {
        XCTAssertEqual(AudiobookImportStaging.displayName(from: "Moby_Dick.epub"), "Moby Dick")
        XCTAssertEqual(AudiobookImportStaging.displayName(from: "Saved Article.HTML"), "Saved Article")
        XCTAssertEqual(AudiobookImportStaging.displayName(from: "page.htm"), "page")
    }

    func test_displayName_turnsFilenamesIntoReadableTitles() {
        XCTAssertEqual(AudiobookImportStaging.displayName(from: "market_mechanics_crash_course.md"), "market mechanics crash course")
        XCTAssertEqual(AudiobookImportStaging.displayName(from: "Deep  Work__notes.pdf"), "Deep Work notes")
        XCTAssertEqual(AudiobookImportStaging.displayName(from: "state-of-the-art.txt"), "state-of-the-art")
        XCTAssertEqual(AudiobookImportStaging.displayName(from: "___"), "___")
    }

    func test_progressCaption_namesThePageInProgressNotThePagesDone() {
        XCTAssertEqual(ProcessingStatus.generating(page: 0, total: 7).caption, "Narrating page 1 of 7")
        XCTAssertEqual(ProcessingStatus.generating(page: 6, total: 7).caption, "Narrating page 7 of 7")
        XCTAssertEqual(ProcessingStatus.generating(page: 7, total: 7).caption, "Narrating page 7 of 7")
        XCTAssertEqual(ProcessingStatus.cleaning(page: 0, total: 0).caption, "Cleaning…")
    }
}
