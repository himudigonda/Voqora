import CoreGraphics
import Foundation
@testable import Voqora
import XCTest

private struct TextStressRNG {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state >> 33
    }

    mutating func below(_ bound: Int) -> Int {
        Int(next() % UInt64(bound))
    }

    mutating func chance(_ percent: Int) -> Bool {
        below(100) < percent
    }

    mutating func unit() -> Double {
        Double(next() % 1_000_000) / 1_000_000
    }

    mutating func pick<T>(_ items: [T]) -> T {
        items[below(items.count)]
    }
}

private enum TextStressCorpus {
    static let letters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
    static let unicodeWords = [
        "café", "naïve", "Straße", "Ångström", "éf", "αβγδ", "привет", "漢字中文", "こんにちは",
        "مرحبا", "שלום", "नमस्ते", "ประเทศไทย", "e\u{301}", "x\u{200D}y", "Ωmega", "bœuf", "ÇA",
    ]
    static let emojiWords = ["👨‍👩‍👧", "🇺🇸", "👍🏽", "😀", "👩‍👩‍👧‍👦"]
    static let reservedWords: Set<String> = [
        "e", "g", "i", "f", "p", "etc", "vs", "st", "apt", "fig", "figs", "vol", "no", "sec",
        "eq", "eqs", "ref", "refs", "ch", "pp",
    ]
    static let punctuation = [".", ",", "!", "?", ";", ":", "'", "\"", ")"]
    static let proseSeparators = [
        " ", " ", "  ", "\n", "\n\n", "\t", "\r\n", " • ", "•", "▪", "\u{FFFC}", "\u{0}",
        "\u{1}", "\u{7F}", "\u{B}", "\u{2028}", "\u{A0}",
    ]
    static let chunkSeparators = [" ", " ", " ", " ", ", ", ". ", "! ", "? ", "; ", "\n", "\n\n"]
    static let noisyPieces = [
        "**", "__", "*", "_", "`", "```", "~~", "# ", "## ", "> ", "- ", "* ", "+ ", "1. ", "2) ",
        "[ ] ", "[x] ", "---", "***", "===", "|", "| a | b |", "\n", "\n\n", "\r\n", "\t", "  ",
        "•", "▪", "□", "\u{FFFC}", "\u{0}", "\u{1B}", "\u{7F}", "\u{B}", "\u{2028}", "\u{A0}",
        "\u{200B}", "\u{200D}", "\u{301}", "\u{202E}", "\u{200F}", "👨‍👩‍👧", "🇺🇸", "👍🏽", "😀",
        "漢字", "مرحبا", "e.g.", "i.e.", "etc.", "vs.", "p.", "pp.", "No.", "st.", "Dr.",
        "https://example.com/a?b=c", "HTTP://X.org/p", "http://", "www.x.com", "@john", "@a_b",
        "@@x", "user@mail.com", "3", "42", "1,234", "$5.50", "12%", "3rd", "1999", "2024",
        "1.2.3", "-7", "2.5k", "1.5 million", "v1.2.3", "10:30", "1/2", "0", "00",
        "999999999999999999999", "21st", "3-4", "[link](http://a.b)", "![img](x)", "<b>", "</i>",
        "<br/>", "<", ">", "a<b", "snake_case_name", "*emph*", "**bold**", "_it_", "`code`", "f",
        "f ile", "fi", "ff", "if", "Hello", "world", "x", "é", "naïve", "Ωmega", "‘quoted’",
        "“curly”", "…", "?!", "-", "--", "—", "é.", "5 m", "5 B", "$1 million",
    ]
    static let ocrPieces = [
        "Hello", "world", "漢字", "こんにちは", "😀", "👨‍👩‍👧", "e\u{301}", "naïve", "1,234", "3.14",
        "(note)", "?", "!", ".", ":", ";", "'", "\"", "\u{A0}", "\t", "  ", " ", "\n", "\u{2028}",
        "ß", "ñ", "Ω",
    ]
    static let libraryPieces = [
        "Chapter", "one", "/", "\\", ":", "*", "?", "\"", "<", ">", "|", "\u{0}", "\u{7}", "\t", " ",
        "...", "漢字", "👍🏽", "🇺🇸", "naïve", "e\u{301}", "\u{200B}", "\u{202E}", "The end.",
    ]
    static let inboxPieces = [
        "http://", "https://", "HTTPS://", "ftp://", "mailto:", "javascript:", "example.com", "www.",
        "news.example.org", "user:pass@", "@", ":8080", ":80", ":443", "/path", "/a b", "?q=1&r=%20",
        "#frag", " ", "\n", "\t", "é", "bücher.de", "[::1]", "%41", "\u{0}", "...", ")", "(",
        "localhost", "192.168.0.1", "a.b", "xn--", "\u{200B}", "a",
        "example.com:8080", "www.example.com:8080/x", "bücher.de/ü",
    ]

