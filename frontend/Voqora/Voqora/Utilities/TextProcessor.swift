import Foundation

enum TextProcessor {
    struct Options {
        var cleanURLs: Bool
        var cleanHandles: Bool
        var fixLigatures: Bool
        var expandAbbr: Bool
        var expandNumbers: Bool = false
        var stripMarkdown: Bool = true
    }

    static func sanitize(_ text: String, options: Options) -> String {
        var result = text

        if options.stripMarkdown {
            result = stripMarkdownSyntax(result)
        }

        result = result.replacingOccurrences(of: "([a-zA-Z])- [\\r\\n]+([a-zA-Z])", with: "$1$2", options: .regularExpression)
        result = result.replacingOccurrences(of: "([a-zA-Z])-\\s+[\\r\\n]+([a-zA-Z])", with: "$1$2", options: .regularExpression)

        if options.fixLigatures {
            result = result.replacingOccurrences(of: "f i", with: "fi")
            result = result.replacingOccurrences(of: "f l", with: "fl")
            result = result.replacingOccurrences(of: "f f", with: "ff")
            result = result.replacingOccurrences(of: "n t", with: "nt")
            result = result.replacingOccurrences(of: "f j", with: "fj")
        }

        if options.cleanURLs {
            let regex = try? NSRegularExpression(pattern: "https?://\\S+", options: .caseInsensitive)
            result = regex?.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "link") ?? result
        }

        if options.cleanHandles {
            result = result.replacingOccurrences(of: "@\\w+", with: "", options: .regularExpression)
        }

