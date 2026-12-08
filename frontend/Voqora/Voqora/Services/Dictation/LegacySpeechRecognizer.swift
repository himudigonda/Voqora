import AVFoundation
import Foundation
import Speech

nonisolated struct LegacyTranscriptSegmenter: Equatable, Sendable {
    private(set) var current = ""
    private var committedInTask = ""
    private var lastCommitted = ""

    mutating func ingest(_ partial: String) -> [SpeechRecognitionEvent] {
        let next = partial.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !next.isEmpty else { return [] }
        var events: [SpeechRecognitionEvent] = []
        if Self.isRestart(previous: current, next: next) {
            let fresh = committable(current)
            if !fresh.isEmpty {
                events.append(.finalized(fresh))
                committedInTask += " " + fresh
                lastCommitted = current
            }
        }
        current = next
        events.append(.volatile(next))
        return events
    }

    mutating func finalize(_ text: String) -> [SpeechRecognitionEvent] {
        let full = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let last = uncommitted(full)
        let isSeparateUtterance = !last.isEmpty
            && Self.isRestart(previous: current, next: last)
            && !Self.isSameUtterance(current, last)
        var events: [SpeechRecognitionEvent] = []
        let fresh = committable(current)
        if !fresh.isEmpty, full.isEmpty || isSeparateUtterance {
            events.append(.finalized(fresh))
        }
        if !last.isEmpty || !full.isEmpty {
            events.append(.finalized(last))
        }
        reset()
        return events
    }

    mutating func flush() -> [SpeechRecognitionEvent] {
        let fresh = committable(current)
        let events: [SpeechRecognitionEvent] = fresh.isEmpty ? [] : [.finalized(fresh)]
        reset()
        return events
    }

    private mutating func reset() {
        current = ""
        committedInTask = ""
        lastCommitted = ""
    }

    private func committable(_ text: String) -> String {
        let revised = Self.normalized(text)
        guard !revised.isEmpty else { return "" }
        if Self.normalized(lastCommitted).hasPrefix(revised) {
            return ""
        }
        return Self.removing(prefix: lastCommitted, from: text)
    }

    private func uncommitted(_ text: String) -> String {
        Self.removing(prefix: committedInTask, from: text)
    }

    private static func removing(prefix: String, from text: String) -> String {
        let covered = normalized(prefix)
        guard !covered.isEmpty else { return text }
        var matched = 0
        var index = text.startIndex
        while index < text.endIndex, matched < covered.count {
            if text[index].isLetter || text[index].isNumber {
                matched += 1
            }
            index = text.index(after: index)
        }
        guard matched == covered.count, normalized(String(text[..<index])) == covered else { return text }
        while index < text.endIndex, !(text[index].isLetter || text[index].isNumber) {
            index = text.index(after: index)
        }
        return String(text[index...])
    }

    private static func isSameUtterance(_ lhs: String, _ rhs: String) -> Bool {
        let left = normalized(lhs)
        let right = normalized(rhs)
        guard !left.isEmpty, !right.isEmpty else { return false }
        return left.hasPrefix(right) || right.hasPrefix(left)
    }

    static let restartSimilarityThreshold = 0.4
    static let similarityPrefixLimit = 24

    static func isRestart(previous: String, next: String) -> Bool {
        let old = normalized(previous)
        let new = normalized(next)
        guard !old.isEmpty, !new.isEmpty, !new.hasPrefix(old) else { return false }
        let length = min(old.count, new.count, similarityPrefixLimit)
        let distance = levenshtein(Array(old.prefix(length)), Array(new.prefix(length)))
        if 1 - Double(distance) / Double(length) < restartSimilarityThreshold {
            return true
        }
        if old.count >= 6, new.count * 2 <= old.count {
            return true
        }
        let oldWords = words(previous).count
        return oldWords >= 4 && words(next).count * 2 <= oldWords
    }

    static func normalized(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    static func words(_ text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }
            .map(String.init)
    }

    static func levenshtein(_ lhs: [Character], _ rhs: [Character]) -> Int {
        guard !lhs.isEmpty else { return rhs.count }
        guard !rhs.isEmpty else { return lhs.count }
        var previous = Array(0 ... rhs.count)
        for (row, left) in lhs.enumerated() {
            var current = [row + 1]
            for (column, right) in rhs.enumerated() {
                current.append(min(previous[column + 1] + 1, current[column] + 1, previous[column] + (left == right ? 0 : 1)))
            }
            previous = current
        }
        return previous[rhs.count]
    }
}

nonisolated protocol RecognitionAudioTarget: AnyObject {
    func append(_ buffer: AVAudioPCMBuffer)
    func endAudio()
}

