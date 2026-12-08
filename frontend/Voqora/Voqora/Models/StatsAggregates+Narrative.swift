import Foundation

struct StatsNarrativeLine: Identifiable, Equatable {
    let product: StatsProduct?
    let text: String

    var id: String {
        product?.rawValue ?? text
    }
}

extension StatsAggregates {
    func narrative(voiceName: (String) -> String, weekdayName: (Int) -> String) -> String {
        narrativeLines(voiceName: voiceName, weekdayName: weekdayName).map(\.text).joined(separator: " ")
    }

    func narrativeLines(voiceName: (String) -> String, weekdayName: (Int) -> String) -> [StatsNarrativeLine] {
        let phrase = range.narrativeLead
        guard current.hasActivity else {
            let when = range == .all ? "Nothing has been recorded yet." : "Nothing was recorded in \(range.phrase)."
            return [StatsNarrativeLine(product: nil, text: "\(when) Read some text aloud, dictate a note, or start an audiobook and this summary fills itself in.")]
        }
        var lines: [StatsNarrativeLine] = []
        let activeNoun = current.activeDays == 1 ? "day" : "days"
        let total = range.bucket == .day ? " of \(dayCount)" : ""
        lines.append(StatsNarrativeLine(product: nil, text: "\(phrase) you were active on \(current.activeDays)\(total) \(activeNoun)."))
        if let line = readAloudLine(voiceName: voiceName) {
            lines.append(line)
        }
        if let line = dictationLine() {
            lines.append(line)
        }
        if let line = audiobooksLine() {
            lines.append(line)
        }
        if let line = podcastsLine() {
            lines.append(line)
        }
        if let line = aiLine() {
            lines.append(line)
        }
        if let line = closingLine(weekdayName: weekdayName) {
            lines.append(line)
        }
        return lines
    }

    private func readAloudLine(voiceName: (String) -> String) -> StatsNarrativeLine? {
        guard current.speechCount > 0 else { return nil }
        let reads = current.speechCount
        var sentences: [String] = []
        if current.speechSeconds >= 1 {
            sentences.append("You read aloud for \(Self.spokenDuration(current.speechSeconds)) across \(reads) \(reads == 1 ? "selection" : "selections").")
        } else {
            sentences.append("You read \(reads) \(reads == 1 ? "selection" : "selections") aloud.")
        }
        if let voice = current.voices.max(by: { ($0.value.uses, $1.key) < ($1.value.uses, $0.key) }) {
            let uses = voice.value.uses
            sentences.append("\(voiceName(voice.key)) was your most-used voice across \(uses) \(uses == 1 ? "read" : "reads").")
        }
        sentences.append(contentsOf: comparisonSentence("Read aloud time", \.speechSeconds))
        return StatsNarrativeLine(product: .readAloud, text: sentences.joined(separator: " "))
    }

    private func dictationLine() -> StatsNarrativeLine? {
        guard current.dictation.sessions > 0 else { return nil }
        var text = "You dictated \(current.dictation.words.formatted()) words in \(current.dictation.sessions) \(current.dictation.sessions == 1 ? "session" : "sessions")"
        if let wpm = current.dictation.wordsPerMinute {
            text += " at about \(Int(wpm.rounded())) words per minute"
        }
        if current.dictationSavedSeconds >= 60 {
            text += ", which saved roughly \(Self.spokenDuration(current.dictationSavedSeconds)) of typing"
        }
        return StatsNarrativeLine(product: .dictation, text: text + ".")
    }

    private func audiobooksLine() -> StatsNarrativeLine? {
        let books = current.creation.booksGenerated
        let listened = current.listeningSeconds >= 1
        guard listened || books > 0 else { return nil }
        var parts: [String] = []
        if listened {
            parts.append("listened to audiobooks for \(Self.spokenDuration(current.listeningSeconds))")
        }
        if books > 0 {
            parts.append("generated \(books) \(books == 1 ? "audiobook" : "audiobooks") (\(Self.spokenDuration(current.creation.bookAudioSeconds)) of audio)")
        }
        let comparison = listened ? comparisonSentence("Audiobook listening", \.listeningSeconds) : []
        return StatsNarrativeLine(product: .audiobooks, text: (["You \(parts.joined(separator: " and "))."] + comparison).joined(separator: " "))
    }

    private func podcastsLine() -> StatsNarrativeLine? {
        let renders = current.creation.podcastRenders
        let scripts = current.creation.podcastScripts
        guard renders > 0 || scripts > 0 else { return nil }
        var parts: [String] = []
        if renders > 0 {
            parts.append("rendered \(renders) podcast \(renders == 1 ? "episode" : "episodes")")
        }
        if scripts > 0 {
            parts.append("wrote \(scripts) \(scripts == 1 ? "script" : "scripts")")
        }
        return StatsNarrativeLine(product: .podcasts, text: "You \(parts.joined(separator: " and ")).")
    }

    private func aiLine() -> StatsNarrativeLine? {
        let helped = current.ai.totalRequests - current.ai.totalFailures
        guard helped > 0 else { return nil }
        var text = "AI helped \(helped) \(helped == 1 ? "time" : "times")"
        if let rate = current.aiSuccessRate {
            text += " with a \(Int((rate * 100).rounded())) percent success rate"
        }
        return StatsNarrativeLine(product: .ai, text: text + ".")
    }

    private func closingLine(weekdayName: (Int) -> String) -> StatsNarrativeLine? {
        var sentences: [String] = []
        if let hour = peakHour, let day = peakWeekday {
            sentences.append("You are busiest around \(Self.hourName(hour)) and on \(weekdayName(day))s.")
        }
        return sentences.isEmpty ? nil : StatsNarrativeLine(product: nil, text: sentences.joined(separator: " "))
    }

    private func comparisonSentence(_ subject: String, _ value: KeyPath<PeriodAggregate, Double>) -> [String] {
        guard let comparison = change({ $0[keyPath: value] }), let label = range.comparisonLabel else { return [] }
        let percent = Int((abs(comparison) * 100).rounded())
        return [percent == 0 ? "\(subject) is steady \(label)." : "\(subject) is \(comparison > 0 ? "up" : "down") \(percent) percent \(label)."]
    }

    static func streaks(days: [Date: DayUsage], now: Date, calendar: Calendar) -> (current: Int, longest: Int) {
        let active = Set(days.filter(\.value.isActive).keys)
        guard !active.isEmpty else { return (0, 0) }
        var longest = 0
        var run = 0
        var previous: Date?
        for date in active.sorted() {
            if let previous, calendar.date(byAdding: .day, value: 1, to: previous) == date {
                run += 1
            } else {
                run = 1
            }
            longest = max(longest, run)
            previous = date
        }
        var current = 0
        var cursor = calendar.startOfDay(for: now)
        if !active.contains(cursor) {
            cursor = calendar.shifting(cursor, .day, -1)
        }
        while active.contains(cursor) {
            current += 1
            cursor = calendar.shifting(cursor, .day, -1)
        }
        return (current, longest)
    }

    static func spokenDuration(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        guard minutes >= 60 else { return "\(max(minutes, 1)) \(minutes <= 1 ? "minute" : "minutes")" }
        let hours = minutes / 60
        let rest = minutes % 60
        let hourText = "\(hours) \(hours == 1 ? "hour" : "hours")"
        return rest == 0 || hours >= 100 ? hourText : "\(hourText) \(rest) min"
    }

    static func hourName(_ hour: Int) -> String {
        let normalized = hour % 12 == 0 ? 12 : hour % 12
        return "\(normalized) \(hour < 12 ? "AM" : "PM")"
    }
}
