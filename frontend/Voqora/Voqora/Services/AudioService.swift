import Accelerate
import AppKit
import AVFoundation
import Combine

/// Completion handlers must hold the service weakly; freeing the engine on AVFoundation's queue traps.
private final nonisolated class AudioServiceReference: @unchecked Sendable {
    weak var service: AudioService?

    init(_ service: AudioService) {
        self.service = service
    }
}

@MainActor
class AudioService: NSObject, ObservableObject {
    enum ExportError: LocalizedError {
        case noAudioAvailable
        case couldNotSave

        var errorDescription: String? {
            switch self {
            case .noAudioAvailable:
                "There is no generated audio to save yet."
            case .couldNotSave:
                "Voqora could not save the audio clip to your Desktop."
            }
        }
    }

    @Published var isPlaying = false
    @Published var progress: Double = 0.0
    @Published var currentTime: TimeInterval = 0
    @Published var duration: TimeInterval = 0
    @Published var isDragging = false
    @Published var playbackCompleted = false
    @Published var completedSessionID: String?
    @Published private(set) var bufferingProgress: Double?
    @Published private(set) var volume: Float = 1.0
    @Published private(set) var playbackRate: Float = 1.0

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private let gainMixer = AVAudioMixerNode()
    private let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_PeakLimiter,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0,
        componentFlagsMask: 0
    ))
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
    private var lastOutputFormat: AVAudioFormat?
    private var engineConfigured = false

    private var lastAudioData = Data()
    private var headerAccumulator = Data()
    private var pcmAccumulator = Data()
    private var hasStrippedHeader = false
    private var isStreamActive = false
    private var hasStartedPlayback = false
    private var estimatedDuration: TimeInterval = 0
    private var prebuffer = StreamPrebuffer(startedAt: 0)
    private let clock: () -> TimeInterval
    private let startEngine: (AVAudioEngine) throws -> Void
    @Published private(set) var outputFailed = false

    private var currentAudioFile: AVAudioFile?
    private var audiobookFrameOffset: AVAudioFramePosition = 0
    private var audiobookTotalFrames: AVAudioFramePosition = 0
    private var audiobookSampleRate: Double = 24000
    private static let audiobookChunkSeconds: Double = 30
    private static let audiobookChunkLookahead = 2
    private var activeSessionID: String?

    private var generation = 0
    private var scheduledBufferCount = 0
    private var streamScheduledEndFrame: AVAudioFramePosition = 0
    private var nodePrimed = false
    /// Set when the output changed while paused and queued buffers were dropped; only `reposition` clears it.
    private var needsReposition = false
    // AVAudioPlayerNode.stop() resets its sample clock; pause() does not.
    private var timelineOrigin: TimeInterval = 0
    private var timer: AnyCancellable?
    private var volumeRampTimer: Timer?
    /// Fade timer, separate from `volumeRampTimer` so a volume change cannot cancel a fade.
    private var fadeTimer: Timer?
    /// Volume to restore when the fade completes; a volume change mid-fade updates it.
    private var fadeRestoreVolume: Float?
    private var volumeRampToken: UUID?
    private let offlineRendering: Bool
    private let engineIdleSuspendDelay: Duration
    private var engineIdleTask: Task<Void, Never>?

    var canExportLastClip: Bool {
        !lastAudioData.isEmpty && !isStreamActive
    }

    var hasMedia: Bool {
        currentAudioFile != nil || !lastAudioData.isEmpty
    }

    var streamRate: Double? {
        prebuffer.measuredRate
    }

    var availableDuration: TimeInterval {
        currentAudioFile != nil || !isStreamActive ? duration : renderedAudioSeconds
    }

    init(
        startingEngine: Bool = !RuntimeEnvironment.isRunningTests,
        offlineRendering: Bool = false,
        engineIdleSuspendDelay: Duration = .seconds(30),
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        startEngine: @escaping (AVAudioEngine) throws -> Void = { try $0.start() }
    ) {
        self.clock = clock
        self.startEngine = startEngine
        self.offlineRendering = offlineRendering
        self.engineIdleSuspendDelay = engineIdleSuspendDelay
        super.init()
        if startingEngine || offlineRendering {
            setupEngine()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self, name: .AVAudioEngineConfigurationChange, object: nil)
    }

    private func setupEngine() {
        engine.attach(playerNode)
        engine.attach(timePitch)
        engine.attach(gainMixer)
        engine.attach(limiter)
        connectGraph()
        if offlineRendering {
            do {
                try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
            } catch {
                VoqoraLog.error("AudioService", "Offline rendering unavailable", ["failureCode": "offline_render_failed"])
                return
            }
        }
        engineConfigured = true
        lastOutputFormat = engine.outputNode.outputFormat(forBus: 0)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleEngineConfigChange),
            name: .AVAudioEngineConfigurationChange,
            object: engine
        )
        do {
            try timedEngineCall("engine.start") { try startEngine(engine) }
            scheduleEngineIdleSuspend()
        } catch {
            VoqoraLog.error("AudioService", "Engine start error", ["failureCode": "engine_start_failed"])
        }
    }

    private func connectGraph() {
        engine.connect(playerNode, to: timePitch, format: format)
        engine.connect(timePitch, to: gainMixer, format: format)
        engine.connect(gainMixer, to: limiter, format: format)
        engine.connect(limiter, to: engine.mainMixerNode, format: format)
    }

    nonisolated static func isSlowEngineCall(milliseconds: Double) -> Bool {
        milliseconds > 100
    }

    private func timedEngineCall(_ name: String, _ body: () throws -> Void) rethrows {
        let started = DispatchTime.now().uptimeNanoseconds
        try body()
        let milliseconds = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
        if Self.isSlowEngineCall(milliseconds: milliseconds) {
            VoqoraLog.warn("AudioService", "Slow engine call", ["call": name, "ms": String(format: "%.0f", milliseconds)])
        }
    }

    @objc private func handleEngineConfigChange(_: Notification) {
        Task { @MainActor [weak self] in
            guard let self, engineConfigured else { return }
            reconcileEngineConfiguration()
        }
    }

    private func reconcileEngineConfiguration() {
        let current = engine.outputNode.outputFormat(forBus: 0)
        let previous = lastOutputFormat
        lastOutputFormat = current
        let formatChanged = previous == nil
            || previous?.sampleRate != current.sampleRate
            || previous?.channelCount != current.channelCount
        let wasPlaying = isPlaying
        VoqoraLog.info("AudioService", "Audio engine configuration changed", [
            "previousRate": previous.map { "\($0.sampleRate)" } ?? "unknown",
            "currentRate": "\(current.sampleRate)",
            "formatChanged": "\(formatChanged)",
            "wasPlaying": "\(wasPlaying)",
        ])
        if formatChanged {
            connectGraph()
        }
        guard wasPlaying else {
            if hasMedia {
                nodePrimed = false
                needsReposition = true
            }
            return
        }
        do {
            try timedEngineCall("engine.start") { try startEngine(engine) }
        } catch {
            VoqoraLog.error("AudioService", "Engine restart after device change failed", ["failureCode": "engine_restart_failed"])
            nodePrimed = false
            needsReposition = true
            pause()
            return
        }
        refreshPosition()
        reposition(to: currentTime, play: true)
    }

    private func beginStreamPlayback() {
        hasStartedPlayback = true
        bufferingProgress = nil
        startNode()
    }

    private func startNode() {
        guard engineConfigured else { return }
        engineIdleTask?.cancel()
        engineIdleTask = nil
        do {
            if !engine.isRunning {
                try timedEngineCall("engine.start") { try startEngine(engine) }
            }
        } catch {
            VoqoraLog.error("AudioService", "Start error", ["failureCode": "playback_start_failed"])
            outputFailed = true
            return
        }
        if outputFailed {
            outputFailed = false
        }
        playerNode.play()
        isPlaying = true
        startTimer()
    }

    private func startTimer() {
        timer?.cancel()
        timer = Timer.publish(every: 0.1, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.tick()
            }
    }

    private func tick() {
        guard isPlaying else { return }
        refreshPosition()
        publishProgress()
        if currentAudioFile == nil, !isStreamActive, duration > 0, let raw = rawPosition(), raw >= duration + 0.75 {
            finishStreamPlayback()
        }
    }

    private func rawPosition() -> TimeInterval? {
        guard playerNode.isPlaying,
              let nodeTime = playerNode.lastRenderTime,
              nodeTime.isSampleTimeValid,
              let playerTime = playerNode.playerTime(forNodeTime: nodeTime),
              playerTime.sampleTime > 0
        else { return nil }
        return timelineOrigin + Double(playerTime.sampleTime) / playerTime.sampleRate
    }

    private var streamScheduledEndSeconds: TimeInterval {
        Double(streamScheduledEndFrame) / format.sampleRate
    }

    private func rebaseStarvedStreamClock() {
        guard currentAudioFile == nil, isPlaying, let raw = rawPosition(), raw > streamScheduledEndSeconds else { return }
        timelineOrigin -= raw - streamScheduledEndSeconds
    }

    private func refreshPosition() {
        guard isPlaying, var position = rawPosition() else { return }
        if currentAudioFile == nil {
            position = min(position, streamScheduledEndSeconds)
        }
        currentTime = duration > 0 ? min(position, duration) : position
    }

    private func publishProgress() {
        guard !isDragging else { return }
        progress = duration > 0 ? min(1.0, max(0, currentTime / duration)) : 0
    }

    func togglePause() {
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    func pause() {
        guard isPlaying else { return }
        refreshPosition()
        rebaseStarvedStreamClock()
        playerNode.pause()
        timer?.cancel()
        isPlaying = false
        publishProgress()
        scheduleEngineIdleSuspend()
    }

    private func scheduleEngineIdleSuspend() {
        guard engineConfigured else { return }
        engineIdleTask?.cancel()
        engineIdleTask = Task { [weak self, engineIdleSuspendDelay] in
            try? await Task.sleep(for: engineIdleSuspendDelay)
            guard !Task.isCancelled, let self, !isPlaying, engine.isRunning else { return }
            timedEngineCall("engine.pause") { self.engine.pause() }
        }
    }

    private func haltPlayer() {
        timedEngineCall("playerNode.stop") { playerNode.stop() }
        timePitch.reset()
        limiter.reset()
        scheduledBufferCount = 0
    }

    func resume() {
        guard hasMedia, duration > 0 else { return }
        if playbackCompleted || !nodePrimed || needsReposition {
            reposition(to: playbackCompleted ? 0 : currentTime, play: true)
            return
        }
        if currentAudioFile == nil {
            beginStreamPlayback()
        } else {
            startNode()
        }
    }

    func seek(toSeconds seconds: TimeInterval) {
        guard hasMedia else { return }
        reposition(to: seconds, play: isPlaying)
    }

    func seek(to percentage: Double) {
        guard duration > 0 else { return }
        seek(toSeconds: max(0, min(1, percentage)) * duration)
    }

    func skip(by seconds: TimeInterval) {
        guard duration > 0 else { return }
        seek(toSeconds: max(0, min(duration, currentTime + seconds)))
    }

    private func reposition(to seconds: TimeInterval, play: Bool) {
        needsReposition = false
        generation += 1
        haltPlayer()
        playbackCompleted = false
        if currentAudioFile != nil {
            repositionFile(to: seconds, play: play)
        } else if !lastAudioData.isEmpty {
            repositionStream(to: seconds, play: play)
        }
    }

    private func repositionFile(to seconds: TimeInterval, play: Bool) {
        let requested = max(0, AVAudioFramePosition(seconds * audiobookSampleRate))
        let target = requested < audiobookTotalFrames
            ? requested
            : max(0, audiobookTotalFrames - AVAudioFramePosition(audiobookSampleRate * 0.25))
        audiobookFrameOffset = target
        timelineOrigin = Double(target) / audiobookSampleRate
        currentTime = timelineOrigin
        publishProgress()
        guard target < audiobookTotalFrames else {
            finishFilePlayback(sessionID: activeSessionID)
            return
        }
        for _ in 0 ..< Self.audiobookChunkLookahead {
            scheduleNextFileChunk()
        }
        nodePrimed = true
        if play {
            startNode()
        } else {
            timer?.cancel()
            isPlaying = false
        }
    }

    private func repositionStream(to seconds: TimeInterval, play: Bool) {
        let totalFrames = lastAudioData.count / 2
        let lastFrame = isStreamActive ? max(0, totalFrames - 1) : totalFrames
        let frame = max(0, min(lastFrame, Int(seconds * format.sampleRate)))
        timelineOrigin = Double(frame) / format.sampleRate
        currentTime = timelineOrigin
        publishProgress()
        if frame >= totalFrames, !isStreamActive {
            finishStreamPlayback()
            return
        }
        streamScheduledEndFrame = AVAudioFramePosition(frame)
        if let buffer = dataToBuffer(lastAudioData.subdata(in: frame * 2 ..< totalFrames * 2)) {
            scheduleStreamBuffer(buffer)
        }
        nodePrimed = true
        if play {
            beginStreamPlayback()
        } else {
            timer?.cancel()
            isPlaying = false
        }
    }

    func setEstimatedDuration(textLength: Int, speed: Double) {
        let rawSeconds = Double(textLength) / 12.0
        estimatedDuration = max(1.0, rawSeconds / max(0.1, speed))
        duration = estimatedDuration
    }

    func prepareForStream(expectedRate: Double? = nil) {
        stop()
        prebuffer = StreamPrebuffer(startedAt: clock(), expectedRate: expectedRate)
        progress = 0
        currentTime = 0
        timelineOrigin = 0
        duration = 0
        playbackCompleted = false
        lastAudioData = Data()
        pcmAccumulator = Data()
        headerAccumulator = Data()
        estimatedDuration = 0
        outputFailed = false
        isStreamActive = true
        if engineConfigured, !engine.isRunning {
            try? timedEngineCall("engine.start") { try startEngine(engine) }
        }
        hasStartedPlayback = false
        isPlaying = false
    }

    func playChunk(_ data: Data, volume: Float) {
        var incoming = data
        if !hasStrippedHeader {
            headerAccumulator.append(incoming)
            guard headerAccumulator.count >= 44 else { return }
            incoming = headerAccumulator.suffix(from: 44)
            hasStrippedHeader = true
            headerAccumulator = Data()
        }
        guard !incoming.isEmpty else { return }

        pcmAccumulator.append(incoming)
        let evenBytes = (pcmAccumulator.count / 2) * 2
        guard evenBytes > 0 else { return }
        let chunk = pcmAccumulator.prefix(evenBytes)
        pcmAccumulator.removeFirst(evenBytes)

        lastAudioData.append(chunk)
        duration = max(estimatedDuration, renderedAudioSeconds)
        prebuffer.receive(totalSeconds: renderedAudioSeconds, at: clock())

        // While a reposition is pending, chunks stay in `lastAudioData`; `reposition` schedules them all.
        if !needsReposition {
            guard let buffer = dataToBuffer(Data(chunk)) else { return }
            if fadeTimer != nil {
            } else if abs(playerNode.volume - volume) > 0.02 {
                rampVolume(to: volume)
            } else {
                playerNode.volume = volume
            }
            scheduleStreamBuffer(buffer)
            nodePrimed = true
        }
        if !hasStartedPlayback, lastAudioData.count > 480 {
            bufferingProgress = prebuffer.progress(expectedDuration: estimatedDuration)
            if bufferingProgress == nil {
                startBufferedStream()
            }
        }
    }

    private func startBufferedStream() {
        if needsReposition {
            reposition(to: currentTime, play: true)
        } else {
            beginStreamPlayback()
        }
    }

    func finishStream() {
        isStreamActive = false
        if !pcmAccumulator.isEmpty {
            playChunk(Data(), volume: playerNode.volume)
        }
        if !lastAudioData.isEmpty {
            duration = Double(lastAudioData.count / 2) / format.sampleRate
            if !hasStartedPlayback {
                startBufferedStream()
            }
        }
        if scheduledBufferCount == 0, isPlaying {
            finishStreamPlayback()
        }
    }

    private func scheduleStreamBuffer(_ buffer: AVAudioPCMBuffer) {
        guard engineConfigured else { return }
        rebaseStarvedStreamClock()
        streamScheduledEndFrame += AVAudioFramePosition(buffer.frameLength)
        scheduledBufferCount += 1
        let gen = generation
        let reference = AudioServiceReference(self)
        playerNode.scheduleBuffer(buffer, at: nil, options: []) {
            Task { @MainActor in
                reference.service?.streamBufferFinished(generation: gen)
            }
        }
    }

    private func streamBufferFinished(generation gen: Int) {
        guard gen == generation else { return }
        scheduledBufferCount -= 1
        if !isStreamActive, scheduledBufferCount == 0, isPlaying {
            finishStreamPlayback()
        }
    }

    private func finishStreamPlayback() {
        generation += 1
        timer?.cancel()
        haltPlayer()
        nodePrimed = false
        currentTime = duration
        timelineOrigin = duration
        progress = duration > 0 ? 1 : 0
        completedSessionID = nil
        playbackCompleted = true
        isPlaying = false
        scheduleEngineIdleSuspend()
    }

    func loadAndPlayWAV(at url: URL, sessionID: String? = nil, startingAt seconds: TimeInterval = 0) throws {
        stop()
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        if engineConfigured, !engine.isRunning {
            try timedEngineCall("engine.start") { try startEngine(engine) }
        }
        currentAudioFile = file
        audiobookSampleRate = file.processingFormat.sampleRate
        audiobookTotalFrames = file.length
        duration = Double(file.length) / audiobookSampleRate
        lastAudioData = Data()
        activeSessionID = sessionID
        hasStrippedHeader = true
        playerNode.volume = volume
        reposition(to: seconds, play: true)
    }

    private func scheduleNextFileChunk() {
        guard engineConfigured, let file = currentAudioFile, audiobookFrameOffset < audiobookTotalFrames else { return }
        let chunkFrames = AVAudioFrameCount(
            min(
                AVAudioFramePosition(Self.audiobookChunkSeconds * audiobookSampleRate),
                audiobookTotalFrames - audiobookFrameOffset
            )
        )
        guard chunkFrames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunkFrames)
        else { return }
        do {
            file.framePosition = audiobookFrameOffset
            try file.read(into: buffer, frameCount: chunkFrames)
        } catch {
            VoqoraLog.error("AudioService", "Audiobook chunk read error", ["failureCode": "audiobook_chunk_read_failed"])
            return
        }
        audiobookFrameOffset += AVAudioFramePosition(buffer.frameLength)
        scheduledBufferCount += 1
        let gen = generation
        let sessionID = activeSessionID
        let reference = AudioServiceReference(self)
        playerNode.scheduleBuffer(buffer, at: nil, options: []) {
            Task { @MainActor in
                reference.service?.fileBufferFinished(generation: gen, sessionID: sessionID)
            }
        }
    }

    private func fileBufferFinished(generation gen: Int, sessionID: String?) {
        guard gen == generation else { return }
        scheduledBufferCount -= 1
        if audiobookFrameOffset < audiobookTotalFrames {
            scheduleNextFileChunk()
        } else if scheduledBufferCount == 0, isPlaying {
            finishFilePlayback(sessionID: sessionID)
        }
    }

    private func finishFilePlayback(sessionID: String?) {
        generation += 1
        timer?.cancel()
        haltPlayer()
        nodePrimed = false
        audiobookFrameOffset = audiobookTotalFrames
        currentTime = duration
        timelineOrigin = duration
        progress = duration > 0 ? 1 : 0
        completedSessionID = sessionID
        playbackCompleted = true
        isPlaying = false
        scheduleEngineIdleSuspend()
    }

    func stop() {
        volumeRampTimer?.invalidate()
        volumeRampTimer = nil
        if fadeTimer != nil {
            fadeTimer?.invalidate()
            fadeTimer = nil
            if let restore = fadeRestoreVolume {
                volume = restore
                playerNode.volume = restore
            }
            fadeRestoreVolume = nil
        }
        generation += 1
        setPlaybackRate(1.0)
        haltPlayer()
        timer?.cancel()
        let wasFileBacked = currentAudioFile != nil
        let wasStreaming = isStreamActive
        isPlaying = false
        hasStartedPlayback = false
        bufferingProgress = nil
        isStreamActive = false
        hasStrippedHeader = false
        streamScheduledEndFrame = 0
        nodePrimed = false
        needsReposition = false
        isDragging = false
        pcmAccumulator = Data()
        headerAccumulator = Data()
        estimatedDuration = 0
        currentAudioFile = nil
        audiobookFrameOffset = 0
        audiobookTotalFrames = 0
        activeSessionID = nil
        completedSessionID = nil
        currentTime = 0
        timelineOrigin = 0
        progress = 0
        if wasFileBacked {
            duration = 0
        } else if wasStreaming {
            duration = Double(lastAudioData.count / 2) / format.sampleRate
        }
        scheduleEngineIdleSuspend()
    }

    func fadeOutAndStop(over seconds: TimeInterval = 0.15) {
        fadeOut(over: seconds) { $0.stop() }
    }

    func fadeOutAndPause(over seconds: TimeInterval) {
        fadeOut(over: seconds) { $0.pause() }
    }

    private func fadeOut(over seconds: TimeInterval, then finish: @escaping (AudioService) -> Void) {
        guard isPlaying else { finish(self); return }
        let startVolume = playerNode.volume
        let steps = max(3, Int(seconds / 0.02))
        let stepDuration = seconds / Double(steps)
        let delta = startVolume / Float(steps)
        var step = 0
        volumeRampTimer?.invalidate()
        volumeRampTimer = nil
        fadeTimer?.invalidate()
        fadeRestoreVolume = volume
        fadeTimer = Timer.scheduledTimer(withTimeInterval: stepDuration, repeats: true) { [weak self] timer in
            DispatchQueue.main.async {
                guard let self, self.fadeTimer === timer else { timer.invalidate(); return }
                step += 1
                self.playerNode.volume = max(0, startVolume - delta * Float(step))
                if step >= steps {
                    timer.invalidate()
                    self.fadeTimer = nil
                    let restore = self.fadeRestoreVolume ?? startVolume
                    self.fadeRestoreVolume = nil
                    finish(self)
                    self.volume = restore
                    self.playerNode.volume = restore
                }
            }
        }
    }

    func setVolume(_ newValue: Float) {
        let clamped = max(0, min(1.5, newValue))
        volume = clamped
        if fadeTimer != nil {
            fadeRestoreVolume = clamped
            return
        }
        if abs(playerNode.volume - clamped) > 0.01 {
            rampVolume(to: clamped)
        } else {
            playerNode.volume = clamped
        }
    }

    nonisolated static func clampedPlaybackRate(_ rate: Float) -> Float {
        max(0.5, min(2.5, rate))
    }

    func setPlaybackRate(_ rate: Float) {
        let clamped = Self.clampedPlaybackRate(rate)
        playbackRate = clamped
        timePitch.rate = clamped
    }

    private func rampVolume(to targetVolume: Float) {
        guard fadeTimer == nil else { return }
        volumeRampTimer?.invalidate()
        let initialVolume = playerNode.volume
        guard abs(initialVolume - targetVolume) > 0.01 else {
            playerNode.volume = targetVolume
            return
        }
        let steps = 5
        let delta = (targetVolume - initialVolume) / Float(steps)
        var step = 0
        let token = UUID()
        volumeRampToken = token
        volumeRampTimer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            step += 1
            let newVolume = initialVolume + delta * Float(step)
            DispatchQueue.main.async {
                self.playerNode.volume = newVolume
            }
            if step >= steps {
                DispatchQueue.main.async {
                    self.playerNode.volume = targetVolume
                    if self.volumeRampToken == token {
                        self.volumeRampTimer = nil
                        self.volumeRampToken = nil
                    }
                }
                timer.invalidate()
            }
        }
    }

    private func dataToBuffer(_ data: Data) -> AVAudioPCMBuffer? {
        let frameCount = data.count / 2
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)),
              let channel = buffer.floatChannelData?[0]
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        var samples = [Int16](repeating: 0, count: frameCount)
        _ = samples.withUnsafeMutableBytes { data.copyBytes(to: $0, count: frameCount * 2) }
        var scale: Float = 1 / 32768
        vDSP_vflt16(samples, 1, channel, 1, vDSP_Length(frameCount))
        vDSP_vsmul(channel, 1, &scale, channel, 1, vDSP_Length(frameCount))
        return buffer
    }

    func streamPauses() async -> [AudioPause] {
        let pcm = lastAudioData
        let sampleRate = format.sampleRate
        return await Task.detached(priority: .userInitiated) {
            AudioPause.detect(inPCM16: pcm, sampleRate: sampleRate)
        }.value
    }

    var renderedAudioSeconds: Double {
        if audiobookTotalFrames > 0 {
            return Double(audiobookTotalFrames) / max(1, audiobookSampleRate)
        }
        return Double(lastAudioData.count / 2) / format.sampleRate
    }

    func exportToDesktop() async throws -> URL {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        let timestamp = Int(Date().timeIntervalSince1970)
        let pcmData = lastAudioData
        do {
            let exportedURL = try await Task.detached(priority: .userInitiated) {
                try Self.writeWAV(pcmData: pcmData, to: desktop, timestamp: timestamp)
            }.value
            MetricsService.shared.trackExport(audioSeconds: renderedAudioSeconds)
            UsageStatsStore.shared.recordExport()
            return exportedURL
        } catch let error as ExportError {
            throw error
        } catch {
            throw ExportError.couldNotSave
        }
    }

    nonisolated static func writeWAV(
        pcmData: Data,
        to directory: URL,
        timestamp: Int,
        fileManager: FileManager = .default
    ) throws -> URL {
        guard !pcmData.isEmpty else { throw ExportError.noAudioAvailable }
        let headerSize = 44
        let totalSize = pcmData.count + headerSize - 8
        var header = Data()
        header.append("RIFF".data(using: .ascii)!)
        header.append(contentsOf: withUnsafeBytes(of: UInt32(totalSize)) { Data($0) })
        header.append("WAVEfmt ".data(using: .ascii)!)
        header.append(contentsOf: withUnsafeBytes(of: UInt32(16)) { Data($0) })
        header.append(contentsOf: withUnsafeBytes(of: UInt16(1)) { Data($0) })
        header.append(contentsOf: withUnsafeBytes(of: UInt16(1)) { Data($0) })
        header.append(contentsOf: withUnsafeBytes(of: UInt32(24000)) { Data($0) })
        header.append(contentsOf: withUnsafeBytes(of: UInt32(24000 * 2)) { Data($0) })
        header.append(contentsOf: withUnsafeBytes(of: UInt16(2)) { Data($0) })
        header.append(contentsOf: withUnsafeBytes(of: UInt16(16)) { Data($0) })
        header.append("data".data(using: .ascii)!)
        header.append(contentsOf: withUnsafeBytes(of: UInt32(pcmData.count)) { Data($0) })

        let exportURL = uniqueWAVExportURL(in: directory, timestamp: timestamp, fileManager: fileManager)
        do {
            var file = Data(capacity: headerSize + pcmData.count)
            file.append(header)
            file.append(pcmData)
            try file.write(to: exportURL, options: .atomic)
        } catch {
            throw ExportError.couldNotSave
        }
        return exportURL
    }

    private nonisolated static func uniqueWAVExportURL(in directory: URL, timestamp: Int, fileManager: FileManager) -> URL {
        let stem = "Voqora_\(timestamp)"
        var suffix = 1
        var url = directory.appendingPathComponent("\(stem).wav")
        while fileManager.fileExists(atPath: url.path) {
            suffix += 1
            url = directory.appendingPathComponent("\(stem)_\(suffix).wav")
        }
        return url
    }
}

#if DEBUG
    extension AudioService {
        var engineIsRunningForTesting: Bool {
            engine.isRunning
        }

        func renderForTesting(seconds: Double) async throws -> [Float] {
            let blockFrames: AVAudioFrameCount = 1024
            let blocks = Int((seconds * format.sampleRate / Double(blockFrames)).rounded(.up))
            guard let output = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: blockFrames) else { return [] }
            var samples: [Float] = []
            for _ in 0 ..< blocks {
                if engine.isRunning {
                    _ = try engine.renderOffline(blockFrames, to: output)
                    if let channel = output.floatChannelData?[0] {
                        samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
                    }
                } else {
                    samples.append(contentsOf: repeatElement(0, count: Int(blockFrames)))
                }
                await Task.yield()
                tick()
            }
            return samples
        }

        func orphanScheduledBuffersForTesting() {
            generation += 1
        }

        func simulateConfigurationChangeForTesting(dropsScheduledBuffers: Bool) {
            if dropsScheduledBuffers {
                generation += 1
                playerNode.stop()
            }
            engine.stop()
            reconcileEngineConfiguration()
        }
    }
#endif
