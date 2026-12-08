import Foundation

struct PeriodAggregate: Equatable {
    var activeDays = 0
    var speechCount = 0
    var speechWords = 0
    var importedSpeechWords = 0
    var speechSeconds: Double = 0
    var listeningSeconds: Double = 0
    var exports = 0
    var documentsAdded = 0
    var speech = SpeechDetail()
    var dictation = DictationUsage()
    var creation = CreationUsage()
    var ai = AIActivity()
    var voices: [String: VoiceUsage] = [:]
    var speeds: [String: Int] = [:]
    var books: [String: Double] = [:]
    var hours = Array(repeating: 0.0, count: 24)

    mutating func add(_ day: DayUsage) {
        speechCount += day.speechCount
        speechWords += day.speechWords
        importedSpeechWords += day.importedSpeechWords
        speechSeconds += day.speechSeconds
        listeningSeconds += day.listeningSeconds
        exports += day.exports
        documentsAdded += day.documentsAdded
        speech = day.speech + speech
        dictation = day.dictation + dictation
        creation = day.creation + creation
        ai = day.ai + ai
        for (voice, usage) in day.voices {
            voices[voice, default: VoiceUsage()] += usage
        }
        for (speed, count) in day.speeds {
            speeds[speed, default: 0] += count
        }
        for (book, seconds) in day.books {
            books[book, default: 0] += seconds
        }
        for hour in 0 ..< 24 {
            hours[hour] += day.hours[hour] + day.dictation.hours[hour]
        }
        if day.isActive {
            activeDays += 1
        }
    }

    var heardSeconds: Double {
        speechSeconds + listeningSeconds
    }

    var hasActivity: Bool {
        speechCount > 0 || listeningSeconds >= 1 || documentsAdded > 0 || dictation.sessions > 0 || dictation.cancelled > 0
            || creation.booksGenerated > 0 || creation.podcastRenders > 0 || creation.podcastScripts > 0 || ai.totalRequests > 0
    }

    var readingEquivalentSeconds: Double {
        Double(speechWords) / StatsAssumptions.readingWordsPerMinute * 60
    }

    var listeningSavedSeconds: Double {
        let liveWords = max(0, speechWords - importedSpeechWords)
        return max(0, Double(liveWords) / StatsAssumptions.readingWordsPerMinute * 60 - speechSeconds)
    }

    var typingEquivalentSeconds: Double {
        Double(dictation.timedWords) / StatsAssumptions.typingWordsPerMinute * 60
    }

    var dictationSavedSeconds: Double {
        max(0, typingEquivalentSeconds - dictation.seconds)
    }

    var totalSavedSeconds: Double {
        listeningSavedSeconds + dictationSavedSeconds
    }

    var aiSuccessRate: Double? {
        let requests = ai.totalRequests
        guard requests > 0 else { return nil }
        return 1 - Double(min(ai.totalFailures, requests)) / Double(requests)
    }

    var renderSpeed: Double? {
        creation.bookRenderSeconds > 0 && creation.bookAudioSeconds > 0 ? creation.bookAudioSeconds / creation.bookRenderSeconds : nil
    }

    var tidiedShare: Double? {
        dictation.sessions > 0 ? Double(dictation.tidied) / Double(dictation.sessions) : nil
    }

    var averageSelectionWords: Int {
        speechCount > 0 ? speechWords / speechCount : 0
    }
}

struct EngineRow: Identifiable, Equatable {
    let id: String
    let usage: EngineUsage
    let share: Double

    var name: String {
        StatsLabels.engine(id)
    }

    var failureRate: Double? {
        let attempts = usage.uses + usage.failures
        return attempts > 0 ? Double(usage.failures) / Double(attempts) : nil
    }
}

struct TimelinePoint: Identifiable, Equatable {
    let date: Date
    var listeningMinutes: Double = 0
    var speechMinutes: Double = 0
    var dictationMinutes: Double = 0
    var creatingMinutes: Double = 0
    var aiRequests = 0
    var booksGenerated = 0
    var podcastRenders = 0
    var m4bExports = 0
    var dictationWords = 0
    var dictationTimedWords = 0
    var dictationSeconds: Double = 0
    var speechWords = 0
    var speechCount = 0
    var podcastScripts = 0
    var engineUses: [String: Int] = [:]

    var id: Date {
        date
    }

    var totalMinutes: Double {
        listeningMinutes + speechMinutes + dictationMinutes
    }

    var wordsPerMinute: Double? {
        dictationSeconds >= 1 && dictationTimedWords > 0 ? Double(dictationTimedWords) / (dictationSeconds / 60) : nil
    }

    mutating func add(_ day: DayUsage) {
        listeningMinutes += day.listeningSeconds / 60
        speechMinutes += day.speechSeconds / 60
        dictationMinutes += day.dictation.seconds / 60
        creatingMinutes += day.creation.bookRenderSeconds / 60
        aiRequests += day.ai.totalRequests
        booksGenerated += day.creation.booksGenerated
        podcastRenders += day.creation.podcastRenders
        m4bExports += day.creation.m4bExports
        dictationWords += day.dictation.words
        dictationTimedWords += day.dictation.timedWords
        dictationSeconds += day.dictation.seconds
        speechWords += day.speechWords
        speechCount += day.speechCount
        podcastScripts += day.creation.podcastScripts
        for (engine, usage) in day.speech.engines where usage.uses > 0 {
            engineUses[engine, default: 0] += usage.uses
        }
    }

    mutating func absorb(_ other: TimelinePoint) {
        listeningMinutes += other.listeningMinutes
        speechMinutes += other.speechMinutes
        dictationMinutes += other.dictationMinutes
        creatingMinutes += other.creatingMinutes
        aiRequests += other.aiRequests
        booksGenerated += other.booksGenerated
        podcastRenders += other.podcastRenders
        m4bExports += other.m4bExports
        dictationWords += other.dictationWords
        dictationTimedWords += other.dictationTimedWords
        dictationSeconds += other.dictationSeconds
        speechWords += other.speechWords
        speechCount += other.speechCount
        podcastScripts += other.podcastScripts
        engineUses.merge(other.engineUses, uniquingKeysWith: +)
    }
}
