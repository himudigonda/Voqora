import Foundation

/// Decides how much streamed speech to hold back so that playback never catches up with the engine.
nonisolated struct StreamPrebuffer: Equatable, Sendable {
    static let safety = 0.9
    static let openingBurst: TimeInterval = 0.25
    static let measuringWindow: TimeInterval = 0.6

    private let startedAt: TimeInterval
    private let expectedRate: Double?
    private var firstArrival: TimeInterval?
    private var lastArrival: TimeInterval = 0
    private var openingSeconds: TimeInterval = 0
    private var receivedSeconds: TimeInterval = 0

    init(startedAt: TimeInterval, expectedRate: Double? = nil) {
        self.startedAt = startedAt
        self.expectedRate = expectedRate
    }

    mutating func receive(totalSeconds: TimeInterval, at now: TimeInterval) {
        let arrival = firstArrival ?? now
        firstArrival = arrival
        lastArrival = now
        receivedSeconds = totalSeconds
        if now - arrival < Self.openingBurst {
            openingSeconds = totalSeconds
        }
    }

    /// Seconds of speech delivered per second, or nil until enough has arrived to tell.
    var measuredRate: Double? {
        guard let firstArrival, lastArrival - firstArrival >= Self.measuringWindow else { return nil }
        return (receivedSeconds - openingSeconds) / (lastArrival - firstArrival)
    }

    /// Progress towards a stall-free start, or nil once playback can begin.
    func progress(expectedDuration: TimeInterval) -> Double? {
        let rate = measuredRate ?? expectedRate ?? receivedSeconds / max(lastArrival - startedAt, 0.001)
        let needed = expectedDuration * (1 - rate * Self.safety)
        return receivedSeconds >= needed ? nil : receivedSeconds / needed
    }
}
