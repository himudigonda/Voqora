import AVFoundation
import Foundation
@testable import Voqora
import XCTest

private final class SilentPlayer: AVAudioPlayer {
    override func play() -> Bool {
        false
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
        let previewer = StudioVoicePreviewer(service: service)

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
