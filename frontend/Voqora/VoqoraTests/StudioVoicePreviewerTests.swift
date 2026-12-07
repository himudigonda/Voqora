import AVFoundation
import Foundation
@testable import Voqora
import XCTest

private final class SilentPlayer: AVAudioPlayer {
    override func play() -> Bool {
        false
    }
}

private final class MutedPlayer: AVAudioPlayer {
    override func play() -> Bool {
        true
    }
}

@MainActor
final class StudioVoicePreviewerTests: XCTestCase {
    private func wavData() throws -> Data {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try AudioService.writeWAV(pcmData: Data(repeating: 0, count: 4800), to: directory, timestamp: 1)
        return try Data(contentsOf: url)
    }

    func test_aPlayerThatDoesNotStartReportsAnErrorInsteadOfShowingStop() async throws {
        let service = StudioFakePodcastService()
        service.previewData = try wavData()
        let previewer = StudioVoicePreviewer(service: service) { try SilentPlayer(data: $0) }

        previewer.play(voice: "ming:custom:ab12", sentence: "Hello")
        await StudioFixtures.waitUntil { previewer.errorMessage != nil }

        XCTAssertNil(previewer.playingVoice)
        XCTAssertNil(previewer.loadingVoice)
        XCTAssertEqual(previewer.errorMessage, "Voqora couldn't play this voice preview.")
    }
}

@MainActor
final class VoicePreviewDeliveryTests: XCTestCase {
    func test_aBundledVoiceWithCustomDeliveryIsSynthesizedAtThatDelivery() async {
        let service = StudioFakePodcastService()
        let previewer = StudioVoicePreviewer(service: service) { try SilentPlayer(data: $0) }
        let delivery = VoicePreviewDelivery(speed: 1.95, pauseScale: 1.4)

        previewer.play(voice: "af_bella", sentence: "Hello", delivery: delivery)
        await StudioFixtures.waitUntil { !service.previewRequests.isEmpty }

        XCTAssertEqual(service.previewRequests.map(\.voice), ["af_bella"])
        XCTAssertEqual(service.previewRequests.first?.delivery, delivery)
    }

    func test_aBundledVoiceAtStandardDeliveryPlaysTheShippedSample() {
        let service = StudioFakePodcastService()
        let previewer = StudioVoicePreviewer(service: service) { try MutedPlayer(data: $0) }

        previewer.play(voice: "af_bella", sentence: "Hello", delivery: VoicePreviewDelivery(speed: 1.0, pauseScale: 1.0))

        XCTAssertNil(previewer.loadingVoice)
        XCTAssertEqual(previewer.playingVoice, "af_bella")
        previewer.stop()
    }

    func test_thePreviewRequestSendsSpeedAndPauseScaleOnlyWhenGiven() throws {
        let withDelivery = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            PodcastSpeechPreviewRequest(text: "Hi", voice: "af_bella", delivery: VoicePreviewDelivery(speed: 1.95, pauseScale: 1.4))
        )) as? [String: Any]
        XCTAssertEqual(withDelivery?["speed"] as? Double, 1.95)
        XCTAssertEqual(withDelivery?["pause_scale"] as? Double, 1.4)

        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            PodcastSpeechPreviewRequest(text: "Hi", voice: "af_bella")
        )) as? [String: Any]
        XCTAssertEqual(Set(plain?.keys ?? [:].keys), ["text", "voice"])
    }

    func test_deliveryClampsToTheRangesTheBackendAccepts() {
        let delivery = VoicePreviewDelivery(speed: 3.0, pauseScale: 0.1)
        XCTAssertEqual(delivery.speed, 2.0)
        XCTAssertEqual(delivery.pauseScale, PauseScale.minimum)
    }
}

private final class SampleRecordingMingService: MingVoiceServing {
    var sampleData = Data()
    private(set) var sampledIDs: [String] = []

    func design(_: MingVoiceDesignRequest) async throws -> SpeechEngineVoice {
        throw CancellationError()
    }

    func clone(_: MingVoiceCloneRequest) async throws -> SpeechEngineVoice {
        throw CancellationError()
    }

    func delete(id _: String) async throws {}

    func sample(id: String) async throws -> Data {
        sampledIDs.append(id)
        return sampleData
    }
}

@MainActor
final class MingVoicePreviewTests: XCTestCase {
    func test_aMingVoiceAtStandardDeliveryPlaysItsCachedSampleInsteadOfRendering() async {
        let service = StudioFakePodcastService()
        let ming = SampleRecordingMingService()
        let previewer = StudioVoicePreviewer(service: service, mingSamples: ming) { try SilentPlayer(data: $0) }

        previewer.play(voice: "ming:US_Emma", sentence: "Hello")
        await StudioFixtures.waitUntil { !ming.sampledIDs.isEmpty }

        XCTAssertEqual(ming.sampledIDs, ["ming:US_Emma"])
        XCTAssertTrue(service.previewRequests.isEmpty)
    }

    func test_aMingVoiceWithCustomDeliveryIsRenderedAtThatDelivery() async {
        let service = StudioFakePodcastService()
        let ming = SampleRecordingMingService()
        let previewer = StudioVoicePreviewer(service: service, mingSamples: ming) { try SilentPlayer(data: $0) }
        let delivery = VoicePreviewDelivery(speed: 1.4, pauseScale: 1.4)

        previewer.play(voice: "ming:US_Emma", sentence: "Hello", delivery: delivery)
        await StudioFixtures.waitUntil { !service.previewRequests.isEmpty }

        XCTAssertTrue(ming.sampledIDs.isEmpty)
        XCTAssertEqual(service.previewRequests.first?.delivery, delivery)
    }
}