    static func word(_ rng: inout TextStressRNG) -> String {
        while true {
            let candidate: String
            if rng.chance(15) {
                candidate = rng.pick(unicodeWords)
            } else {
                var letterRun = ""
                for _ in 0 ..< 1 + rng.below(12) {
                    letterRun.append(rng.pick(letters))
                }
                candidate = letterRun
            }
            if !reservedWords.contains(candidate.lowercased()) {
                return candidate
            }
        }
    }

    static func prose(_ rng: inout TextStressRNG, words count: Int) -> (text: String, tokens: [String]) {
        var text = ""
        var tokens: [String] = []
        for index in 0 ..< count {
            var token = word(&rng)
            if rng.chance(30) {
                token += rng.pick(punctuation)
            }
            tokens.append(token)
            text += token
            if index + 1 < count {
                text += rng.pick(proseSeparators)
            }
        }
        return (text, tokens)
    }

    static func noisy(_ rng: inout TextStressRNG, pieces count: Int) -> String {
        var text = ""
        for _ in 0 ..< count {
            let piece = rng.chance(40) ? word(&rng) : rng.pick(noisyPieces)
            text += piece
            if rng.chance(30) {
                text += " "
            }
        }
        return text
    }

    static func chunkable(_ rng: inout TextStressRNG, words count: Int) -> String {
        var text = ""
        for index in 0 ..< count {
            text += rng.chance(10) ? rng.pick(emojiWords) : word(&rng)
            if index + 1 < count {
                text += rng.pick(chunkSeparators)
            }
        }
        return text
    }

    static func options(_ mask: Int) -> TextProcessor.Options {
        TextProcessor.Options(
            cleanURLs: (mask & 1) != 0,
            cleanHandles: (mask & 2) != 0,
            fixLigatures: (mask & 4) != 0,
            expandAbbr: (mask & 8) != 0,
            expandNumbers: (mask & 16) != 0,
            stripMarkdown: (mask & 32) != 0
        )
    }
}

