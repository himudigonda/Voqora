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
