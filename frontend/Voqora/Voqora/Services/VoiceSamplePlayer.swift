import AVFoundation
import Combine
import Foundation

@MainActor
final class VoiceSamplePlayer: ObservableObject {
    @Published private(set) var playingVoice: String?

    private var player: AVAudioPlayer?
    private var finishObserver: SampleFinishObserver?

    var isPlaying: Bool {
        playingVoice != nil
    }

    func play(voice: String, speed: Double) {
        stop()
        guard let url = Bundle.main.url(forResource: voice, withExtension: "wav") else {
            VoqoraLog.warn("VoiceSamplePlayer", "No bundled sample", ["voice": voice])
            return
        }
        do {
            let newPlayer = try AVAudioPlayer(contentsOf: url)
            let observer = SampleFinishObserver { [weak self] id in
                Task { @MainActor in self?.finishPlayback(observerID: id) }
            }
            newPlayer.delegate = observer
            newPlayer.enableRate = true
            newPlayer.rate = Float(min(2.0, max(0.5, speed)))
            newPlayer.prepareToPlay()
            guard newPlayer.play() else { throw PlaybackDidNotStart() }
            player = newPlayer
            finishObserver = observer
            playingVoice = voice
        } catch {
            VoqoraLog.warn("VoiceSamplePlayer", "Sample playback failed", ["voice": voice])
            playingVoice = nil
        }
    }

    func stop() {
        player?.stop()
        player = nil
        finishObserver = nil
        playingVoice = nil
    }

    private func finishPlayback(observerID: UUID) {
        guard finishObserver?.id == observerID else { return }
        player = nil
        finishObserver = nil
        playingVoice = nil
    }
}

private final nonisolated class SampleFinishObserver: NSObject, AVAudioPlayerDelegate {
    let id = UUID()
    private let onFinish: @Sendable (UUID) -> Void

    init(onFinish: @escaping @Sendable (UUID) -> Void) {
        self.onFinish = onFinish
    }

    func audioPlayerDidFinishPlaying(_: AVAudioPlayer, successfully _: Bool) {
        onFinish(id)
    }
}

nonisolated struct PlaybackDidNotStart: LocalizedError {
    var errorDescription: String? {
        "Voqora couldn't start playback."
    }
}