final class TextPipelineStressTests: XCTestCase {
    private func tokens(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private func hasControlScalar(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    private func sanitizeProblems(_ output: String, mask: Int) -> [String] {
        var problems: [String] = []
        if hasControlScalar(output) {
            problems.append("control scalar")
        }
        if output != output.trimmingCharacters(in: .whitespacesAndNewlines) {
            problems.append("edge whitespace")
        }
        if output.contains("  ") {
            problems.append("double space")
        }
        if (mask & 1) != 0, output.range(of: "https?://\\S", options: [.regularExpression, .caseInsensitive]) != nil {
            problems.append("url survived cleanURLs")
        }
        if (mask & 2) != 0, (mask & 16) == 0, output.range(of: "@\\w", options: .regularExpression) != nil {
            problems.append("handle survived cleanHandles")
        }
        return problems
    }

    func test_sanitizeKeepsEveryWordOfPlainProseInOrderForEveryOptionCombination() {
        var rng = TextStressRNG(seed: 0x0A11_0001)
        var failures: [String] = []
        for index in 0 ..< 1000 {
            let mask = index % 64
            let sample = TextStressCorpus.prose(&rng, words: 1 + rng.below(40))
            let output = TextProcessor.sanitize(sample.text, options: TextStressCorpus.options(mask))
            if tokens(output) != sample.tokens {
                failures.append("mask \(mask) input \(sample.text.debugDescription) output \(output.debugDescription)")
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) of 1000 failed; first: \(failures.first ?? "")")
    }

    func test_sanitizeNeverLeaksControlScalarsOrEdgeWhitespaceForNoisyInput() {
        var rng = TextStressRNG(seed: 0x0A11_0002)
        var failures: [String] = []
        for index in 0 ..< 1000 {
            let mask = index % 64
            let input = TextStressCorpus.noisy(&rng, pieces: 1 + rng.below(40))
            let output = TextProcessor.sanitize(input, options: TextStressCorpus.options(mask))
            let problems = sanitizeProblems(output, mask: mask)
            if !problems.isEmpty {
                failures.append("mask \(mask) \(problems) input \(input.debugDescription) output \(output.debugDescription)")
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) of 1000 failed; first: \(failures.first ?? "")")
    }

    func test_sanitizeTwoHundredKilobyteProseKeepsWordsWithinBudget() {
        var rng = TextStressRNG(seed: 0x0A11_0003)
        let sample = TextStressCorpus.prose(&rng, words: 26000)
        let start = Date()
        let output = TextProcessor.sanitize(sample.text, options: TextStressCorpus.options(63))
        let elapsed = Date().timeIntervalSince(start)
        let budget = Double(sample.text.utf8.count) / 10000
        XCTAssertTrue(tokens(output) == sample.tokens, "long prose lost or merged words")
        XCTAssertTrue(elapsed <= budget, "sanitize took \(elapsed)s for \(sample.text.utf8.count) bytes")
    }

    func test_chunkerKeepsEveryWordInOrderAndWithinTheLimit() {
        var rng = TextStressRNG(seed: 0x0C0F_0001)
        var failures: [String] = []
        for index in 0 ..< 1600 {
            let limit = [30, 48, 100, 257, 1000][index % 5]
            let text = TextStressCorpus.chunkable(&rng, words: 1 + rng.below(400))
            let chunks = SpeechTextChunker.chunks(of: text, limit: limit)
            var problems: [String] = []
            if tokens(chunks.joined(separator: " ")) != tokens(text) {
                problems.append("words changed")
            }
            for chunk in chunks where chunk.isEmpty || chunk != chunk.trimmingCharacters(in: .whitespacesAndNewlines) {
                problems.append("untrimmed chunk \(chunk.debugDescription)")
            }
            for chunk in chunks where chunk.unicodeScalars.count > limit && chunk.count != 1 {
                problems.append("chunk of \(chunk.unicodeScalars.count) scalars over limit \(limit)")
            }
            if !problems.isEmpty {
                failures.append("limit \(limit) \(problems.prefix(2)) input \(text.debugDescription)")
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) of 1600 failed; first: \(failures.first ?? "")")
    }

    func test_chunkerRespectsSmallLimitsForArbitraryText() {
        var rng = TextStressRNG(seed: 0x0C0F_0002)
        var failures: [String] = []
        for _ in 0 ..< 400 {
            let limit = 1 + rng.below(29)
            let text = TextStressCorpus.noisy(&rng, pieces: 1 + rng.below(30))
            let chunks = SpeechTextChunker.chunks(of: text, limit: limit)
            let oversized = chunks.filter { $0.unicodeScalars.count > limit && $0.count != 1 }
            let untrimmed = chunks.filter { $0.isEmpty || $0 != $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if !oversized.isEmpty || !untrimmed.isEmpty {
                failures.append("limit \(limit) input \(text.debugDescription) chunks \(chunks.debugDescription)")
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) of 400 failed; first: \(failures.first ?? "")")
    }

    func test_chunkerHandlesTwoHundredKilobyteTextUnderTheDefaultLimit() {
        var rng = TextStressRNG(seed: 0x0C0F_0003)
        let text = TextStressCorpus.chunkable(&rng, words: 30000)
        let start = Date()
        let chunks = SpeechTextChunker.chunks(of: text)
        let elapsed = Date().timeIntervalSince(start)
        let budget = Double(text.utf8.count) / 10000
        XCTAssertTrue(tokens(chunks.joined(separator: " ")) == tokens(text), "long text lost or split words")
        XCTAssertTrue(chunks.allSatisfy { $0.unicodeScalars.count <= SpeechTextChunker.maximumScalars }, "chunk over default limit")
        XCTAssertTrue(elapsed <= budget, "chunker took \(elapsed)s for \(text.utf8.count) bytes")
    }

    @MainActor
    func test_chunkedSpeechStreamKeepsOneHeaderAndAllPayloadAcrossRandomSplits() async throws {
        var rng = TextStressRNG(seed: 0x0C0F_0100)
        for _ in 0 ..< 300 {
            let count = 2 + rng.below(4)
            var table: [String: [Data]] = [:]
            var chunks: [String] = []
            var expected = Data()
            for index in 0 ..< count {
                let chunk = "chunk\(index)"
                let header = Data(repeating: UInt8(0x40 + index), count: ChunkedSpeechStream.wavHeaderBytes)
                var payload = Data()
                for _ in 0 ..< rng.below(300) {
                    payload.append(UInt8(rng.below(256)))
                }
                var wire = header
                wire.append(payload)
                var pieces: [Data] = []
                var offset = wire.startIndex
                while offset < wire.endIndex {
                    let size = min(1 + rng.below(70), wire.endIndex - offset)
                    pieces.append(wire.subdata(in: offset ..< offset + size))
                    offset += size
                }
                table[chunk] = pieces
                chunks.append(chunk)
                if index == 0 {
                    expected.append(header)
                }
                expected.append(payload)
            }
            let lookup = table
            let stream = ChunkedSpeechStream.make(chunks: chunks) { text in
                AsyncThrowingStream<Data, Error> { continuation in
                    for piece in lookup[text, default: []] {
                        continuation.yield(piece)
                    }
                    continuation.finish()
                }
            }
            var collected = Data()
            for try await piece in stream {
                collected.append(piece)
            }
            XCTAssertTrue(collected == expected, "stream output differs for \(count) chunks")
        }
    }

    private func transcriptText(_ rng: inout TextStressRNG) -> String {
        var paragraphs: [String] = []
        for _ in 0 ..< 1 + rng.below(4) {
            var paragraph = ""
            let wordCount = 1 + rng.below(30)
            for index in 0 ..< wordCount {
                paragraph += TextStressCorpus.word(&rng)
                if rng.chance(20) {
                    paragraph += rng.pick([".", "!", "?", ":"])
                }
                if index + 1 < wordCount {
                    paragraph += rng.pick([" ", " ", "\n", ". ", "? "])
                }
            }
            paragraphs.append(paragraph)
        }
        return paragraphs.joined(separator: "\n\n")
    }

    func test_spokenTranscriptKeepsEveryWordInOrderWithOrderedTiming() {
        var rng = TextStressRNG(seed: 0x07A5_0001)
        var failures: [String] = []
        for _ in 0 ..< 800 {
            let text = transcriptText(&rng)
            let duration = [0, 0.5, 3.25, 60, 600][rng.below(5)]
            let document = TranscriptDocument(spokenText: text, duration: duration)
            var problems: [String] = []
            if tokens(document.lines.map(\.text).joined(separator: " ")) != tokens(text) {
                problems.append("words changed")
            }
            for (previous, next) in zip(document.lines, document.lines.dropFirst()) where next.start < previous.start {
                problems.append("start went backwards")
            }
            if document.lines.contains(where: { $0.end < $0.start }) {
                problems.append("end before start")
            }
            if let last = document.lines.last, abs(last.end - duration) > 1e-6 {
                problems.append("last end \(last.end) != duration \(duration)")
            }
            if !problems.isEmpty {
                failures.append("\(problems.prefix(2)) input \(text.debugDescription)")
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) of 800 failed; first: \(failures.first ?? "")")
    }

    func test_lineIndexAndProgressMatchALinearScanAndStayClamped() {
        var rng = TextStressRNG(seed: 0x07A5_0002)
        var failures: [String] = []
        for _ in 0 ..< 400 {
            let text = transcriptText(&rng)
            let duration = 1 + rng.unit() * 120
            let document = TranscriptDocument(spokenText: text, duration: duration)
            for _ in 0 ..< 5 {
                let time = rng.unit() * duration * 1.2 - 1
                let expected = document.lines.lastIndex { $0.start <= time } ?? 0
                if !document.lines.isEmpty, document.lineIndex(at: time) != expected {
                    failures.append("time \(time) expected \(expected) got \(String(describing: document.lineIndex(at: time)))")
                }
                for index in document.lines.indices {
                    let progress = document.progress(of: index, at: time)
                    if progress < 0 || progress > 1 {
                        failures.append("progress \(progress) outside 0...1")
                    }
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) failures; first: \(failures.first ?? "")")
    }

    private func pcm(_ samples: [UInt16]) -> Data {
        var data = Data()
        data.reserveCapacity(samples.count * 2)
        for sample in samples {
            data.append(UInt8(sample & 0xFF))
            data.append(UInt8(sample >> 8))
        }
        return data
    }

    func test_audioPauseDetectReportsExactlyTheSilentRunsAboveTheMinimum() {
        var rng = TextStressRNG(seed: 0x07A5_0003)
        var failures: [String] = []
        for _ in 0 ..< 300 {
            let sampleRate = rng.chance(50) ? 8000.0 : 24000.0
            var samples: [UInt16] = []
            for _ in 0 ..< rng.below(30) {
                let zeros = rng.chance(50) ? rng.below(2000) : rng.below(120)
                samples.append(contentsOf: Array(repeating: 0, count: zeros))
                samples.append(UInt16(1 + rng.below(65534)))
            }
            samples.append(contentsOf: Array(repeating: 0, count: rng.below(300)))
            let minimum = Int(0.03 * sampleRate)
            var expectedEnds: [Int] = []
            var runStart: Int?
            for (index, sample) in samples.enumerated() {
                if sample == 0 {
                    if runStart == nil {
                        runStart = index
                    }
                } else if let start = runStart {
                    if index - start >= minimum {
                        expectedEnds.append(index)
                    }
                    runStart = nil
                }
            }
            let pauses = AudioPause.detect(inPCM16: pcm(samples), sampleRate: sampleRate)
            let actualEnds = pauses.map { Int(($0.end * sampleRate).rounded()) }
            if actualEnds != expectedEnds {
                failures.append("sr \(sampleRate) expected ends \(expectedEnds.prefix(5)) got \(actualEnds.prefix(5))")
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) of 300 failed; first: \(failures.first ?? "")")
    }

    func test_pauseAlignerKeepsStartsOrderedAndInsideTheDuration() {
        var rng = TextStressRNG(seed: 0x07A5_0004)
        var failures: [String] = []
        for _ in 0 ..< 300 {
            let duration = 1 + rng.unit() * 300
            var sentences: [String] = []
            for _ in 0 ..< 2 + rng.below(20) {
                sentences.append(TextStressCorpus.chunkable(&rng, words: 1 + rng.below(12)) + ".")
            }
            let estimated = TranscriptDocument(spokenText: sentences.joined(separator: "\n"), duration: duration).lines
            var ends: [Double] = []
            for _ in 0 ..< rng.below(40) {
                ends.append(rng.unit() * duration * 1.2)
            }
            ends.sort()
            let pauses = ends.map { AudioPause(end: $0, length: 0.03 + rng.unit() * 0.6) }
            let speed = 0.5 + rng.unit() * 1.5
            let aligned = PauseAligner.align(estimated, duration: duration, pauses: pauses, speed: speed)

            if aligned.count != estimated.count || zip(aligned, estimated).contains(where: { pair in pair.0.id != pair.1.id }) {
                failures.append("line count or ids changed")
                continue
            }
            for (previous, next) in zip(aligned, aligned.dropFirst()) where next.start < previous.start - 1e-9 {
                failures.append("start \(next.start) after \(previous.start)")
            }
            if aligned.contains(where: { $0.start < -1e-9 || $0.start > duration + 1e-6 || $0.end < $0.start }) {
                failures.append("start outside 0...duration or end before start (duration \(duration))")
            }
            if let last = aligned.last, abs(last.end - duration) > 1e-6 {
                failures.append("last end \(last.end) != duration \(duration)")
            }

            let estimates = (0 ..< estimated.count).map { _ in rng.unit() * duration }.sorted()
            let expected = estimates.map { _ in 0.05 + rng.unit() * 0.5 }
            let matches = PauseAligner.match(estimates: estimates, expected: expected, pauses: pauses).compactMap(\.self)
            if zip(matches, matches.dropFirst()).contains(where: { pair in pair.0 >= pair.1 }) || matches.contains(where: { $0 >= pauses.count }) {
                failures.append("matches not strictly increasing: \(matches)")
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) of 300 failed; first: \(failures.first ?? "")")
    }

    private func compact(_ text: String) -> String {
        String(text.filter { !$0.isWhitespace })
    }

    func test_ocrAssemblyKeepsEveryCharacterInOrderAndProducesCleanParagraphs() {
        var rng = TextStressRNG(seed: 0x0C2A_0001)
        var failures: [String] = []
        for _ in 0 ..< 2000 {
            var lines: [OCRLine] = []
            for _ in 0 ..< 1 + rng.below(12) {
                var text = ""
                for _ in 0 ..< 1 + rng.below(10) {
                    text += rng.pick(TextStressCorpus.ocrPieces)
                    if rng.chance(50) {
                        text += " "
                    }
                }
                let height = rng.chance(5) ? 0 : 0.005 + rng.unit() * 0.1
                let bounds = CGRect(x: rng.unit(), y: rng.unit(), width: rng.unit(), height: height)
                lines.append(OCRLine(text: text, bounds: bounds))
            }
            let output = OCRTextAssembler.assemble(lines)
            let input = lines.map(\.text).joined()
            if compact(output) != compact(input) {
                failures.append("characters changed: input \(input.debugDescription) output \(output.debugDescription)")
                continue
            }
            for paragraph in output.components(separatedBy: "\n\n") where !output.isEmpty {
                if paragraph.isEmpty || paragraph.contains("\n") || paragraph.contains("  ")
                    || paragraph != paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
                {
                    failures.append("bad paragraph \(paragraph.debugDescription) in \(output.debugDescription)")
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) of 2000 failed; first: \(failures.first ?? "")")
    }

    func test_libraryTitleIsBoundedCleanAndWritableUnderAnyFilesystemLimit() {
        var rng = TextStressRNG(seed: 0x11B2_0001)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TextPipelineStress-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var failures: [String] = []
        for index in 0 ..< 2000 {
            var text = ""
            for _ in 0 ..< 1 + rng.below(4) {
                for _ in 0 ..< 1 + rng.below(30) {
                    text += rng.chance(5)
                        ? String(repeating: rng.pick(TextStressCorpus.emojiWords), count: 1 + rng.below(70))
                        : rng.pick(TextStressCorpus.libraryPieces)
                    text += rng.chance(50) ? " " : ""
                }
                text += "\n"
            }
            let title = LibraryTextDocument.title(for: text)
            var problems: [String] = []
            if title.isEmpty {
                problems.append("empty")
            }
            if title.split(whereSeparator: \.isWhitespace).count > LibraryTextDocument.maxTitleWords {
                problems.append("too many words")
            }
            if title.count > LibraryTextDocument.maxTitleLength {
                problems.append("too many characters")
            }
            if title.utf8.count + 4 > 255 {
                problems.append("\(title.utf8.count) bytes overflow a filename with .txt")
            }
            if title.contains(where: { "/\\:*?\"<>|".contains($0) }) {
                problems.append("disallowed character")
            }
            if title.unicodeScalars.contains(where: { [.control, .format].contains($0.properties.generalCategory) }) {
                problems.append("control or format scalar")
            }
            if title.hasPrefix(".") || title.hasSuffix(".") {
                problems.append("dot at edge")
            }
            if title != title.trimmingCharacters(in: .whitespacesAndNewlines) {
                problems.append("edge whitespace")
            }
            if !problems.isEmpty {
                failures.append("\(problems.prefix(2)) title \(title.debugDescription)")
            }
            if index % 40 == 0 {
                do {
                    let url = try LibraryTextDocument.write(text, in: root)
                    let saved = try String(contentsOf: url, encoding: .utf8)
                    if saved != text {
                        failures.append("written text differs")
                    }
                } catch {
                    failures.append("write failed for title \(title.utf8.count) bytes: \(error)")
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) of 2000 failed; first: \(failures.first ?? "")")
    }

    func test_inboxLinkParserReturnsOnlyValidWebURLsWithStableKeys() throws {
        var rng = TextStressRNG(seed: 0x1B0C_0001)
        var failures: [String] = []
        for _ in 0 ..< 1500 {
            var text = ""
            for _ in 0 ..< 1 + rng.below(12) {
                text += rng.pick(TextStressCorpus.inboxPieces)
            }
            if let url = InboxLinkParser.webURL(from: text) {
                let scheme = url.scheme?.lowercased() ?? ""
                let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
                if !["http", "https"].contains(scheme) || (components?.host ?? "").isEmpty
                    || components?.user != nil || components?.password != nil
                    || url.absoluteString.count > InboxLinkParser.maximumURLLength
                {
                    failures.append("invalid URL \(url.absoluteString.debugDescription) from \(text.debugDescription)")
                }
                let key = InboxLinkParser.matchKey(for: url)
                if let reparsed = URL(string: key), InboxLinkParser.matchKey(for: reparsed) != key {
                    failures.append("match key unstable: \(key)")
                }
                if let host = InboxLinkParser.displayHost(of: url), host.isEmpty {
                    failures.append("display host \(host.debugDescription) for \(url.absoluteString)")
                }
            }
            let plist = try PropertyListSerialization.data(fromPropertyList: ["URL": text], format: .binary, options: 0)
            if InboxLinkParser.webURL(fromWebloc: plist) != InboxLinkParser.webURL(from: text) {
                failures.append("webloc disagrees with direct parse for \(text.debugDescription)")
            }
        }
        for _ in 0 ..< 300 {
            let bytes = Data((0 ..< rng.below(200)).map { _ in UInt8(rng.below(256)) })
            if let url = InboxLinkParser.webURL(fromWebloc: bytes), !["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                failures.append("random webloc produced \(url.absoluteString)")
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) failures; first: \(failures.first ?? "")")
    }

    func test_citationLocatorReturnsANarratedLineOnTheCitedPageAndKeepsTheQuote() {
        var rng = TextStressRNG(seed: 0x0A1C_0001)
        var failures: [String] = []
        for _ in 0 ..< 2000 {
            var lines: [TranscriptLine] = []
            var tokensByLine: [[String]] = []
            for index in 0 ..< 1 + rng.below(10) {
                let sample = TextStressCorpus.prose(&rng, words: 1 + rng.below(14))
                tokensByLine.append(sample.tokens)
                lines.append(
                    TranscriptLine(
                        id: index,
                        text: sample.text,
                        start: Double(index),
                        end: Double(index + 1),
                        page: 1 + rng.below(2),
                        block: 0,
                        isHeading: false,
                        isNarrated: rng.chance(85),
                        isExactlyTimed: true
                    )
                )
            }
            let document = TranscriptDocument(lines: lines)
            let page = 1 + rng.below(2)
            let candidates = lines.filter { $0.page == page && $0.isNarrated }
            let sourceIndex = rng.below(lines.count)
            let source = tokensByLine[sourceIndex]
            let start = rng.below(source.count)
            let quote = source[start ..< start + 1 + rng.below(source.count - start)].joined(separator: " ")
            let citation = AICitation(sectionTitle: nil, page: page, passageIndex: 0, quote: quote)

            guard let found = AICitationLocator.line(for: citation, in: document) else {
                if !candidates.isEmpty {
                    failures.append("no line returned although \(candidates.count) candidates exist")
                }
                continue
            }
            if found.page != page || !found.isNarrated {
                failures.append("returned line on page \(found.page) narrated \(found.isNarrated) for citation page \(page)")
            }
            let normalizedQuote = AICitationLocator.normalized(quote)
            let probe = normalizedQuote.count > 48 ? " \(normalizedQuote.prefix(48))" : " \(normalizedQuote) "
            let haystack = " \(AICitationLocator.normalized(found.text)) "
            if lines[sourceIndex].page == page, lines[sourceIndex].isNarrated, !haystack.contains(probe) {
                failures.append("quote \(quote.debugDescription) not in returned line \(found.text.debugDescription)")
            }
        }
        for _ in 0 ..< 2000 {
            let text = TextStressCorpus.noisy(&rng, pieces: 1 + rng.below(20))
            let once = AICitationLocator.normalized(text)
            if AICitationLocator.normalized(once) != once {
                failures.append("normalized not idempotent for \(text.debugDescription)")
            }
            if once.contains("  ") || once.hasPrefix(" ") || once.hasSuffix(" ")
                || once.unicodeScalars.contains(where: { !CharacterSet.alphanumerics.contains($0) && $0 != " " })
            {
                failures.append("normalized output not clean: \(once.debugDescription)")
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) failures; first: \(failures.first ?? "")")
    }

    private func plainOptions(expandNumbers: Bool = false, fixLigatures: Bool = false) -> TextProcessor.Options {
        TextProcessor.Options(
            cleanURLs: false,
            cleanHandles: false,
            fixLigatures: fixLigatures,
            expandAbbr: false,
            expandNumbers: expandNumbers,
            stripMarkdown: false
        )
    }

    func test_regressionControlScalarsBreakWordsInsteadOfJoiningThem() {
        XCTAssertEqual(TextProcessor.sanitize("hello\u{0}world", options: plainOptions()), "hello world")
        XCTAssertEqual(TextProcessor.sanitize("a\u{1}b\u{7F}c\u{B}d", options: plainOptions()), "a b c d")
    }

    func test_regressionBulletsAndObjectMarkersBreakWordsInsteadOfJoiningThem() {
        XCTAssertEqual(
            TextProcessor.sanitize("Home•About ▪Next □Done\u{FFFC}End", options: plainOptions()),
            "Home About Next Done End"
        )
    }

    func test_regressionLigatureRepairDoesNotMergeAcrossUnicodeLetters() {
        XCTAssertEqual(TextProcessor.sanitize("ok éf ilm", options: plainOptions(fixLigatures: true)), "ok éf ilm")
        XCTAssertEqual(TextProcessor.sanitize("The f ine day", options: plainOptions(fixLigatures: true)), "The fine day")
    }

    func test_regressionBareUnitLettersAreNotMagnitudeWords() {
        XCTAssertEqual(
            TextProcessor.sanitize("I have 5 m of rope and 3 k left", options: plainOptions(expandNumbers: true)),
            "I have five m of rope and three k left"
        )
        XCTAssertEqual(
            TextProcessor.sanitize("Grew 2.5k and 1.5 million fans", options: plainOptions(expandNumbers: true)),
            "Grew two point five thousand and one point five million fans"
        )
    }

    func test_regressionHugeDollarAmountIsNotReadAsCentsOnly() {
        XCTAssertEqual(
            TextProcessor.sanitize("Costs $99999999999999999999.50", options: plainOptions(expandNumbers: true)),
            "Costs nine nine nine nine nine nine nine nine nine nine nine nine nine nine nine nine nine nine nine nine dollars and fifty cents"
        )
    }

    func test_regressionChunkerDoesNotCutAWordWhileABoundaryExists() {
        let text = "LCFxqvvg\n\ne\u{301}? 👩‍👩‍👧‍👦\n👨‍👩‍👧, BZlCYjyFVwvY"
        let chunks = SpeechTextChunker.chunks(of: text, limit: 30)
        XCTAssertEqual(chunks, ["LCFxqvvg", "e\u{301}? 👩‍👩‍👧‍👦", "👨‍👩‍👧, BZlCYjyFVwvY"])
    }

    func test_regressionPauseAlignmentKeepsEverySentenceInsideTheDuration() {
        let document = TranscriptDocument(
            spokenText: "One two. Three four.",
            duration: 1,
            pauses: [AudioPause(end: 1.5, length: 0.35)],
            speed: 1
        )
        XCTAssertEqual(document.lines.count, 2)
        XCTAssertTrue(document.lines.allSatisfy { $0.start >= 0 && $0.start <= 1 })
        XCTAssertTrue(document.lines[0].start <= document.lines[1].start)
        XCTAssertEqual(document.lines.last?.end ?? -1, 1, accuracy: 1e-9)
    }

    func test_regressionOverlongTitleStaysUnderTheFilenameByteLimit() throws {
        let text = String(repeating: "🇺🇸", count: 60)
        let title = LibraryTextDocument.title(for: text)
        XCTAssertLessThanOrEqual(title.utf8.count, LibraryTextDocument.maxTitleBytes)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TextPipelineRegression-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try LibraryTextDocument.write(text, in: root)
        let saved = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(saved, text)
    }

    func test_inboxRejectsURLsOverTheLengthCap() {
        let long = "https://a.com/" + String(repeating: "a", count: InboxLinkParser.maximumURLLength)
        XCTAssertNil(InboxLinkParser.webURL(from: long))
    }

    func test_regressionDisplayHostNeverEmptiesAHostThatIsOnlyWww() throws {
        let url = try XCTUnwrap(URL(string: "https://www./"))
        XCTAssertEqual(InboxLinkParser.displayHost(of: url), "www.")
        let named = try XCTUnwrap(URL(string: "https://www.example.com/"))
        XCTAssertEqual(InboxLinkParser.displayHost(of: named), "example.com")
    }

    func test_regressionMatchKeyIsStableForTrailingSlashRuns() throws {
        let url = try XCTUnwrap(URL(string: "https://a.com/x//"))
        let key = InboxLinkParser.matchKey(for: url)
        XCTAssertEqual(key, "https://a.com/x")
        XCTAssertEqual(try InboxLinkParser.matchKey(for: XCTUnwrap(URL(string: key))), key)
    }

    func test_regressionSchemelessHostWithPortIsDetectedAsAWebLink() {
        let url = InboxLinkParser.webURL(from: "example.com:8080")
        XCTAssertEqual(url?.host, "example.com")
        XCTAssertEqual(url?.port, 8080)
    }

    func test_regressionCitationPrefersTheLineThatHoldsTheWholeQuote() {
        let partial = TranscriptLine(
            id: 0, text: "alpha beta gamma delta", start: 0, end: 1, page: 1, block: 0,
            isHeading: false, isNarrated: true, isExactlyTimed: true
        )
        let containing = TranscriptLine(
            id: 1, text: "alpha beta gamma delta epsilon zeta", start: 1, end: 2, page: 1, block: 0,
            isHeading: false, isNarrated: true, isExactlyTimed: true
        )
        let citation = AICitation(sectionTitle: nil, page: 1, passageIndex: 0, quote: "alpha beta gamma delta epsilon")
        XCTAssertEqual(AICitationLocator.line(for: citation, in: TranscriptDocument(lines: [partial, containing]))?.id, 1)
    }

    func test_scalarPrefixMatchesTheScalarCountForEveryLength() {
        var rng = TextStressRNG(seed: 0x5CA1_0001)
        var failures: [String] = []
        for _ in 0 ..< 2000 {
            let text = TextStressCorpus.noisy(&rng, pieces: 1 + rng.below(20))
            let count = text.scalarCount
            if count != text.unicodeScalars.count {
                failures.append("scalarCount \(count) for \(text.debugDescription)")
            }
            let length = rng.below(count + 5)
            let prefix = text.scalarPrefix(length)
            if prefix.unicodeScalars.count != min(length, count)
                || !text.unicodeScalars.starts(with: prefix.unicodeScalars)
            {
                failures.append("prefix \(length) of \(text.debugDescription) gave \(prefix.debugDescription)")
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) failures; first: \(failures.first ?? "")")
    }
}
