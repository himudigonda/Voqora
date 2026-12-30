import AppKit
import Combine
import Foundation

final class BackendService: NSObject, @unchecked Sendable {
    enum LogExportError: LocalizedError {
        case noLogsAvailable
        case couldNotSave

        var errorDescription: String? {
            switch self {
            case .noLogsAvailable:
                "There are no Voqora logs available to export yet."
            case .couldNotSave:
                "Voqora could not save the debug logs to your Desktop."
            }
        }
    }

    private var process: Process?
    private var retiringProcess: Process?
    private var processPipe: Pipe?
    private var logFileHandle: FileHandle?
    private let stateQueue = DispatchQueue(label: "com.voqora.backend.state", qos: .userInitiated)

    private var _isLaunching = false
    private var nextLaunchAllowedAt = Date.distantPast
    private var _lastLaunchFailure: String?
    private var consecutiveLaunchFailures = 0
    private var processStartedAtUptime: TimeInterval?
    private let executableOverride: URL?
    private let applicationSupportOverride: URL?
    private let connection: BackendConnection
    private let warmSession: URLSession
    private let terminationGrace: TimeInterval
    nonisolated static let defaultTerminationGrace: TimeInterval = 5
    var isLaunching: Bool {
        stateQueue.sync { _isLaunching }
    }

    var lastLaunchFailure: String? {
        stateQueue.sync { _lastLaunchFailure }
    }

    func clearLaunchFailure() {
        stateQueue.sync {
            _lastLaunchFailure = nil
            consecutiveLaunchFailures = 0
        }
    }

    var hasOwnedProcess: Bool {
        stateQueue.sync { process != nil }
    }

    var ownedProcessUptime: TimeInterval? {
        stateQueue.sync {
            guard process != nil, let processStartedAtUptime else { return nil }
            return ProcessInfo.processInfo.systemUptime - processStartedAtUptime
        }
    }

    nonisolated static func launchBackoff(afterFailures failures: Int) -> TimeInterval {
        min(60, 2 * pow(2, Double(max(failures, 1) - 1)))
    }

    private func recordLaunchFailureLocked(_ message: String) {
        consecutiveLaunchFailures += 1
        nextLaunchAllowedAt = Date().addingTimeInterval(Self.launchBackoff(afterFailures: consecutiveLaunchFailures))
        _lastLaunchFailure = message
    }

    nonisolated static func rotateLog(at logURL: URL, fileManager: FileManager = .default) {
        let previous = logURL.deletingLastPathComponent().appendingPathComponent("backend.prev.log")
        if fileManager.fileExists(atPath: logURL.path) {
            try? fileManager.removeItem(at: previous)
            try? fileManager.moveItem(at: logURL, to: previous)
        }
        fileManager.createFile(atPath: logURL.path, contents: nil)
    }

    private var continuations: [Int: AsyncThrowingStream<Data, Error>.Continuation] = [:]

    enum StreamError: Error, Equatable {
        case requestEncodingFailed
        case rejectedResponse(statusCode: Int)
        case unexpectedResponse
        case emptyAudio
    }

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 10
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    init(
        executableOverride: URL? = nil,
        applicationSupportOverride: URL? = nil,
        connection: BackendConnection = .shared,
        warmSession: URLSession = .shared,
        terminationGrace: TimeInterval = BackendService.defaultTerminationGrace
    ) {
        self.executableOverride = executableOverride
        self.applicationSupportOverride = applicationSupportOverride
        self.connection = connection
        self.warmSession = warmSession
        self.terminationGrace = terminationGrace
        super.init()
    }

    func start() {
        var shouldStart = false
        stateQueue.sync {
            guard process == nil,
                  !_isLaunching,
                  Date() >= nextLaunchAllowedAt
            else { return }
            _isLaunching = true
            shouldStart = true
        }
        guard shouldStart else { return }

        let bundleID = Bundle.main.bundleIdentifier ?? "com.himudigonda.Voqora"
        let appSupport = applicationSupportOverride
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(bundleID)
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)