@MainActor
final class StreamedVoicePreviewTests: XCTestCase {
    private let delivery = VoicePreviewDelivery(speed: 1.4, pauseScale: 1.0)

    private func makeAudio() -> AudioService {
        AudioService(startingEngine: false, offlineRendering: true, engineIdleSuspendDelay: .seconds(60))
    }

    private func playback(_ audio: AudioService, interrupts: SpeechInterruptSignal? = nil, stopSpeech: @escaping @MainActor () -> Void = {}) -> StreamingPreviewPlayback {
        StreamingPreviewPlayback(audio: audio, speechInterrupts: interrupts ?? SpeechInterruptSignal(), stopSpeech: stopSpeech)
    }

    private func audioChunk(frames: Int) -> Data {
        Data(count: 44) + Data(repeating: 1, count: frames * 2)
    }

    func test_aStreamedPreviewStartsPlayingBeforeTheResponseCompletes() async throws {
        let service = StudioFakePodcastService()
        let audio = makeAudio()
        var speechStops = 0
        let previewer = StudioVoicePreviewer(service: service)

        previewer.play(voice: "af_bella", sentence: "Hello", delivery: delivery, playback: playback(audio) { speechStops += 1 })
        XCTAssertEqual(previewer.loadingVoice, "af_bella")
        XCTAssertEqual(speechStops, 1)

        service.yieldPreviewChunk(audioChunk(frames: 1200))
        await StudioFixtures.waitUntil { previewer.playingVoice != nil }

        XCTAssertEqual(previewer.playingVoice, "af_bella")
        XCTAssertNil(previewer.loadingVoice)
        XCTAssertTrue(audio.isPlaying)
        XCTAssertFalse(service.previewStreamCancelled)

        service.finishPreviewStream()
        _ = try await audio.renderForTesting(seconds: 1)
        await StudioFixtures.waitUntil { previewer.playingVoice == nil }

        XCTAssertNil(previewer.playingVoice)
        XCTAssertNil(previewer.errorMessage)
    }

    func test_stopCancelsTheStreamAndSilencesPlayback() async {
        let service = StudioFakePodcastService()
        let audio = makeAudio()
        let previewer = StudioVoicePreviewer(service: service)

        previewer.toggle(voice: "af_bella", sentence: "Hello", delivery: delivery, playback: playback(audio))
        service.yieldPreviewChunk(audioChunk(frames: 1200))
        await StudioFixtures.waitUntil { previewer.playingVoice != nil }

        previewer.toggle(voice: "af_bella", sentence: "Hello", delivery: delivery, playback: playback(audio))
        await StudioFixtures.waitUntil { service.previewStreamCancelled }

        XCTAssertTrue(service.previewStreamCancelled)
        XCTAssertNil(previewer.playingVoice)
        XCTAssertNil(previewer.loadingVoice)
        XCTAssertFalse(audio.isPlaying)
    }

    func test_speechStartingStopsAStreamedPreview() async {
        let service = StudioFakePodcastService()
        let audio = makeAudio()
        let interrupts = SpeechInterruptSignal()
        let previewer = StudioVoicePreviewer(service: service)

        previewer.play(voice: "af_bella", sentence: "Hello", delivery: delivery, playback: playback(audio, interrupts: interrupts))
        service.yieldPreviewChunk(audioChunk(frames: 1200))
        await StudioFixtures.waitUntil { previewer.playingVoice != nil }

        interrupts.fire()
        await StudioFixtures.waitUntil { service.previewStreamCancelled }

        XCTAssertNil(previewer.playingVoice)
        XCTAssertFalse(audio.isPlaying)
    }

    func test_aStreamFailingMidPlaybackSurfacesTheErrorAndStops() async {
        let service = StudioFakePodcastService()
        let audio = makeAudio()
        let previewer = StudioVoicePreviewer(service: service)

        previewer.play(voice: "af_bella", sentence: "Hello", delivery: delivery, playback: playback(audio))
        service.yieldPreviewChunk(audioChunk(frames: 1200))
        await StudioFixtures.waitUntil { previewer.playingVoice != nil }

        service.failPreviewStream(PodcastServiceError.rejected("Voice is unavailable."))
        await StudioFixtures.waitUntil { previewer.errorMessage != nil }

        XCTAssertEqual(previewer.errorMessage, "Voice is unavailable.")
        XCTAssertNil(previewer.playingVoice)
        XCTAssertFalse(audio.isPlaying)
    }

    func test_aStreamThatEndsWithoutAudibleOutputReportsAPlaybackError() async {
        let service = StudioFakePodcastService()
        let audio = makeAudio()
        let previewer = StudioVoicePreviewer(service: service)

        previewer.play(voice: "af_bella", sentence: "Hello", delivery: delivery, playback: playback(audio))
        service.finishPreviewStream()
        await StudioFixtures.waitUntil { previewer.errorMessage != nil }

        XCTAssertEqual(previewer.errorMessage, "Voqora couldn't play this voice preview.")
        XCTAssertNil(previewer.playingVoice)
        XCTAssertNil(previewer.loadingVoice)
    }
}
