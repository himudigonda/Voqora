import Foundation

nonisolated struct DictationLedger: Equatable, Sendable {
    /// Strictly append-only: live insertion pastes deltas of this string into another app,
    /// so nothing already in it may ever be rewritten.
    private(set) var committed = ""
    private(set) var volatile = ""
    private(set) var uncoveredTail = ""
    private(set) var committedSegments = 0
    /// A full stop after a word that can never end a sentence ("... joined and.") is
    /// usually a pause artifact. It is held back here, outside `committed`, until the next
    /// segment shows whether it is healed away or was a real sentence end.
    private(set) var heldStop = false

    var text: String {
        Self.joined(committedWithHeldStop, pending)
    }

    private var committedWithHeldStop: String {
        heldStop ? committed + "." : committed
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
        append(trimmed)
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
        // `joined` either keeps the held stop or heals it away; both results start with
        // `committed`, so this stays append-only.
        var next = Self.joined(committedWithHeldStop, segment)
        heldStop = Self.endsWithDanglingStop(next)
        if heldStop {
            next.removeLast()
        }
        committed = next
        committedSegments += 1
    }

    private mutating func releaseHeldStop() {
        guard heldStop else { return }
        committed += "."
        heldStop = false
    }

    static func endsWithDanglingStop(_ head: String) -> Bool {
        guard head.hasSuffix("."), !head.hasSuffix(".."), !head.hasSuffix("…"),
              head.dropLast().last?.isLetter == true,
              let lastWord = head.dropLast().split(whereSeparator: { !$0.isLetter && $0 != "'" }).last
        else { return false }
        return danglingWords.contains(lastWord.lowercased())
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
        guard let last = head.last, let first = tail.first else { return head + tail }
        return needsSpace(between: last, and: first) ? head + " " + tail : head + tail
    }

    /// A pause splits speech into separately transcribed segments, and each one comes back
    /// with its own full stop and capital. When the earlier segment stops on a word that can
    /// never end a sentence ("... joined and."), the stop is an artifact of the pause, so it is
    /// dropped and the next word is lowercased if it is an everyday word (never "I" or a name).
    static func healedSeam(_ head: String, _ tail: String) -> (head: String, tail: String) {
        guard endsWithDanglingStop(head) else { return (head, tail) }
        let healedHead = String(head.dropLast())
        let firstWord = tail.prefix { $0.isLetter || $0 == "'" }
        guard let initial = firstWord.first, initial.isUppercase,
              firstWord.dropFirst().contains(where: \.isLowercase),
              continuationWords.contains(firstWord.lowercased())
        else { return (healedHead, tail) }
        return (healedHead, initial.lowercased() + tail.dropFirst())
    }

    private static let danglingWords: Set<String> = [
        "and", "but", "or", "because", "if", "although", "though", "unless", "until", "whether",
        "the", "a", "an", "of", "with", "my", "your", "our", "their", "its", "which", "than",
    ]

    private static let continuationWords: Set<String> = [
        "the", "a", "an", "and", "but", "or", "so", "if", "it", "its", "it's", "that", "this", "these", "those",
        "there", "they", "them", "we", "you", "he", "she", "what", "how", "why", "when", "where", "who", "which",
        "to", "of", "in", "on", "at", "for", "with", "from", "as", "is", "are", "was", "were", "be", "can",
        "could", "should", "would", "will", "do", "does", "did", "have", "has", "had", "not", "no", "just",
        "also", "then", "than", "because", "my", "your", "our", "their", "his", "her", "some", "any", "all",
        "more", "most", "very", "really", "maybe", "now", "here",
    ]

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
