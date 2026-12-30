import AppKit
import Foundation

final class AudiobookService: NSObject, @unchecked Sendable {
    private let connection: BackendConnection
    private let session: URLSession
    private let eventSession: URLSession

    init(
        connection: BackendConnection = .shared,
        session: URLSession = .shared,
        eventSession: URLSession = EventStreamSession.shared
    ) {
        self.connection = connection
        self.session = session
        self.eventSession = eventSession
        super.init()
    }

    static func mimeType(forFileExtension fileExtension: String) -> String {
        switch fileExtension.lowercased() {
        case "pdf": "application/pdf"
        case "epub": "application/epub+zip"
        case "html", "htm": "text/html; charset=utf-8"
        case "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        case "txt", "md": "text/plain; charset=utf-8"
        default: "application/octet-stream"
        }
    }

    private var cacheDir: URL {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.himudigonda.Voqora"
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(bundleID)
            .appendingPathComponent("audiobook_cache")
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        return appSupport
    }

    func list() async throws -> [Audiobook] {
        let req = try connection.request(path: "audiobook", timeout: 10)
        let (data, _) = try await session.data(for: req)
        guard let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return try JSONDecoder().decode([Audiobook].self, from: data)
        }
        let decoder = JSONDecoder()
        return items.compactMap { dict in
            guard let itemData = try? JSONSerialization.data(withJSONObject: dict) else { return nil }
            if let book = try? decoder.decode(Audiobook.self, from: itemData) {
                return book
            }
            if let id = dict["book_id"] as? String {
                VoqoraLog.warn("AudiobookService", "Skipping corrupt library entry", ["bookID": id])
            }
            return nil
        }
    }

    func get(_ id: String) async throws -> Audiobook {
        let req = try connection.request(path: "audiobook/\(id)", timeout: 10)
        let (data, _) = try await session.data(for: req)
        return try JSONDecoder().decode(Audiobook.self, from: data)
    }

    func delete(_ id: String) async throws {
        let req = try connection.request(path: "audiobook/\(id)", method: "DELETE", timeout: 10)
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse,
              (200 ..< 300).contains(http.statusCode) || http.statusCode == 404
        else {
            let detail = (try? JSONDecoder().decode([String: String].self, from: data))?["detail"] ?? "Could not delete audiobook."
            throw AudiobookServiceError.uploadFailed(detail)
        }
        let cached = cacheDir.appendingPathComponent("\(id).wav")
        try? FileManager.default.removeItem(at: cached)
    }

    func deleteAll() async throws {
        let request = try connection.request(path: "audiobook", method: "DELETE", timeout: 30)
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
            throw AudiobookServiceError.libraryDeletionFailed
        }
        try? FileManager.default.removeItem(at: cacheDir)
    }

    func cancel(_ id: String) async throws {
        let req = try connection.request(path: "audiobook/\(id)/cancel", method: "POST")
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
            let detail = (try? JSONDecoder().decode([String: String].self, from: data))?["detail"] ?? "Could not stop processing."
            throw AudiobookServiceError.uploadFailed(detail)
        }
    }

    func transcript(for id: String, includingWords: Bool = false) async throws -> Transcript {
        if includingWords, let timed = try? await fetchTranscript(id, query: [URLQueryItem(name: "words", value: "true")]) {
            return timed
        }
        return try await fetchTranscript(id, query: [])
    }

    private func fetchTranscript(_ id: String, query: [URLQueryItem]) async throws -> Transcript {
        let req = try request(path: "audiobook/\(id)/transcript", query: query, timeout: 30)
        let (data, response) = try await session.data(for: req)
        try AudiobookAPIFailure.check(response, body: data)
        return try await Task.detached(priority: .userInitiated) {
            try JSONDecoder().decode(Transcript.self, from: data)
        }.value
    }

    func chapters(for id: String) async throws -> AudiobookChapterList {
        let req = try connection.request(path: "audiobook/\(id)/chapters", timeout: 15)
        let (data, response) = try await session.data(for: req)
        try AudiobookAPIFailure.check(response, body: data)
        return try JSONDecoder().decode(AudiobookChapterList.self, from: data)
    }

    func importWebPage(
        _ url: URL,
        voice: String?,
        speed: Double?,
        engine: String?,
        pauseScale: Double? = nil,
        delivery: SpeechDelivery? = nil,
        cleanup: LLMCredential? = nil
    ) async throws -> AudiobookEstimateResponse {
        var req = try connection.request(path: "audiobook/url", method: "POST", timeout: Self.webPageTimeout)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(
            WebPageImportBody(
                url: url,
                voice: voice,
                speed: speed,
                engine: SpeechEngineID.resolvedEngine(voice: voice, requested: engine),
                pauseScale: pauseScale,
                delivery: delivery,
                cleanup: cleanup
            )
        )
        let (data, response) = try await session.data(for: req)
        try AudiobookAPIFailure.check(response, body: data)
        return try JSONDecoder().decode(AudiobookEstimateResponse.self, from: data)
    }

    func exportSubtitles(_ id: String, as format: AudiobookSubtitleFormat, to destination: URL) async throws {
        let req = try connection.request(path: "audiobook/\(id)/export/\(format.rawValue)", timeout: 60)
        try await BackendFileDownload.save(req, using: session, to: destination)
    }

    func exportMP3(
        _ id: String,
        bitrateKbps: Int,
        to destination: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let req = try request(
            path: "audiobook/\(id)/export/mp3",
            query: [URLQueryItem(name: "bitrate", value: String(bitrateKbps))],
            timeout: Self.mp3ExportTimeout
        )
        try await BackendFileDownload.save(req, using: session, to: destination, progress: progress)
    }

    nonisolated static let webPageTimeout: TimeInterval = 90
    nonisolated static let mp3ExportTimeout: TimeInterval = 1800

    private func request(path: String, query: [URLQueryItem], timeout: TimeInterval) throws -> URLRequest {
        var req = try connection.request(path: path, timeout: timeout)
        guard !query.isEmpty, let url = req.url,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return req }
        components.queryItems = query
        req.url = components.url ?? url
        return req
    }

    func coverImageData(for id: String) async -> Data? {
        guard let request = try? connection.request(path: "audiobook/\(id)/cover", timeout: 10),
              let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200 ..< 300).contains(http.statusCode),
              !data.isEmpty
        else { return nil }
        return data
    }

    nonisolated struct Transcript: Codable, Sendable {
        let bookID: String
        let sections: [AudiobookSection]
        let pageToTime: [String: Double]
        let totalAudioSeconds: Double
        let pages: [String: String]
        let pageStatus: [String: String]?
        let lines: [String: [TranscriptDocument.TimedLine]]?

        enum CodingKeys: String, CodingKey {
            case bookID = "book_id"
            case sections
            case pageToTime = "page_to_time"
            case totalAudioSeconds = "total_audio_seconds"
            case pages
            case pageStatus = "page_status"
            case lines
        }
    }

    func upload(
        document: URL,
        voice: String?,
        speed: Double?,
        engine: String?,
        pauseScale: Double? = nil,
        delivery: SpeechDelivery? = nil,
        title: String? = nil,
        cleanup: LLMCredential? = nil
    ) async throws -> AudiobookEstimateResponse {
        var req = try connection.request(path: "audiobook", method: "POST", timeout: 60)

        let boundary = "Boundary-\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var fields: [(String, String)] = []
        if let voice {
            fields.append(("voice", voice))
        }
        if let speed {
            fields.append(("speed", String(speed)))
        }
        if let engine = SpeechEngineID.resolvedEngine(voice: voice, requested: engine) {
            fields.append(("engine", engine))
        }
        if let pauseScale {
            fields.append(("pause_scale", String(PauseScale.clamped(pauseScale))))
        }
        if let deliveryJSON = SpeechDelivery.deliverable(delivery, forVoice: voice)?.formValue {
            fields.append(("delivery", deliveryJSON))
        }
        if let title {
            fields.append(("title", title))
        }
        if let cleanup {
            fields.append(("llm_provider", cleanup.provider.rawValue))
            fields.append(("llm_model", cleanup.resolvedModel))
            if cleanup.provider.acceptsServerURL, !cleanup.serverURL.isEmpty {
                fields.append(("llm_base_url", cleanup.serverURL))
            }
        }
        let bodyURL = try Self.makeMultipartUploadBody(document: document, boundary: boundary, fields: fields)
        defer { try? FileManager.default.removeItem(at: bodyURL) }

        let (data, response) = try await session.upload(for: req, fromFile: bodyURL)
        guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
            let detail = (try? JSONDecoder().decode([String: String].self, from: data))?["detail"] ?? "Upload failed"
            throw AudiobookServiceError.uploadFailed(detail)
        }
        return try JSONDecoder().decode(AudiobookEstimateResponse.self, from: data)
    }

    private static func makeMultipartUploadBody(
        document: URL,
        boundary: String,
        fields: [(String, String)]
    ) throws -> URL {
        let maximumBytes = 100 * 1024 * 1024
        let documentSize = try document.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard documentSize > 0, documentSize <= maximumBytes else {
            throw AudiobookServiceError.uploadFailed("Choose a document up to 100 MiB.")
        }

        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("Voqora-upload-\(UUID().uuidString).multipart")
        FileManager.default.createFile(atPath: temporary.path, contents: nil)
        let output = try FileHandle(forWritingTo: temporary)
        defer { try? output.close() }

        func write(_ string: String) throws {
            try output.write(contentsOf: Data(string.utf8))
        }
        func appendField(_ name: String, _ value: String) throws {
            try write("--\(boundary)\r\n")
            try write("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            try write(value)
            try write("\r\n")
        }

        do {
            for (name, value) in fields {
                try appendField(name, value)
            }

            let filename = document.lastPathComponent
                .replacingOccurrences(of: "\r", with: "")
                .replacingOccurrences(of: "\n", with: "")
                .replacingOccurrences(of: "\"", with: "'")
            try write("--\(boundary)\r\n")
            try write("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n")
            try write("Content-Type: \(mimeType(forFileExtension: document.pathExtension))\r\n\r\n")

            let input = try FileHandle(forReadingFrom: document)
            defer { try? input.close() }
            var copied = 0
            while let chunk = try input.read(upToCount: 1_048_576), !chunk.isEmpty {
                copied += chunk.count
                guard copied <= maximumBytes else {
                    throw AudiobookServiceError.uploadFailed("Choose a document up to 100 MiB.")
                }
                try output.write(contentsOf: chunk)
            }
            guard copied > 0 else {
                throw AudiobookServiceError.uploadFailed("The selected document is empty.")
            }
            try write("\r\n--\(boundary)--\r\n")
            try output.synchronize()
            return temporary
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    func retry(_ id: String, cleanup: LLMCredential?, finishWithoutCleanup: Bool = false) async throws -> Int {
        var req = try connection.request(path: "audiobook/\(id)/retry", method: "POST")
        if finishWithoutCleanup {
            req.setValue("false", forHTTPHeaderField: "X-Voqora-LLM-Cleanup")
        } else {
            cleanup?.apply(to: &req)
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
            let detail = (try? JSONDecoder().decode([String: String].self, from: data))?["detail"] ?? "Retry failed"
            throw AudiobookServiceError.uploadFailed(detail)
        }
        try? FileManager.default.removeItem(at: cacheDir.appendingPathComponent("\(id).wav"))
        let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        return (obj["retried_pages"] as? Int) ?? 0
    }

    func resolveCostApproval(
        _ id: String,
        approve: Bool,
        newCapUSD: Double? = nil,
        cleanup: LLMCredential? = nil
    ) async throws {
        var request = try connection.request(path: "audiobook/\(id)/cost-approval", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        cleanup?.apply(to: &request)
        var payload: [String: Any] = ["approve": approve]
        if let newCapUSD {
            payload["new_cap_usd"] = newCapUSD
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
            let detail = (try? JSONDecoder().decode([String: String].self, from: data))?["detail"] ?? "Could not apply the cost choice."
            throw AudiobookServiceError.uploadFailed(detail)
        }
    }

    func start(_ id: String, cleanup: LLMCredential?) async throws {
        var req = try connection.request(path: "audiobook/\(id)/start", method: "POST")
        if let cleanup {
            req.setValue("true", forHTTPHeaderField: "X-Voqora-LLM-Cleanup")
            cleanup.apply(to: &req)
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
            let detail = (try? JSONDecoder().decode([String: String].self, from: data))?["detail"] ?? "Failed to start processing"
            throw AudiobookServiceError.uploadFailed(detail)
        }
    }

    static let stalledReconnectThreshold = 3

    nonisolated static func endsEventStream(_ event: [String: Any]) -> Bool {
        switch event["type"] as? String {
        case "done", "failed", "cancelled":
            true
        case "snapshot":
            ["done", "failed", "cancelled", "ready"].contains(event["status"] as? String ?? "")
        default:
            false
        }
    }

    func subscribe(to id: String) -> AsyncStream<[String: Any]> {
        AsyncStream { continuation in
            let task = Task {
                var attempt = 0
                var consecutiveFailures = 0
                while !Task.isCancelled {
                    guard var req = try? self.connection.request(
                        path: "audiobook/\(id)/events", timeout: 0
                    ) else {
                        attempt = min(attempt + 1, 4)
                        try? await Task.sleep(nanoseconds: UInt64(pow(2.0, Double(attempt - 1)) * 1_000_000_000))
                        continue
                    }
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    var sawTerminal = false
                    var bookGone = false
                    do {
                        let (bytes, response) = try await self.eventSession.bytes(for: req)
                        if let http = response as? HTTPURLResponse,
                           http.statusCode == 404 || http.statusCode == 410
                        {
                            bookGone = true
                        } else {
                            for try await line in bytes.lines {
                                if Task.isCancelled {
                                    break
                                }
                                guard line.hasPrefix("data: ") else { continue }
                                let json = String(line.dropFirst(6))
                                guard let data = json.data(using: .utf8),
                                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                                else { continue }
                                consecutiveFailures = 0
                                attempt = 0
                                continuation.yield(obj)
                                if Self.endsEventStream(obj) {
                                    sawTerminal = true
                                    break
                                }
                            }
                        }
                    } catch {
                        VoqoraLog.warn("AudiobookService", "SSE connection dropped", ["bookID": id, "failureCode": "event_stream_disconnected", "attempt": "\(attempt)"])
                        consecutiveFailures += 1
                        if consecutiveFailures == Self.stalledReconnectThreshold {
                            continuation.yield(["type": "stalled", "attempt": consecutiveFailures])
                        }
                    }
                    if sawTerminal || bookGone || Task.isCancelled {
                        break
                    }
                    attempt = min(attempt + 1, 4)
                    let delay = UInt64(pow(2.0, Double(attempt - 1)) * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: delay)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func ensureLocalAudio(for id: String) async throws -> URL {
        let local = cacheDir.appendingPathComponent("\(id).wav")
        if FileManager.default.fileExists(atPath: local.path),
           Self.isValidWAVHeader(at: local)
        {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: local.path)
            return local
        }
        try? FileManager.default.removeItem(at: local)

        let request = try connection.request(path: "audiobook/\(id)/audio", timeout: 60)
        let (downloadedURL, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: downloadedURL) }

        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw AudiobookServiceError.audioNotReady
        }
        if let ct = http.value(forHTTPHeaderField: "Content-Type"),
           !ct.lowercased().contains("audio"), !ct.lowercased().contains("wav")
        {
            throw AudiobookServiceError.audioNotReady
        }
        if let lenStr = http.value(forHTTPHeaderField: "Content-Length"),
           let expected = Int(lenStr)
        {
            let actual = (try? FileManager.default.attributesOfItem(atPath: downloadedURL.path)[.size] as? Int) ?? 0
            if abs(actual - expected) > 64 {
                throw AudiobookServiceError.audioNotReady
            }
        }
        guard Self.isValidWAVHeader(at: downloadedURL) else {
            throw AudiobookServiceError.audioNotReady
        }
        try FileManager.default.moveItem(at: downloadedURL, to: local)
        Self.pruneCache(in: cacheDir, keeping: Self.cachedBookLimit)
        return local
    }

    static let cachedBookLimit = 2

    static func pruneCache(in directory: URL, keeping limit: Int) {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys
        ) else { return }
        let wavs = files.filter { $0.pathExtension == "wav" }.sorted { lhs, rhs in
            let l = (try? lhs.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            let r = (try? rhs.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            return l > r
        }
        for stale in wavs.dropFirst(limit) {
            try? FileManager.default.removeItem(at: stale)
        }
    }

    private static func isValidWAVHeader(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 12), header.count >= 12 else { return false }
        let riff = header.subdata(in: 0 ..< 4)
        let wave = header.subdata(in: 8 ..< 12)
        return riff == "RIFF".data(using: .ascii) && wave == "WAVE".data(using: .ascii)
    }

    func verifyProvider(_ credential: LLMCredential) async -> LLMVerification {
        let unreachable = LLMVerification(verified: false, models: [], error: "Voqora's engine isn't running. Try again in a moment.")
        guard var req = try? connection.request(path: "llm/verify", method: "POST", timeout: 30) else {
            return unreachable
        }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "provider": credential.provider.rawValue,
            "api_key": credential.apiKey,
            "model": credential.model,
            "base_url": credential.serverURL,
        ])
        guard let (data, response) = try? await session.data(for: req) else { return unreachable }
        return Self.decodeVerification(data: data, statusCode: (response as? HTTPURLResponse)?.statusCode) ?? unreachable
    }

    nonisolated static func decodeVerification(data: Data, statusCode: Int?) -> LLMVerification? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let statusCode, !(200 ..< 300).contains(statusCode), let detail = obj["detail"] as? String {
            return LLMVerification(verified: false, models: [], error: detail)
        }
        return LLMVerification(
            verified: (obj["verified"] as? Bool) ?? false,
            models: (obj["models"] as? [String]) ?? [],
            error: obj["error"] as? String
        )
    }
}

enum AudiobookServiceError: LocalizedError {
    case uploadFailed(String)
    case audioNotReady
    case decodeFailed
    case libraryDeletionFailed

    var errorDescription: String? {
        switch self {
        case let .uploadFailed(msg): msg
        case .audioNotReady: "Audio is not ready yet."
        case .decodeFailed: "Could not decode response."
        case .libraryDeletionFailed: "Voqora could not delete the local audiobook library."
        }
    }
}