final nonisolated class SpeechRequestTarget: RecognitionAudioTarget, @unchecked Sendable {
    let request: SFSpeechAudioBufferRecognitionRequest

    init(_ request: SFSpeechAudioBufferRecognitionRequest) {
        self.request = request
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        request.append(buffer)
    }

    func endAudio() {
        request.endAudio()
    }
}

final nonisolated class RecognitionRequestSlot: @unchecked Sendable {
    static let pendingLimitSeconds: Double = 30

    private let lock = NSLock()
    private var target: (any RecognitionAudioTarget)?
    private var token: Int?
    private var isDetached = false
    private var pending: [AVAudioPCMBuffer] = []
    private var pendingSeconds: Double = 0
    private var reportedCap = false

    var hasPending: Bool {
        lock.withLock { !pending.isEmpty }
    }

    var pendingDuration: Double {
        lock.withLock { pendingSeconds }
    }

    @discardableResult
    func replace(with next: (any RecognitionAudioTarget)?, token nextToken: Int? = nil) -> (any RecognitionAudioTarget)? {
        lock.withLock {
            let previous = target
            target = next
            token = next == nil ? nil : nextToken
            var replayed = 0
            if let next {
                pending.forEach { next.append($0) }
                replayed = pending.count
            }
            let seconds = pendingSeconds
            clearPending()
            isDetached = false
            if replayed > 0 {
                DictationTrace.event("legacy.replay", ["buffers": "\(replayed)", "seconds": String(format: "%.2f", seconds)])
            }
            return previous
        }
    }

    @discardableResult
    func detach(_ expected: Int) -> Bool {
        lock.withLock {
            guard token == expected, !isDetached else { return false }
            markDetached()
            return true
        }
    }

    func detachCurrent() -> (target: any RecognitionAudioTarget, token: Int)? {
        lock.withLock {
            guard !isDetached, let target, let token else { return nil }
            markDetached()
            return (target, token)
        }
    }

    func closeInput() -> (any RecognitionAudioTarget)? {
        lock.withLock {
            guard !isDetached else { return nil }
            let previous = target
            target = nil
            token = nil
            return previous
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            if isDetached {
                enqueue(buffer)
            } else {
                target?.append(buffer)
            }
        }
    }

    private func markDetached() {
        target = nil
        isDetached = true
        DictationTrace.event("legacy.detach", ["token": "\(token ?? -1)"])
    }

    private func clearPending() {
        pending = []
        pendingSeconds = 0
        reportedCap = false
    }

    private func enqueue(_ buffer: AVAudioPCMBuffer) {
        let seconds = Double(buffer.frameLength) / max(buffer.format.sampleRate, 1)
        pending.append(buffer)
        pendingSeconds += seconds
        var dropped = 0
        while pendingSeconds > Self.pendingLimitSeconds, pending.count > 1 {
            let oldest = pending.removeFirst()
            pendingSeconds -= Double(oldest.frameLength) / max(oldest.format.sampleRate, 1)
            dropped += 1
        }
        if dropped > 0, !reportedCap {
            reportedCap = true
            DictationTrace.event("legacy.pending_cap", ["limitSeconds": "\(Self.pendingLimitSeconds)", "dropped": "\(dropped)"])
        }
    }
}

nonisolated struct LegacyRestartBackoff {
    static let immediateRetries = 3
    static let failureLimit = 10
    static let healthyRun: TimeInterval = 10
    static let baseDelay: TimeInterval = 0.5
    static let maxDelay: TimeInterval = 8

    private var failures = 0
    private var lastRestart: TimeInterval?

    mutating func noteProgress() {
        failures = 0
    }

    mutating func delayAfterFailure(at now: TimeInterval) -> TimeInterval? {
        if let lastRestart, now - lastRestart >= Self.healthyRun {
            failures = 0
        }
        failures += 1
        guard failures <= Self.failureLimit else { return nil }
        let delay = failures <= Self.immediateRetries
            ? 0
            : min(Self.baseDelay * pow(2, Double(failures - Self.immediateRetries - 1)), Self.maxDelay)
        lastRestart = now + delay
        return delay
    }
}

typealias LegacyRecognitionDelivery = @Sendable (_ text: String?, _ isFinal: Bool, _ failure: NSError?) -> Void

typealias LegacyRecognitionTaskFactory = (
    _ recognizer: SFSpeechRecognizer,
    _ request: SFSpeechAudioBufferRecognitionRequest,
    _ deliver: @escaping LegacyRecognitionDelivery
) -> SFSpeechRecognitionTask?