        if options.expandAbbr {
            let abbr = [
                "e.g.": "for example",
                "i.e.": "that is",
                "etc.": "etcetera",
                "vs.": "versus",
                "st.": "street",
                "apt.": "apartment",
                "fig.": "figure",
                "figs.": "figures",
                "vol.": "volume",
                "no.": "number",
                "sec.": "section",
                "eq.": "equation",
                "eqs.": "equations",
                "ref.": "reference",
                "refs.": "references",
                "ch.": "chapter",
                "pp.": "pages",
                "p.": "page",
            ]
            for (k, v) in abbr {
                let escapedKey = k.replacingOccurrences(of: ".", with: "\\.")
                let pattern = "\\b\(escapedKey)"

                if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                    result = regex.stringByReplacingMatches(
                        in: result,
                        range: NSRange(result.startIndex..., in: result),
                        withTemplate: v
                    )
                }
            }
        }

        if options.expandNumbers {
            result = normalizeNumbers(result)
        }

        let symbols = ["\u{FFFC}", "￼", "•", "●", "▪", "◦", "‣", "⁃", "□", "▪"]
        for s in symbols {
            result = result.replacingOccurrences(of: s, with: "")
        }

        result = result.replacingOccurrences(of: "(\\n\\s*){2,}", with: "\n", options: .regularExpression)

        let cleaned = result.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        return cleaned.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripMarkdownSyntax(_ text: String) -> String {
        var result = text

        func replace(_ pattern: String, with template: String, in s: String) -> String {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else { return s }
            return regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
        }

        result = replace("```[a-zA-Z0-9]*\\n?", with: "", in: result)

        result = replace("!?\\[([^\\]]*)\\]\\([^\\)]*\\)", with: "$1", in: result)

        result = replace("^#{1,6}\\s*", with: "", in: result)

        result = replace("^>\\s?", with: "", in: result)

        result = replace("^(-{3,}|\\*{3,}|_{3,})\\s*$", with: "", in: result)

        result = replace("</?[A-Za-z][A-Za-z0-9-]*(?:\\s[^<>\\n]*)?/?>", with: "", in: result)

        result = replace("^\\s*[-*+]\\s+", with: "", in: result)

        result = replace("^\\s*\\d+[.)]\\s+", with: "", in: result)

        result = replace("^\\[[ xX]\\]\\s*", with: "", in: result)

        result = replace("^={2,}\\s*$", with: "", in: result)

        result = replace("^\\s*\\|?[\\s:|-]*\\|[\\s:|-]*$", with: "", in: result)
        result = result.replacingOccurrences(of: "|", with: " ")

        result = replace("(\\*\\*\\*|___)(.+?)\\1", with: "$2", in: result)
        result = replace("(\\*\\*|__)(.+?)\\1", with: "$2", in: result)
        result = replace("(?<![\\*\\w])\\*(?!\\s)([^\\*\\n]+?)(?<!\\s)\\*(?![\\*\\w])", with: "$1", in: result)
        result = replace("(?<![\\w_])_(?!\\s)([^_\\n]+?)(?<!\\s)_(?![\\w_])", with: "$1", in: result)
        result = replace("~~(.+?)~~", with: "$1", in: result)

        result = replace("`([^`]*)`", with: "$1", in: result)
        result = result.replacingOccurrences(of: "`", with: "")

        return result
    }

    private static let spellOutFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .spellOut
        f.locale = Locale(identifier: "en_US")
        return f
    }()

    private static func words(_ n: Int) -> String {
        spellOutFormatter.string(from: NSNumber(value: n)) ?? String(n)
    }

    private static let digitWords = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]

    /// "253" -> "two hundred fifty-three"; huge digit runs fall back to digit-by-digit.
    private static func wordsFromDigits(_ digits: String) -> String {
        if digits.count <= 15, let n = Int(digits) {
            return words(n)
        }
        return digits.compactMap { $0.wholeNumberValue.map { digitWords[$0] } }.joined(separator: " ")
    }

    private static func ordinalWords(_ n: Int) -> String {
        let irregular = ["one": "first", "two": "second", "three": "third", "five": "fifth",
                         "eight": "eighth", "nine": "ninth", "twelve": "twelfth"]
        let base = words(n)
        // Only the last word (after a space or hyphen) takes the ordinal form.
        let idx = base.lastIndex(where: { $0 == " " || $0 == "-" }).map { base.index(after: $0) } ?? base.startIndex
        let head = String(base[..<idx])
        var last = String(base[idx...])
        if let irr = irregular[last] {
            last = irr
        } else if last.hasSuffix("y") {
            last = String(last.dropLast()) + "ieth"
        } else {
            last += "th"
        }
        return head + last
    }

    /// 1100...2099 read as a year ("nineteen ninety-nine", "twenty twenty-four").
    private static func yearWords(_ y: Int) -> String? {
        guard (1100 ... 2099).contains(y) else { return nil }
        let hi = y / 100, lo = y % 100
        if y >= 2000, y <= 2009 {
            return words(y)
        }
        if lo == 0 {
            return "\(words(hi)) hundred"
        }
        let loWords = lo < 10 ? "oh \(words(lo))" : words(lo)
        return "\(words(hi)) \(loWords)"
    }

    private static func decimalWords(_ frac: String) -> String {
        frac.compactMap { $0.wholeNumberValue.map { digitWords[$0] } }.joined(separator: " ")
    }

    private static let numberRegex = try? NSRegularExpression(
        pattern: "(?<![\\w.,$/:]|\\d{3}-)(?:(?<![\\w-])(-))?(\\$)?(\\d{1,3}(?:,\\d{3})+|\\d+)(?:\\.(\\d+))?"
            + "(?:(%)|(st|nd|rd|th)(?![A-Za-z])|\\s?(thousand|million|billion|trillion|[kKmMbB])(?![A-Za-z0-9]))?"
            + "(?![\\d]|[.,]\\d|:\\d|/\\d|-\\d{4}(?!\\d))",
        options: []
    )

    private static let magnitude: [String: String] = [
        "k": "thousand", "m": "million", "b": "billion", "thousand": "thousand",
        "million": "million", "billion": "billion", "trillion": "trillion",
    ]

    private static func normalizeNumbers(_ text: String) -> String {
        // Version strings like 1.2.3 stay with their own rule.
        var result = text
        if let regex = try? NSRegularExpression(pattern: "\\bv?(\\d+(?:\\.\\d+){2,})\\b") {
            for match in regex.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed() {
                guard let range = Range(match.range, in: result) else { continue }
                let raw = String(result[range]).trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                let spoken = raw.split(separator: ".").map { wordsFromDigits(String($0)) }.joined(separator: " point ")
                result.replaceSubrange(range, with: spoken)
            }
        }
        guard let regex = numberRegex else { return result }
        let ns = result as NSString
        for match in regex.matches(in: result, range: NSRange(location: 0, length: ns.length)).reversed() {
            func group(_ i: Int) -> String? {
                let r = match.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            guard let intPart = group(3)?.replacingOccurrences(of: ",", with: "") else { continue }
            let negative = group(1) != nil
            let isMoney = group(2) != nil
            let frac = group(4)
            let isPercent = group(5) != nil
            let ordinalSuffix = group(6)
            let mag = group(7).flatMap { magnitude[$0.lowercased()] }

            var spoken: String
            if isMoney {
                if let mag {
                    var amount = wordsFromDigits(intPart)
                    if let frac {
                        amount += " point " + decimalWords(frac)
                    }
                    spoken = "\(amount) \(mag) dollars"
                } else {
                    let dollars = Int(intPart) ?? 0
                    let cents = frac.flatMap { Int(($0 + "0").prefix(2)) } ?? 0
                    let centsText = cents > 0 ? "\(words(cents)) cent\(cents == 1 ? "" : "s")" : ""
                    if dollars == 0, cents > 0 {
                        spoken = centsText
                    } else {
                        spoken = "\(wordsFromDigits(intPart)) dollar\(dollars == 1 ? "" : "s")"
                        if cents > 0 {
                            spoken += " and " + centsText
                        }
                    }
                }
            } else if ordinalSuffix != nil, frac == nil, let n = Int(intPart) {
                spoken = ordinalWords(n)
            } else {
                let hadComma = group(3)?.contains(",") ?? false
                if frac == nil, !hadComma, !isPercent, mag == nil, intPart.count == 4,
                   let y = Int(intPart), let yw = yearWords(y)
                {
                    spoken = yw
                } else {
                    spoken = wordsFromDigits(intPart)
                    if let frac {
                        spoken += " point " + decimalWords(frac)
                    }
                    if let mag {
                        spoken += " " + mag
                    }
                    if isPercent {
                        spoken += " percent"
                    }
                }
            }
            if negative {
                spoken = "minus " + spoken
            }
            result = (result as NSString).replacingCharacters(in: match.range, with: spoken)
        }
        return result
    }
}
