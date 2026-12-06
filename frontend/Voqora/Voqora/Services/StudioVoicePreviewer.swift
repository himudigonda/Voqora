import AVFoundation
import Combine
import Foundation

final class StudioVoicePreviewer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var playingVoice: String?
    @Published private(set) var loadingVoice: String?
    @Published private(set) var errorMessage: String?

    private let service: PodcastServing
    private let mingSamples: MingVoiceServing?
    private let makePlayer: (Data) throws -> AVAudioPlayer
    private var player: AVAudioPlayer?
    private var loadTask: Task<Void, Never>?

    init(
        service: PodcastServing,
        mingSamples: MingVoiceServing? = nil,
        makePlayer: @escaping (Data) throws -> AVAudioPlayer = { try AVAudioPlayer(data: $0) }
    ) {
        self.service = service
        self.mingSamples = mingSamples
        self.makePlayer = makePlayer
        super.init()
    }

    func toggle(voice: String, sentence: String, delivery: VoicePreviewDelivery? = nil) {
        if playingVoice == voice || loadingVoice == voice {
            stop()
            return
        }
        play(voice: voice, sentence: sentence, delivery: delivery)
    }

    func play(voice: String, sentence: String, delivery: VoicePreviewDelivery? = nil) {
        stop()
        errorMessage = nil
        guard !voice.isEmpty else { return }
        if delivery?.isStandard ?? true, StudioVoiceCatalog.isBundledSample(voice), let url = Bundle.main.url(forResource: voice, withExtension: "wav") {
            start(voice: voice) { try AVAudioPlayer(contentsOf: url) }
            return
        }
        let fetch: () async throws -> Data = if delivery?.isStandard ?? true, SpeechEngineID.isMingVoice(voice), let mingSamples {
            { try await mingSamples.sample(id: voice) }
        } else {
            { [service] in try await service.previewAudio(text: sentence, voice: voice, delivery: delivery) }
        }
        loadingVoice = voice
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let data = try await fetch()
                guard !Task.isCancelled, loadingVoice == voice else { return }
                loadingVoice = nil
                start(voice: voice) { try self.makePlayer(data) }
            } catch is CancellationError {
                return
            } catch {
                guard loadingVoice == voice else { return }
                loadingVoice = nil
                VoqoraLog.warn("StudioVoicePreviewer", "Voice preview failed", ["failureCode": PodcastServiceError.logLabel(for: error)])
                errorMessage = error.localizedDescription
            }
        }
    }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        loadingVoice = nil
        player?.stop()
        player = nil
        playingVoice = nil
    }

    private func start(voice: String, makePlayer: () throws -> AVAudioPlayer) {
        do {
            let newPlayer = try makePlayer()
            newPlayer.delegate = self
            newPlayer.prepareToPlay()
            guard newPlayer.play() else { throw PlaybackDidNotStart() }
            player = newPlayer
            playingVoice = voice
        } catch {
            VoqoraLog.warn("StudioVoicePreviewer", "Preview playback failed", ["failureCode": "studio_preview_playback_failed"])
            errorMessage = "Voqora couldn't play this voice preview."
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ finished: AVAudioPlayer, successfully _: Bool) {
        let finishedID = ObjectIdentifier(finished)
        Task { @MainActor in
            guard let player = self.player, ObjectIdentifier(player) == finishedID else { return }
            self.player = nil
            self.playingVoice = nil
        }
    }
}