final class LegacySpeechRecognizer: SpeechRecognizing {
    static let rotationTimeout: Duration = .seconds(3)
    static let liveTaskFactory: LegacyRecognitionTaskFactory = { recognizer, request, deliver in
        recognizer.recognitionTask(with: request) { result, error in
            deliver(result?.bestTranscription.formattedString, result?.isFinal ?? false, error as NSError?)
        }
    }

    private let makeTask: LegacyRecognitionTaskFactory
    private let slot = RecognitionRequestSlot()
    private let downmixer = MonoDownmixer()
    private var session: MicrophoneSession?
    private var rotationTimeoutTask: Task<Void, Never>?
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var route = RecognitionRoute.onDevice
    private var segmenter = LegacyTranscriptSegmenter()
    private var forward: SpeechRecognitionHandler?
    private var isFinishing = false
    private var backoff = LegacyRestartBackoff()
    private var restartTask: Task<Void, Never>?
    private var generation = 0
    private var taskGeneration = 0

    init(makeTask: @escaping LegacyRecognitionTaskFactory = LegacySpeechRecognizer.liveTaskFactory) {
        self.makeTask = makeTask
    }

    func start(localeIdentifier: String?, allowsServer: Bool, onEvent: @escaping SpeechRecognitionHandler) async throws {
        stop()
        guard let speechRecognizer = SpeechCallbacks.recognizer(forLocaleIdentifier: localeIdentifier) else {
            throw DictationIssue.localeUnsupported
        }
        let resolvedRoute = try RecognitionRoute.resolve(
            isAvailable: speechRecognizer.isAvailable,
            supportsOnDevice: speechRecognizer.supportsOnDeviceRecognition,
            allowsServer: allowsServer
        )
        let token = generation
        let relay: SpeechRecognitionHandler = { [weak self] event in
            guard let self, generation == token else { return }
            onEvent(event)
        }
        attach(speechRecognizer, route: resolvedRoute, forward: relay)
        let slot = slot
        let downmixer = downmixer
        let sink = MicrophoneTapSink(forward: relay) { buffer in
            if let mono = downmixer.convert(buffer) {
                slot.append(mono)
            }
        }
        let microphone = MicrophoneSession(
            sink: sink,
            onRouteChange: { [weak self] in
                guard let detached = slot.detachCurrent() else { return }
                detached.target.endAudio()
                DictationTrace.event("legacy.route_rotation", ["task": "\(detached.token)"])
                Task { @MainActor [weak self] in
                    self?.awaitRotation(of: detached.token)
                }
            },
            onFailure: { reason in
                DictationTrace.event("legacy.capture_failed", ["reason": reason])
                sink.reportFailure()
            }
        )
        session = microphone
        let startToken = generation
        do {
            try await microphone.startOffMain()
        } catch {
            guard startToken == generation else { return }
            stop()
            throw error
        }
        guard startToken == generation else { return }
        DictationTrace.event("legacy.start", [
            "locale": localeIdentifier ?? "system",
            "route": route == .onDevice ? "on_device" : "server",
        ])
        VoqoraLog.info("SpeechRecognizer", "Recognition started", ["route": route == .onDevice ? "on_device" : "server"])
    }

    func attach(_ speechRecognizer: SFSpeechRecognizer, route resolvedRoute: RecognitionRoute, forward relay: @escaping SpeechRecognitionHandler) {
        route = resolvedRoute
        forward = relay
        recognizer = speechRecognizer
        beginTask(reason: "start")
    }

    func finish() {
        DictationTrace.event("legacy.finish_requested", ["partialText": segmenter.current, "pendingSeconds": "\(slot.pendingDuration)"])
        isFinishing = true
        session?.stop()
        session = nil
        slot.closeInput()?.endAudio()
        if let restartTask {
            restartTask.cancel()
            self.restartTask = nil
            let token = generation
            Task { [weak self] in
                guard let self, generation == token else { return }
                finishWithoutRunningTask()
            }
        }
    }

    private func finishWithoutRunningTask() {
        if slot.hasPending {
            drainPendingAudio()
            return
        }
        DictationTrace.event("legacy.session_ended", ["result": "ended", "reason": "finish_during_backoff"])
        emit([.ended])
    }

    func stop() {
        DictationTrace.event("legacy.stop")
        generation += 1
        taskGeneration += 1
        rotationTimeoutTask?.cancel()
        rotationTimeoutTask = nil
        restartTask?.cancel()
        restartTask = nil
        task?.cancel()
        task = nil
        slot.replace(with: nil)?.endAudio()
        session?.stop()
        session = nil
        recognizer = nil
        forward = nil
        segmenter = LegacyTranscriptSegmenter()
        isFinishing = false
        backoff = LegacyRestartBackoff()
    }

