import Foundation

extension DashboardViewModel: DictationSpeechPausing {
    func pauseSpeechForDictation() {
        silenceSpeech(for: "dictation")
    }

    func silenceSpeech(for reason: String) {
        if status == .thinking || audiobookVM?.isPreparingPlayback == true {
            VoqoraLog.info("DashboardViewModel", "Stopping pending speech", ["reason": reason])
            stopPlayback()
        } else if audio.isPlaying {
            VoqoraLog.info("DashboardViewModel", "Pausing speech", ["reason": reason])
            togglePlayback()
        }
    }
}
