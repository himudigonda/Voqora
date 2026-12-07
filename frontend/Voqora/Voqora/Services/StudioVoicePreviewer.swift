import AVFoundation
import Combine
import Foundation

@MainActor
struct StreamingPreviewPlayback {
    let audio: AudioService
    let speechInterrupts: SpeechInterruptSignal
    let stopSpeech: @MainActor () -> Void
}

extension StreamingPreviewPlayback {
    init(dashboard: DashboardViewModel) {
        audio = dashboard.audio
        speechInterrupts = dashboard.speechInterrupts
        stopSpeech = { dashboard.stopPlayback() }
    }
}

@MainActor
final class StudioVoicePreviewer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var playingVoice: String?
    @Published private(set) var loadingVoice: String?
    @Published private(set) var errorMessage: String?

    private let service: PodcastServing
    private let mingSamples: MingVoiceServing?
    private let makePlayer: (Data) throws -> AVAudioPlayer
    private var player: AVAudioPlayer?
    private var loadTask: Task<Void, Never>?
    private var streamTask: Task<Void, Never>?
    private var streamingAudio: AudioService?
    private var playbackCompletion: AnyCancellable?
    private var observesSpeechInterrupts = false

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

    func toggle(
        voice: String,
        sentence: String,
        delivery: VoicePreviewDelivery? = nil,
        playback: StreamingPreviewPlayback? = nil
    ) {
        if playingVoice == voice || loadingVoice == voice {
            stop()
            return
        }
        play(voice: voice, sentence: sentence, delivery: delivery, playback: playback)
    }

    func play(
        voice: String,
        sentence: String,
        delivery: VoicePreviewDelivery? = nil,
        playback: StreamingPreviewPlayback? = nil
    ) {
        stop()
        errorMessage = nil
        guard !voice.isEmpty else { return }
        claimSpeech(playback)
        let standard = delivery?.isStandard ?? true
        if standard, StudioVoiceCatalog.isBundledSample(voice), let url = Bundle.main.url(forResource: voice, withExtension: "wav") {
            start(voice: voice) { try self.makePlayer(Data(contentsOf: url)) }
            return
        }
        if let playback, !(standard && SpeechEngineID.isMingVoice(voice) && mingSamples != nil) {
            streamPreview(voice: voice, sentence: sentence, delivery: delivery, playback: playback)
            return
        }
        let fetch: () async throws -> Data = if standard, SpeechEngineID.isMingVoice(voice), let mingSamples {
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
        tearDownStream()
        loadingVoice = nil
        player?.stop()
        player = nil
        playingVoice = nil
    }

    private func claimSpeech(_ playback: StreamingPreviewPlayback?) {
        guard let playback else { return }
        if !observesSpeechInterrupts {
            observesSpeechInterrupts = true
            playback.speechInterrupts.observe { [weak self] in self?.stop() }
        }
        playback.stopSpeech()
    }

    private func streamPreview(
        voice: String,
        sentence: String,
        delivery: VoicePreviewDelivery?,
        playback: StreamingPreviewPlayback
    ) {
        let audio = playback.audio
        audio.prepareForStream()
        streamingAudio = audio
        loadingVoice = voice
        playbackCompletion = audio.$playbackCompleted
            .filter(\.self)
            .sink { [weak self] _ in self?.finishStreamedPlayback() }
        let chunks = service.streamPreview(text: sentence, voice: voice, delivery: delivery)
        streamTask = Task { [weak self] in
            guard let self else { return }
            do {
                for try await chunk in chunks {
                    guard !Task.isCancelled, streamingAudio === audio else { return }
                    audio.playChunk(chunk, volume: audio.volume)
                    if loadingVoice == voice {
                        loadingVoice = nil
                        playingVoice = voice
                    }
                }
                guard !Task.isCancelled, streamingAudio === audio else { return }
                audio.finishStream()
                guard streamingAudio === audio, !audio.isPlaying, !audio.playbackCompleted else { return }
                failStreamedPlayback()
            } catch {
                guard !Task.isCancelled, streamingAudio === audio else { return }
                loadingVoice = nil
                VoqoraLog.warn("StudioVoicePreviewer", "Voice preview failed", ["failureCode": PodcastServiceError.logLabel(for: error)])
                tearDownStream()
                playingVoice = nil
                errorMessage = error.localizedDescription
            }
        }
    }

    private func finishStreamedPlayback() {
        playbackCompletion = nil
        streamingAudio = nil
        playingVoice = nil
    }

    private func failStreamedPlayback() {
        VoqoraLog.warn("StudioVoicePreviewer", "Preview playback failed", ["failureCode": "studio_preview_playback_failed"])
        tearDownStream()
        loadingVoice = nil
        playingVoice = nil
        errorMessage = "Voqora couldn't play this voice preview."
    }

    private func tearDownStream() {
        streamTask?.cancel()
        streamTask = nil
        playbackCompletion = nil
        streamingAudio?.stop()
        streamingAudio = nil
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
