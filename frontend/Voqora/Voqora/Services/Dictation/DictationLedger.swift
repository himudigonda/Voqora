import Foundation

nonisolated struct DictationLedger: Equatable, Sendable {
    /// Strictly append-only: live insertion pastes deltas of this string into another app,
    /// so nothing already in it may ever be rewritten.
    private(set) var committed = ""
    private(set) var volatile = ""
    private(set) var uncoveredTail = ""
    private(set) var committedSegments = 0
    private(set) var heldMark: Character?
    var rules: DictationTextRules = .english

    var heldStop: Bool {
        heldMark != nil
    }

    var text: String {
        rules.repairsPauseStops ? Self.joined(committedWithHeldStop, pending) : Self.spaced(committedWithHeldStop, pending)
    }

    private var committedWithHeldStop: String {
        heldMark.map { committed + String($0) } ?? committed
    }

    var isEmpty: Bool {
        text.isEmpty
    }

    private var pending: String {
        volatile.isEmpty ? uncoveredTail : volatile
    }

    mutating func revise(_ hypothesis: String) {
        volatile = hypothesis.trimmingCharacters(in: .whitespacesAndNewlines)
        uncoveredTail = ""
    }

    mutating func commit(_ segment: String) {
        let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        uncoveredTail = Self.uncovered(pending, by: trimmed)
        volatile = ""
        append(rules.repairsPauseStops ? DictationPunctuation.repaired(trimmed) : trimmed)
    }

    mutating func replace(with transcript: String) {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        committed = rules.repairsPauseStops ? DictationPunctuation.repaired(trimmed) : trimmed
        volatile = ""
        uncoveredTail = ""
        heldMark = nil
        committedSegments += 1
    }

    mutating func sealAfterRecognitionEnded() {
        let unfinalized = volatile
        volatile = ""
        uncoveredTail = ""
        append(unfinalized)
        releaseHeldStop()
    }

    mutating func sealAfterInterruption() {
        let heard = pending
        volatile = ""
        uncoveredTail = ""
        append(heard)
        releaseHeldStop()
    }

    private mutating func append(_ segment: String) {
        guard !segment.isEmpty else { return }
        var head = committed
        var tail = segment
        if let mark = heldMark {
            if DictationPunctuation.isPauseArtifact(headWord: Self.lastWord(of: committed), mark: mark, tailWord: Self.firstWord(of: tail)) {
                tail = DictationPunctuation.continuing(tail)
            } else {
                head.append(mark)
            }
        }
        var next = Self.spaced(head, tail)
        heldMark = rules.repairsPauseStops ? Self.holdableMark(next) : nil
        if heldMark != nil {
            next.removeLast()
        }
        committed = next
        committedSegments += 1
    }

    private mutating func releaseHeldStop() {
        guard let mark = heldMark else { return }
        committed.append(mark)
        heldMark = nil
    }

    static func holdableMark(_ head: String) -> Character? {
        guard let mark = head.last, mark == "." || mark == "?",
              !head.hasSuffix(".."), head.dropLast().last?.isLetter == true
        else { return nil }
        let word = lastWord(of: String(head.dropLast()))
        let mayContinue = mark == "."
            ? DictationPunctuation.headSuggestsContinuation(word)
            : DictationPunctuation.isPauseArtifact(headWord: word, mark: mark, tailWord: nil)
        return mayContinue ? mark : nil
    }

    static func uncovered(_ hypothesis: String, by segment: String) -> String {
        let hypothesisWords = hypothesis.split(whereSeparator: \.isWhitespace)
        let segmentWordCount = segment.split(whereSeparator: \.isWhitespace).count
        guard segmentWordCount > 0, hypothesisWords.count > segmentWordCount else { return "" }
        return hypothesisWords.dropFirst(segmentWordCount).joined(separator: " ")
    }

    static func joined(_ head: String, _ tail: String) -> String {
        guard !head.isEmpty else { return tail }
        guard !tail.isEmpty else { return head }
        let (head, tail) = healedSeam(head, tail)
        return spaced(head, tail)
    }

    static func healedSeam(_ head: String, _ tail: String) -> (head: String, tail: String) {
        guard let mark = head.last, mark == "." || mark == "?", !head.hasSuffix(".."),
              head.dropLast().last?.isLetter == true,
              DictationPunctuation.isPauseArtifact(headWord: lastWord(of: String(head.dropLast())), mark: mark, tailWord: firstWord(of: tail))
        else { return (head, tail) }
        return (String(head.dropLast()), DictationPunctuation.continuing(tail))
    }

    static func spaced(_ head: String, _ tail: String) -> String {
        guard let last = head.last, let first = tail.first else { return head + tail }
        return needsSpace(between: last, and: first) ? head + " " + tail : head + tail
    }

    private static func lastWord(of text: String) -> String {
        text.split(whereSeparator: { !$0.isLetter && $0 != "'" }).last.map(String.init) ?? ""
    }

    private static func firstWord(of text: String) -> String? {
        let word = text.prefix { $0.isLetter || $0 == "'" }
        return word.isEmpty ? nil : String(word)
    }

    private static let closingPunctuation: Set<Character> = [".", ",", "!", "?", ";", ":", ")", "]", "}", "%", "…", "。", "、", "，", "！", "？"]

    private static func needsSpace(between last: Character, and first: Character) -> Bool {
        if last.isWhitespace || first.isWhitespace || closingPunctuation.contains(first) {
            return false
        }
        return !(isUnspacedScript(last) && isUnspacedScript(first))
    }

    private static func isUnspacedScript(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3000 ... 0x30FF, 0x3400 ... 0x4DBF, 0x4E00 ... 0x9FFF, 0xF900 ... 0xFAFF, 0xFF00 ... 0xFFEF, 0x0E00 ... 0x0E7F:
                true
            default:
                false
            }
        }
    }
}
