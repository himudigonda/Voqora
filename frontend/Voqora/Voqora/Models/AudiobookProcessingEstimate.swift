import Foundation

nonisolated enum ProcessingTimeEstimate {
    static let mingRealTimeFactor = 1.0
    static let mingColdStartSeconds = 20.0
    static let mingNote = "Ming renders more slowly than Kokoro."

    static func seconds(forVoice voice: String, audioSeconds: Double, baselineSeconds: Double) -> Double {
        switch SpeechEngineID.engine(forVoice: voice) {
        case SpeechEngineID.ming:
            max(0, audioSeconds) * mingRealTimeFactor + mingColdStartSeconds
        default:
            baselineSeconds
        }
    }

    static func note(forVoice voice: String) -> String? {
        SpeechEngineID.isMingVoice(voice) ? mingNote : nil
    }
}