    private func beginTask(reason: String) {
        guard let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = route == .onDevice
        request.addsPunctuation = true
        taskGeneration += 1
        let token = taskGeneration
        let slot = slot
        DictationTrace.event("legacy.task_begin", ["reason": reason, "task": "\(token)"])
        slot.replace(with: SpeechRequestTarget(request), token: token)?.endAudio()
        task = makeTask(recognizer, request) { text, isFinal, failure in
            if isFinal || failure != nil {
                slot.detach(token)
            }
            Task { @MainActor [weak self] in
                self?.handle(text: text, isFinal: isFinal, failure: failure, token: token)
            }
        }
    }

    private func awaitRotation(of token: Int) {
        guard token == taskGeneration else { return }
        rotationTimeoutTask?.cancel()
        rotationTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: Self.rotationTimeout)
            guard !Task.isCancelled, let self, taskGeneration == token else { return }
            DictationTrace.event("legacy.rotation_timeout", ["task": "\(token)"])
            task?.cancel()
            taskGeneration += 1
            process(text: nil, isFinal: true, failure: nil, token: taskGeneration)
        }
    }

    private func handle(text: String?, isFinal: Bool, failure: NSError?, token: Int) {
        guard token == taskGeneration else { return }
        process(text: text, isFinal: isFinal, failure: failure, token: token)
    }

    private func process(text: String?, isFinal: Bool, failure: NSError?, token: Int) {
        let failed = failure != nil
        if let text, !text.isEmpty {
            backoff.noteProgress()
        }
        if let text, !isFinal {
            DictationTrace.event("legacy.partial", ["text": text, "task": "\(token)"])
            let events = segmenter.ingest(text)
            traceRestart(events)
            emit(events)
        }
        if let failure {
            DictationTrace.event("legacy.error", [
                "domain": failure.domain,
                "code": "\(failure.code)",
                "task": "\(token)",
            ])
        }
        if isFinal {
            DictationTrace.event("legacy.final", ["text": text ?? "", "task": "\(token)"])
            let events = segmenter.finalize(text ?? "")
            traceRestart(events)
            emit(events)
        } else if failed {
            emit(segmenter.flush())
        } else {
            return
        }
        rotationTimeoutTask?.cancel()
        rotationTimeoutTask = nil
        guard !isFinishing else {
            if slot.hasPending {
                drainPendingAudio()
                return
            }
            let ending: SpeechRecognitionEvent = failed && !isFinal ? .failed : .ended
            DictationTrace.event("legacy.session_ended", ["result": ending == .failed ? "failed" : "ended"])
            emit([ending])
            return
        }
        restartAfterTaskEnded(failed: failed && !isFinal)
    }

    private func drainPendingAudio() {
        DictationTrace.event("legacy.finish_drain", ["pendingSeconds": "\(slot.pendingDuration)"])
        beginTask(reason: "finish_drain")
        slot.closeInput()?.endAudio()
    }

    private func restartAfterTaskEnded(failed: Bool) {
        guard failed else {
            VoqoraLog.info("SpeechRecognizer", "Recognition task ended mid-session; continuing in a new task", ["failed": "false"])
            beginTask(reason: "final")
            return
        }
        guard let delay = backoff.delayAfterFailure(at: ProcessInfo.processInfo.systemUptime) else {
            DictationTrace.event("legacy.session_ended", ["result": "failed", "reason": "restart_limit"])
            VoqoraLog.warn("SpeechRecognizer", "Recognition kept failing; ending the session")
            emit([.failed])
            return
        }
        VoqoraLog.info("SpeechRecognizer", "Recognition task ended mid-session; continuing in a new task", [
            "failed": "true",
            "delay": "\(delay)",
        ])
        guard delay > 0 else {
            beginTask(reason: "failure")
            return
        }
        let token = generation
        restartTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, generation == token else { return }
            restartTask = nil
            beginTask(reason: "failure_backoff")
        }
    }

    private func traceRestart(_ events: [SpeechRecognitionEvent]) {
        guard events.count > 1, case let .finalized(previous) = events[0] else { return }
        let replacement: String = switch events[events.count - 1] {
        case let .volatile(text), let .finalized(text): text
        default: ""
        }
        DictationTrace.event("legacy.restart_detected", ["previousText": previous, "newText": replacement])
    }

    private func emit(_ events: [SpeechRecognitionEvent]) {
        guard let forward else { return }
        events.forEach { forward($0) }
    }
}
