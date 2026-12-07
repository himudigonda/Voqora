import Combine
import Foundation

nonisolated struct PodcastDraft: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var script: PodcastScript
    var updatedAt: Date
    var basedOnBookID: String?

    init(id: UUID = UUID(), script: PodcastScript, updatedAt: Date = Date(), basedOnBookID: String? = nil) {
        self.id = id
        self.script = script
        self.updatedAt = updatedAt
        self.basedOnBookID = basedOnBookID
    }

    enum CodingKeys: String, CodingKey {
        case id, script
        case updatedAt = "updated_at"
        case basedOnBookID = "based_on_book_id"
    }
}

final nonisolated class DraftFileWriter: @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()
    private var committedRevision = 0

    init(url: URL) {
        self.url = url
    }

    func write(_ data: Data, revision: Int) throws {
        lock.lock()
        defer { lock.unlock() }
        guard revision > committedRevision else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        committedRevision = revision
    }

    func erase(upToRevision revision: Int) throws {
        lock.lock()
        defer { lock.unlock() }
        committedRevision = max(committedRevision, revision)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }
}

final class StudioDraftStore: ObservableObject {
    nonisolated static let writeDelayNanoseconds: UInt64 = 600_000_000
    private static let schemaVersion = 1

    @Published private(set) var drafts: [PodcastDraft] = []
    @Published private(set) var persistenceError: String?
    @Published private(set) var persistedRevision = 0
    private(set) var revision = 0

    private let storageURL: URL
    private let writeDelay: UInt64
    private let fileWriter: DraftFileWriter
    private var pendingWrite: Task<Void, Never>?

    private struct StoredFile: Encodable {
        let version: Int
        let drafts: [PodcastDraft]
    }

    private struct LoadedFile: Decodable {
        let drafts: [LossyDraft]
    }

    private struct LossyDraft: Decodable {
        let draft: PodcastDraft?

        init(from decoder: Decoder) throws {
            draft = try? PodcastDraft(from: decoder)
        }
    }

    private static func defaultStorageURL() -> URL {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.himudigonda.Voqora"
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(bundleID)
            .appendingPathComponent("studio-drafts.json")
    }

    init(storageURL: URL? = nil, writeDelayNanoseconds: UInt64? = nil) {
        self.storageURL = storageURL ?? Self.defaultStorageURL()
        fileWriter = DraftFileWriter(url: self.storageURL)
        writeDelay = writeDelayNanoseconds ?? Self.writeDelayNanoseconds
        load()
    }

    func draft(withID id: UUID) -> PodcastDraft? {
        drafts.first { $0.id == id }
    }

    func save(_ draft: PodcastDraft) {
        merge(draft)
        persistInBackground()
    }

    func autosave(_ draft: PodcastDraft) {
        merge(draft)
        pendingWrite?.cancel()
        let delay = writeDelay
        pendingWrite = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            self?.persistInBackground()
        }
    }

    func flush() {
        cancelPendingWrite()
        guard revision > persistedRevision else { return }
        settle(Result { try fileWriter.write(encode(), revision: revision) }, revision: revision)
    }

    func delete(_ id: UUID) {
        drafts.removeAll { $0.id == id }
        revision += 1
        persistInBackground()
    }

    func eraseAll() throws {
        cancelPendingWrite()
        drafts = []
        persistenceError = nil
        revision += 1
        try fileWriter.erase(upToRevision: revision)
        persistedRevision = revision
    }

    func retryPersistence() {
        persistInBackground()
    }

    private func merge(_ draft: PodcastDraft) {
        var updated = drafts.filter { $0.id != draft.id }
        updated.insert(draft, at: 0)
        updated.sort { $0.updatedAt > $1.updatedAt }
        drafts = updated
        revision += 1
    }

    private func cancelPendingWrite() {
        pendingWrite?.cancel()
        pendingWrite = nil
    }

    private func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(StoredFile(version: Self.schemaVersion, drafts: drafts))
    }

    private func persistInBackground() {
        cancelPendingWrite()
        let target = revision
        let writer = fileWriter
        let snapshot: Data
        do {
            snapshot = try encode()
        } catch {
            settle(.failure(error), revision: target)
            return
        }
        Task { [weak self] in
            let outcome = await Task.detached(priority: .utility) {
                Result { try writer.write(snapshot, revision: target) }
            }.value
            self?.settle(outcome, revision: target)
        }
    }

    private func settle(_ outcome: Result<Void, Error>, revision written: Int) {
        if case .failure = outcome {
            guard written == revision else { return }
            VoqoraLog.warn("StudioDraftStore", "Draft save failed", ["failureCode": "studio_draft_save_failed"])
            persistenceError = "Voqora couldn't save your scripts. Your changes stay open until you quit."
            return
        }
        persistedRevision = max(persistedRevision, written)
        if written == revision {
            persistenceError = nil
        }
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        do {
            let data = try Data(contentsOf: storageURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let file = try decoder.decode(LoadedFile.self, from: data)
            drafts = file.drafts.compactMap(\.draft).sorted { $0.updatedAt > $1.updatedAt }
        } catch {
            VoqoraLog.warn("StudioDraftStore", "Draft file unreadable", ["failureCode": "studio_draft_load_failed"])
            let backup = storageURL.deletingPathExtension()
                .appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: storageURL, to: backup)
            persistenceError = "Voqora couldn't read your saved scripts. It kept a copy of the file and started fresh."
        }
    }
}