        let executableURL = executableOverride
            ?? appSupport.appendingPathComponent("VoqoraServer/VoqoraServer")

        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            stateQueue.sync {
                _isLaunching = false
                recordLaunchFailureLocked("The local speech engine is unavailable.")
            }
            VoqoraLog.error("BackendService", "Backend binary not ready yet", ["path": executableURL.path])
            return
        }

        let launchConfiguration: BackendConnection.LaunchConfiguration
        do {
            launchConfiguration = try connection.prepareForLaunch()
        } catch {
            stateQueue.sync {
                _isLaunching = false
                recordLaunchFailureLocked("The local speech engine could not secure its connection.")
            }
            VoqoraLog.error("BackendService", "Backend connection setup failed")
            return
        }

        let p = Process()
        p.executableURL = executableURL

        p.environment = Self.launchEnvironment(base: ProcessInfo.processInfo.environment, token: launchConfiguration.token)
        p.standardInput = FileHandle(fileDescriptor: launchConfiguration.listenerFD, closeOnDealloc: false)

        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe

        let logURL = appSupport.appendingPathComponent("backend.log")
        Self.rotateLog(at: logURL)

        let handle = try? FileHandle(forWritingTo: logURL)
        _ = try? handle?.seekToEnd()
        stateQueue.sync {
            self.logFileHandle = handle
        }

        var loggedWriteFailure = false
        pipe.fileHandleForReading.readabilityHandler = { [weak self] readHandle in
            let data = readHandle.availableData
            if data.isEmpty {
                readHandle.readabilityHandler = nil
                return
            }
            self?.stateQueue.async {
                if let lh = self?.logFileHandle {
                    do {
                        try lh.write(contentsOf: data)
                    } catch {
                        if !loggedWriteFailure {
                            loggedWriteFailure = true
                            VoqoraLog.error("BackendService", "backend.log write failed, further failures suppressed", ["failureCode": "backend_log_write_failed"])
                        }
                    }
                }
            }
            if let str = String(data: data, encoding: .utf8) {
                print("[BACKEND] \(str)", terminator: "")
            }
        }

        p.terminationHandler = { [weak self] terminated in
            guard let self else { return }
            stateQueue.sync {
                if self.process === terminated {
                    self.process = nil
                    self._isLaunching = false
                    self.processStartedAtUptime = nil
                    if terminated.terminationStatus != 0 {
                        self.recordLaunchFailureLocked("The local speech engine stopped unexpectedly.")
                    }
                    self.processPipe?.fileHandleForReading.readabilityHandler = nil
                    self.processPipe = nil
                    try? self.logFileHandle?.close()
                    self.logFileHandle = nil
                }
            }
            connection.invalidate(generation: launchConfiguration.generation)
            VoqoraLog.warn("BackendService", "Backend process exited", ["pid": "\(terminated.processIdentifier)", "exitStatus": "\(terminated.terminationStatus)"])
        }

        stateQueue.sync {
            self.process = p
            self.processPipe = pipe
        }

        let needsVerification = executableOverride == nil
        let launch = { [self] in
            launchVerifiedProcess(p, executableURL: executableURL, verify: needsVerification, generation: launchConfiguration.generation)
        }
        if needsVerification {
            DispatchQueue.global(qos: .userInitiated).async(execute: launch)
        } else {
            launch()
        }
    }

    private func launchVerifiedProcess(_ p: Process, executableURL: URL, verify: Bool, generation: UUID) {
        do {
            if verify {
                let started = Date()
                try LaunchManager.validateRuntimeForExecution(at: executableURL)
                let elapsedMs = Int(Date().timeIntervalSince(started) * 1000)
                VoqoraLog.info("BackendService", "Runtime integrity verified", ["verifyMs": "\(elapsedMs)"])
            }
            let stillWanted = try stateQueue.sync { () throws -> Bool in
                guard self.process === p else { return false }
                try p.run()
                return true
            }
            guard stillWanted else {
                VoqoraLog.info("BackendService", "Launch abandoned: stopped during verification")
                return
            }
            stateQueue.sync {
                if self.process === p {
                    self._isLaunching = false
                    self.processStartedAtUptime = ProcessInfo.processInfo.systemUptime
                }
            }
            VoqoraLog.info("BackendService", "Backend launched", ["pid": "\(p.processIdentifier)"])
        } catch {
            VoqoraLog.error("BackendService", "Backend launch failed", ["error": "\(error)"])
            connection.invalidate(generation: generation)
            stateQueue.sync {
                if self.process === p {
                    self.process = nil
                    self.processPipe?.fileHandleForReading.readabilityHandler = nil
                    self.processPipe = nil
                    try? self.logFileHandle?.close()
                    self.logFileHandle = nil
                    _isLaunching = false
                    recordLaunchFailureLocked("The local speech engine could not start.")
                }
            }
        }
    }

    func forceRestart() async {
        if let running = releaseProcess() {
            let grace = terminationGrace
            await Task.detached { Self.terminate(running, grace: grace) }.value
            stateQueue.sync {
                if retiringProcess === running {
                    retiringProcess = nil
                }
            }
        }
        start()
    }

    func stop() {
        let retiring = stateQueue.sync { retiringProcess }
        let running = releaseProcess()
        for process in [retiring, running].compactMap(\.self) {
            Self.terminate(process, grace: terminationGrace)
        }
        stateQueue.sync { retiringProcess = nil }
    }

    private func releaseProcess() -> Process? {
        let running: Process? = stateQueue.sync {
            processPipe?.fileHandleForReading.readabilityHandler = nil
            try? logFileHandle?.close()
            logFileHandle = nil
            let running = process?.isRunning == true ? process : nil
            process = nil
            processPipe = nil
            processStartedAtUptime = nil
            _isLaunching = false
            if let running {
                retiringProcess = running
            }
            return running
        }
        connection.invalidate()
        return running
    }

    private nonisolated static func terminate(_ running: Process, grace: TimeInterval) {
        guard running.isRunning else { return }
        running.terminate()
        let deadline = Date().addingTimeInterval(grace)
        while running.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard running.isRunning else { return }
        kill(running.processIdentifier, SIGKILL)
        running.waitUntilExit()
    }

    func exportLogs() throws -> [URL] {
        let fileManager = FileManager.default
        let bundleID = Bundle.main.bundleIdentifier ?? "com.himudigonda.Voqora"
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(bundleID)
        let desktop = fileManager.urls(for: .desktopDirectory, in: .userDomainMask)[0]

        let logsToExport = ["backend.log", "backend.prev.log", "frontend.log"]
        let timestamp = Int(Date().timeIntervalSince1970)

        var exportedURLs: [URL] = []
        do {
            for logName in logsToExport {
                let sourceURL = appSupport.appendingPathComponent(logName)
                guard fileManager.fileExists(atPath: sourceURL.path) else { continue }

                let destinationURL = uniqueLogExportURL(
                    named: "Voqora_\(logName)_\(timestamp)",
                    in: desktop,
                    fileManager: fileManager
                )
                try fileManager.copyItem(at: sourceURL, to: destinationURL)
                exportedURLs.append(destinationURL)
            }
        } catch {
            VoqoraLog.error("BackendService", "exportLogs failed", ["failureCode": "log_export_failed"])
            for url in exportedURLs {
                try? fileManager.removeItem(at: url)
            }
            throw LogExportError.couldNotSave
        }

        guard !exportedURLs.isEmpty else { throw LogExportError.noLogsAvailable }
        return exportedURLs
    }

    private func uniqueLogExportURL(named stem: String, in directory: URL, fileManager: FileManager) -> URL {
        var suffix = 1
        var url = directory.appendingPathComponent("\(stem).txt")
        while fileManager.fileExists(atPath: url.path) {
            suffix += 1
            url = directory.appendingPathComponent("\(stem)_\(suffix).txt")
        }
        return url
    }

    struct HealthStatus {
        let isOnline: Bool
        let loadedEngines: Set<String>

        static let offline = HealthStatus(isOnline: false, loadedEngines: [])
    }

    func checkHealth() async -> HealthStatus {
        guard let request = try? connection.request(path: "health", timeout: 1) else {
            return .offline
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                return .offline
            }
            stateQueue.sync { _isLaunching = false }
            return HealthStatus(isOnline: true, loadedEngines: Self.loadedEngines(in: data))
        } catch {
            return .offline
        }
    }

    static func loadedEngines(in health: Data) -> Set<String> {
        let body = (try? JSONSerialization.jsonObject(with: health)) as? [String: Any]
        return Set(body?["loaded_engines"] as? [String] ?? [])
    }

    static func launchEnvironment(base: [String: String], token: String) -> [String: String] {
        base.merging([
            "PYTHONUNBUFFERED": "1",
            "VOQORA_IPC_TOKEN": token,
            "VOQORA_IPC_LISTENER_FD": "0",
            // macOS malloc otherwise keeps an unloaded speech model's memory for good.
            "MallocLargeCache": "0",
        ]) { _, ours in ours }
    }

    func prewarm(voice: String, speed: Double, text: String? = nil, delivery: SpeechDelivery? = nil) async {
        guard var request = try? connection.request(path: "prewarm", method: "POST", timeout: 2) else {
            return
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: Self.prewarmPayload(voice: voice, speed: speed, text: text, delivery: delivery))
        _ = try? await warmSession.data(for: request)
    }

    func streamAudio(
        text: String,
        voice: String,
        speed: Double,
        volume: Double,
        pauseScale: Double = PauseScale.standard,
        bookID: String? = nil,
        delivery: SpeechDelivery? = nil
    ) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            guard var request = try? self.connection.request(
                path: "speak", method: "POST", timeout: 120
            ) else {
                continuation.finish(throwing: StreamError.requestEncodingFailed)
                return
            }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")

            let payload = Self.speakPayload(
                text: text,
                voice: voice,
                speed: speed,
                volume: volume,
                pauseScale: pauseScale,
                bookID: bookID,
                delivery: delivery
            )

            do {
                request.httpBody = try JSONSerialization.data(withJSONObject: payload)
                let task = session.dataTask(with: request)
                let id = task.taskIdentifier

                stateQueue.sync {
                    continuations[id] = continuation
                }

                task.resume()

                continuation.onTermination = { @Sendable _ in
                    task.cancel()
                    self.stateQueue.async {
                        self.continuations.removeValue(forKey: id)
                    }
                }
            } catch {
                VoqoraLog.error("BackendService", "streamAudio request encoding failed", ["failureCode": "stream_request_encoding_failed"])
                continuation.finish(throwing: StreamError.requestEncodingFailed)
            }
        }
    }

    static func prewarmPayload(voice: String, speed: Double, text: String?, delivery: SpeechDelivery?) -> [String: Any] {
        var payload: [String: Any] = ["voice": voice, "speed": speed]
        payload["text"] = text
        if SpeechEngineID.isMingVoice(voice), let delivery, !delivery.isEmpty {
            payload["delivery"] = delivery.payload
        }
        return payload
    }

    static func speakPayload(
        text: String,
        voice: String,
        speed: Double,
        volume: Double,
        pauseScale: Double = PauseScale.standard,
        bookID: String? = nil,
        delivery: SpeechDelivery? = nil
    ) -> [String: Any] {
        var payload: [String: Any] = [
            "text": text,
            "voice": voice,
            "speed": speed,
            "volume": volume,
            "pause_scale": PauseScale.clamped(pauseScale),
        ]
        if let scopedBookID = scopedBookID(bookID) {
            payload["book_id"] = scopedBookID
        }
        if SpeechEngineID.isMingVoice(voice), let delivery, !delivery.isEmpty {
            payload["delivery"] = delivery.payload
        }
        return payload
    }

    static func scopedBookID(_ bookID: String?) -> String? {
        bookID.flatMap { PronunciationRules.isHexID($0) ? $0 : nil }
    }

    static func isExpectedAudioResponse(_ response: URLResponse?) -> Bool {
        guard let http = response as? HTTPURLResponse,
              (200 ..< 300).contains(http.statusCode),
              let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased()
        else {
            return false
        }
        return contentType.hasPrefix("audio/wav")
    }
}

extension BackendService: URLSessionDataDelegate {
    func urlSession(
        _: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard Self.isExpectedAudioResponse(response) else {
            let statusCode = (response as? HTTPURLResponse)?.statusCode
            stateQueue.async {
                self.continuations[dataTask.taskIdentifier]?.finish(
                    throwing: statusCode.map(StreamError.rejectedResponse) ?? .unexpectedResponse
                )
                self.continuations.removeValue(forKey: dataTask.taskIdentifier)
            }
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let id = dataTask.taskIdentifier
        stateQueue.async {
            self.continuations[id]?.yield(data)
        }
    }

    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let id = task.taskIdentifier
        stateQueue.sync {
            if let error {
                continuations[id]?.finish(throwing: error)
            } else {
                continuations[id]?.finish()
            }
            continuations.removeValue(forKey: id)
        }
    }
}
