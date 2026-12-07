@testable import Voqora
import XCTest

@MainActor
final class LegacySpeechRecognizerTests: XCTestCase {
    private func committedTexts(_ events: [SpeechRecognitionEvent]) -> [String] {
        events.compactMap { event -> String? in
            guard case let .finalized(text) = event, !text.isEmpty else { return nil }
            return text
        }
    }

    func test_blankPartialsAreDroppedAndPartialsAreTrimmed() {
        var segmenter = LegacyTranscriptSegmenter()

        XCTAssertEqual(segmenter.ingest("   \n"), [])
        XCTAssertEqual(segmenter.ingest("  Hello there  "), [.volatile("Hello there")])
        XCTAssertEqual(segmenter.current, "Hello there")
    }

    func test_growingPartialOnlyRevisesTheVolatileText() {
        var segmenter = LegacyTranscriptSegmenter()

        XCTAssertEqual(segmenter.ingest("Hello"), [.volatile("Hello")])
        XCTAssertEqual(segmenter.ingest("Hello there"), [.volatile("Hello there")])
    }

    func test_restartCommitsThePreviousUtteranceBeforeTheNewVolatile() {
        var segmenter = LegacyTranscriptSegmenter()
        _ = segmenter.ingest("Hello there friend")

        XCTAssertEqual(segmenter.ingest("We need to"), [.finalized("Hello there friend"), .volatile("We need to")])
    }

    func test_finalWithNoTextFlushesTheOpenUtterance() {
        var segmenter = LegacyTranscriptSegmenter()
        _ = segmenter.ingest("Hello there")

        XCTAssertEqual(segmenter.finalize(""), [.finalized("Hello there")])
        XCTAssertEqual(segmenter.current, "")
    }

    func test_finalExtendingTheOpenUtteranceEmitsOnlyTheCompletedText() {
        var segmenter = LegacyTranscriptSegmenter()
        _ = segmenter.ingest("Send it")

        XCTAssertEqual(segmenter.finalize("Send it now"), [.finalized("Send it now")])
    }

    func test_finalCarryingADifferentUtteranceCommitsBothInOrder() {
        var segmenter = LegacyTranscriptSegmenter()
        _ = segmenter.ingest("Hello there friend")

        XCTAssertEqual(segmenter.finalize("We need to"), [.finalized("Hello there friend"), .finalized("We need to")])
    }

    func test_finalizeResetsTheSegmenterSoTheNextPartialIsNotARestart() {
        var segmenter = LegacyTranscriptSegmenter()
        _ = segmenter.ingest("Hello there friend")
        _ = segmenter.finalize("Hello there friend")

        XCTAssertEqual(segmenter.ingest("We need to"), [.volatile("We need to")])
    }

    func test_flushEmitsTheOpenUtteranceOnceAndClearsIt() {
        var segmenter = LegacyTranscriptSegmenter()
        _ = segmenter.ingest("Hello there")

        XCTAssertEqual(segmenter.flush(), [.finalized("Hello there")])
        XCTAssertEqual(segmenter.flush(), [])
        XCTAssertEqual(segmenter.current, "")
    }

    func test_finalRepeatingAnUtteranceCommittedByARestartDoesNotCommitItAgain() {
        var segmenter = LegacyTranscriptSegmenter()
        var events = segmenter.ingest("Hello there my friend how are you")
        events += segmenter.ingest("Hello there")
        events += segmenter.finalize("Hello there my friend how are you")

        XCTAssertEqual(committedTexts(events), ["Hello there my friend how are you"])
    }

    func test_aPartialRevisedBackToACommittedPrefixIsNotCommittedAgain() {
        var segmenter = LegacyTranscriptSegmenter()
        var events = segmenter.ingest("Hello there my friend how are you")
        events += segmenter.ingest("Hello there")
        events += segmenter.ingest("We need to")
        events += segmenter.flush()

        XCTAssertEqual(committedTexts(events), ["Hello there my friend how are you", "We need to"])
    }

    func test_aRevisedPrefixThatGrowsPastTheCommitCommitsOnlyTheNewWords() {
        var segmenter = LegacyTranscriptSegmenter()
        var events = segmenter.ingest("Hello there my friend how are you")
        events += segmenter.ingest("Hello there")
        events += segmenter.ingest("Hello there my friend how are you and more")
        events += segmenter.ingest("We need to")

        XCTAssertEqual(committedTexts(events), ["Hello there my friend how are you", "and more"])
    }

    func test_finalAfterARevisedPrefixCommitsOnlyTheTail() {
        var segmenter = LegacyTranscriptSegmenter()
        var events = segmenter.ingest("Hello there my friend how are you")
        events += segmenter.ingest("Hello there")
        events += segmenter.finalize("Hello there my friend how are you and more")

        XCTAssertEqual(committedTexts(events), ["Hello there my friend how are you", "and more"])
    }

    func test_finalAfterARestartCommitsOnlyTheWordsNotYetCommitted() {
        var segmenter = LegacyTranscriptSegmenter()
        var events = segmenter.ingest("Thank you.")
        events += segmenter.ingest("Okay so we")
        events += segmenter.ingest("Okay so we start")
        events += segmenter.finalize("Thank you. Okay so we start")

        XCTAssertEqual(committedTexts(events), ["Thank you.", "Okay so we start"])
    }

    func test_normalizedKeepsOnlyLowercasedLettersAndDigits() {
        XCTAssertEqual(LegacyTranscriptSegmenter.normalized("Hello, World! 42"), "helloworld42")
    }

    func test_wordsKeepApostrophesAndSplitOnEverythingElse() {
        XCTAssertEqual(LegacyTranscriptSegmenter.words("Don't stop, now-ok"), ["don't", "stop", "now", "ok"])
    }

    func test_levenshteinCountsEditsIncludingEmptyOperands() {
        XCTAssertEqual(LegacyTranscriptSegmenter.levenshtein(Array("kitten"), Array("sitting")), 3)
        XCTAssertEqual(LegacyTranscriptSegmenter.levenshtein([], Array("abc")), 3)
        XCTAssertEqual(LegacyTranscriptSegmenter.levenshtein(Array("abc"), []), 3)
    }

    func test_unsupportedLocaleFailsToStartAndEmitsNothing() async {
        let recognizer = LegacySpeechRecognizer()

        do {
            try await recognizer.start(localeIdentifier: "zz_ZZ", allowsServer: false) { _ in
                XCTFail("an unsupported locale must not emit recognition events")
            }
            XCTFail("start should throw for an unsupported locale")
        } catch {
            XCTAssertEqual(error as? DictationIssue, .localeUnsupported)
        }
        XCTAssertNil(recognizer.failureIssue)
        XCTAssertFalse(recognizer.isWarmingUp)
    }

    func test_finishAndStopBeforeAnyStartAreSafeAndRepeatable() {
        let recognizer = LegacySpeechRecognizer()

        recognizer.finish()
        recognizer.stop()
        recognizer.stop()

        XCTAssertNil(recognizer.failureIssue)
    }
}
