@testable import Voqora
import XCTest

@MainActor
final class StreamPrebufferTests: XCTestCase {
    private var now: TimeInterval = 0

    func test_fastEngineStartsOnItsFirstChunk() {
        var buffer = StreamPrebuffer(startedAt: 0)
        buffer.receive(totalSeconds: 1, at: 0.45)

        XCTAssertNil(buffer.progress(expectedDuration: 600))
    }

    func test_unknownLengthStartsAtOnce() {
        var buffer = StreamPrebuffer(startedAt: 0)
        buffer.receive(totalSeconds: 0.5, at: 20)

        XCTAssertNil(buffer.progress(expectedDuration: 0))
    }

    func test_openingBurstDoesNotCountTowardsTheRate() throws {
        var buffer = StreamPrebuffer(startedAt: 0)
        buffer.receive(totalSeconds: 1, at: 5)
        buffer.receive(totalSeconds: 4, at: 5.1)
        buffer.receive(totalSeconds: 5, at: 7)

        XCTAssertEqual(try XCTUnwrap(buffer.measuredRate), 0.5, accuracy: 0.001)
    }

    func test_fastEngineStartsSoonAfterASlowLoad() {
        var buffer = StreamPrebuffer(startedAt: 0)
        buffer.receive(totalSeconds: 0.4, at: 6)
        XCTAssertNotNil(buffer.progress(expectedDuration: 60))

        buffer.receive(totalSeconds: 1.6, at: 6.7)
        XCTAssertNil(buffer.progress(expectedDuration: 60))
    }

    func test_rateFromTheLastReadSkipsTheWait() {
        var buffer = StreamPrebuffer(startedAt: 0, expectedRate: 1.5)
        buffer.receive(totalSeconds: 0.4, at: 0.8)

        XCTAssertNil(buffer.progress(expectedDuration: 60))
    }

    func test_slowEnginesNeverStallOnceTheyStart() throws {
        for (segment, rate) in [(3.0, 0.4), (4.0, 0.38), (2.0, 0.7), (1.0, 0.95), (0.4, 1.4)] {
            let duration = 60.0
            let arrivals = (1 ... Int(duration / segment)).map { (time: Double($0) * segment / rate, total: Double($0) * segment) }
            var buffer = StreamPrebuffer(startedAt: 0)
            let start = try XCTUnwrap(arrivals.first { arrival in
                buffer.receive(totalSeconds: arrival.total, at: arrival.time)
                return buffer.progress(expectedDuration: duration) == nil
            })

            for (arrived, next) in zip(arrivals, arrivals.dropFirst()) where next.time > start.time {
                XCTAssertLessThanOrEqual(next.time - start.time, arrived.total, "rate \(rate), segment \(segment)")
            }
        }
    }

    func test_playbackWaitsWhileBufferingAndReportsProgress() throws {
        let audio = makeAudio()
        audio.prepareForStream()
        audio.setEstimatedDuration(textLength: 120, speed: 1)

        now = 2
        audio.playChunk(wav(seconds: 1), volume: 1)
        XCTAssertFalse(audio.isPlaying)
        XCTAssertEqual(try XCTUnwrap(audio.bufferingProgress), 1 / 5.5, accuracy: 0.01)

        now = 4
        audio.playChunk(pcm(seconds: 5), volume: 1)
        XCTAssertTrue(audio.isPlaying)
        XCTAssertNil(audio.bufferingProgress)
    }

    func test_finishingTheStreamStartsWhateverIsBuffered() {
        let audio = makeAudio()
        audio.prepareForStream()
        audio.setEstimatedDuration(textLength: 120, speed: 1)
        now = 10
        audio.playChunk(wav(seconds: 1), volume: 1)
        XCTAssertFalse(audio.isPlaying)

        audio.finishStream()

        XCTAssertTrue(audio.isPlaying)
        XCTAssertNil(audio.bufferingProgress)
    }

    func test_pressingPlayWhileBufferingStartsAtOnceAndStaysUnderTheUsersControl() {
        let audio = makeAudio()
        audio.prepareForStream()
        audio.setEstimatedDuration(textLength: 1200, speed: 1)
        now = 10
        audio.playChunk(wav(seconds: 1), volume: 1)

        audio.togglePause()
        XCTAssertTrue(audio.isPlaying)
        XCTAssertNil(audio.bufferingProgress)

        audio.togglePause()
        now = 12
        audio.playChunk(pcm(seconds: 1), volume: 1)
        XCTAssertFalse(audio.isPlaying)
    }

    func test_stoppingClearsTheBufferingState() {
        let audio = makeAudio()
        audio.prepareForStream()
        audio.setEstimatedDuration(textLength: 1200, speed: 1)
        now = 10
        audio.playChunk(wav(seconds: 1), volume: 1)
        XCTAssertNotNil(audio.bufferingProgress)

        audio.stop()

        XCTAssertNil(audio.bufferingProgress)
    }

    private func makeAudio() -> AudioService {
        now = 0
        return AudioService(startingEngine: false, offlineRendering: true, clock: { [weak self] in self?.now ?? 0 })
    }

    private func wav(seconds: Double) -> Data {
        Data(count: 44) + pcm(seconds: seconds)
    }

    private func pcm(seconds: Double) -> Data {
        Data(count: Int(seconds * 24000) * 2)
    }
}
