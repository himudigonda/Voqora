import Foundation

nonisolated struct DictationTextRules: Equatable, Sendable {
    var repairsPauseStops: Bool
    var removesDisfluencies: Bool

    static let english = DictationTextRules(repairsPauseStops: true, removesDisfluencies: true)
    static let none = DictationTextRules(repairsPauseStops: false, removesDisfluencies: false)

    static func forLocale(_ identifier: String?) -> DictationTextRules {
        let locale = identifier.map(Locale.init(identifier:)) ?? .current
        return locale.language.languageCode == .english ? .english : .none
    }

    func polished(_ text: String) -> String {
        var result = text
        if repairsPauseStops {
            result = DictationPunctuation.repaired(result)
        }
        if removesDisfluencies {
            result = DictationDisfluency.removed(result)
        }
        return result
    }
}

nonisolated enum DictationPunctuation {
    static func isPauseArtifact(headWord: String, mark: Character, tailWord: String?) -> Bool {
        let head = headWord.lowercased()
        if danglingHeads.contains(head) {
            return true
        }
        guard mark == ".", let tail = tailWord?.lowercased() else { return false }
        if bindingTails.contains(tail) {
            return true
        }
        return incompleteHeads.contains(head) && leaningTails.contains(tail)
    }

    static func headSuggestsContinuation(_ word: String) -> Bool {
        let lowered = word.lowercased()
        return danglingHeads.contains(lowered) || incompleteHeads.contains(lowered)
    }

    static func continuing(_ tail: String) -> String {
        let firstWord = tail.prefix { $0.isLetter || $0 == "'" }
        guard let initial = firstWord.first, initial.isUppercase,
              firstWord.dropFirst().allSatisfy(\.isLowercase),
              everydayWords.contains(firstWord.lowercased())
        else { return tail }
        return initial.lowercased() + tail.dropFirst()
    }

    static func repaired(_ text: String) -> String {
        let source = text as NSString
        guard let boundary else { return text }
        let matches = boundary.matches(in: text, range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return text }
        let output = NSMutableString(string: text)
        for match in matches.reversed() {
            let head = source.substring(with: match.range(at: 1))
            let markRange = match.range(at: 2)
            let mark = Character(source.substring(with: markRange))
            let tailRange = match.range(at: 3)
            let tail = source.substring(with: tailRange)
            guard isPauseArtifact(headWord: head, mark: mark, tailWord: tail) else { continue }
            output.replaceCharacters(in: tailRange, with: continuing(tail))
            output.deleteCharacters(in: markRange)
        }
        return output as String
    }

    private static let boundary = try? NSRegularExpression(pattern: "([\\p{L}']+)([.?])\\s+(?=([\\p{L}']+))")

    private static let danglingHeads: Set<String> = [
        "and", "but", "or", "nor", "because", "if", "although", "though", "unless", "until", "whether",
        "the", "a", "an", "of", "to", "for", "with", "from", "into", "onto", "than", "my", "your", "our",
        "their", "its", "which", "whose", "be", "been", "being",
    ]

    private static let incompleteHeads: Set<String> = [
        "should", "would", "could", "must", "might", "can", "will", "need", "needs", "want", "wants",
        "have", "has", "had", "get", "gets", "make", "makes", "take", "takes", "give", "gives", "think",
        "thinks", "about", "like", "just", "very", "probably",
    ]

    private static let bindingTails: Set<String> = [
        "and", "but", "or", "nor", "because", "than", "which", "whose", "whether", "of",
    ]

    private static let leaningTails: Set<String> = [
        "a", "an", "the", "by", "to", "in", "on", "at", "for", "with", "from", "into", "about", "like",
        "probably", "maybe", "just", "also", "really", "actually", "still", "even", "already", "then",
        "too", "as", "so", "more", "some", "any", "all", "that", "this", "it", "them", "me", "us",
    ]

    private static let everydayWords: Set<String> = danglingHeads
        .union(incompleteHeads)
        .union(bindingTails)
        .union(leaningTails)
        .union([
            "it's", "these", "those", "there", "they", "we", "you", "he", "she", "what", "how", "why",
            "when", "where", "who", "do", "does", "did", "not", "no", "now", "here", "his", "her", "most",
            "be", "if",
        ])
}

nonisolated enum DictationDisfluency {
    static func removed(_ text: String) -> String {
        var kept: [String] = []
        var capitalizeNext = false
        for token in text.split(separator: " ", omittingEmptySubsequences: true).map(String.init) {
            let word = token.trimmingCharacters(in: .punctuationCharacters)
            let trailing = token.reversed().prefix { $0.isPunctuation }.reversed()
            if isFiller(word) {
                if let terminal = trailing.last(where: { ".?!".contains($0) }), let last = kept.popLast() {
                    kept.append(last.trimmingCharacters(in: CharacterSet(charactersIn: ",;:")) + String(terminal))
                }
                if word.first?.isUppercase == true || kept.isEmpty {
                    capitalizeNext = true
                }
                continue
            }
            if let previous = kept.last, isStutter(previous, token) {
                continue
            }
            kept.append(capitalizeNext ? capitalized(token) : token)
            capitalizeNext = false
        }
        return kept.joined(separator: " ")
    }

    static func isFiller(_ word: String) -> Bool {
        let lowered = word.lowercased()
        guard !lowered.isEmpty else { return false }
        return filler?.firstMatch(in: lowered, range: NSRange(location: 0, length: (lowered as NSString).length)) != nil
    }

    private static func isStutter(_ previous: String, _ token: String) -> Bool {
        guard previous.last?.isLetter == true else { return false }
        let word = token.trimmingCharacters(in: .punctuationCharacters).lowercased()
        return word == previous.lowercased() && repeatableWords.contains(word)
    }

    private static func capitalized(_ token: String) -> String {
        guard let first = token.first, first.isLowercase else { return token }
        return first.uppercased() + token.dropFirst()
    }

    private static let filler = try? NSRegularExpression(pattern: "^(?:u+m+|u+h+m*|e+r+m+|h+m+|m{2,})$")

    private static let repeatableWords: Set<String> = [
        "i", "the", "a", "an", "to", "and", "of", "it", "we", "you", "in", "on", "but", "my",
    ]
}
