@testable import Voqora
import XCTest

final class DictationPunctuationTests: XCTestCase {
    private let thinkingPauseFinals = [
        "So I was thinking that we should.",
        "Probably move the launch to next week because.",
        "The payment flow still has a couple of bugs, and honestly, I think the team needs.",
        "A little more time to test it properly.",
        "Can you check with Sarah Wetherer?",
        "The marketing video is ready, and let me know.",
    ]

    private func dictate(_ finals: [String], rules: DictationTextRules = .english) -> String {
        var machine = DictationStateMachine()
        _ = machine.handle(.toggle)
        machine.apply(rules)
        _ = machine.handle(.ready)
        finals.forEach { _ = machine.handle(.segmentFinalized($0)) }
        _ = machine.handle(.toggle)
        guard case let .insert(text) = machine.handle(.recognitionEnded) else { return "" }
        return rules.polished(text)
    }

    func test_thinkingPausesNoLongerEndSentences() {
        XCTAssertEqual(
            dictate(thinkingPauseFinals),
            "So I was thinking that we should probably move the launch to next week because the payment flow still has a couple of bugs, and honestly, I think the team needs a little more time to test it properly. Can you check with Sarah Wetherer? The marketing video is ready, and let me know."
        )
    }

    func test_pauseStopsInsideOneResultAreRepaired() {
        XCTAssertEqual(
            DictationPunctuation.repaired("Probably move the launch to next week because. The payment flow still has bugs."),
            "Probably move the launch to next week because the payment flow still has bugs."
        )
        XCTAssertEqual(DictationPunctuation.repaired("Can you check whether? The video is ready."), "Can you check whether the video is ready.")
        XCTAssertEqual(DictationPunctuation.repaired("We shipped it. And then we celebrated."), "We shipped it and then we celebrated.")
    }

    func test_realSentenceEndsAreKept() {
        let kept = [
            "I went home. The next day was busy.",
            "It is what it is. The point stands.",
            "Let me know. Thanks!",
            "Is that right? The thing is unclear.",
            "Meet Dr. Smith at noon. Bring the deck.",
            "We agreed. Sarah will draft the script.",
        ]
        for text in kept {
            XCTAssertEqual(DictationPunctuation.repaired(text), text)
        }
    }

    func test_namesKeepTheirCapitalWhenAStopIsHealed() {
        XCTAssertEqual(DictationPunctuation.repaired("We met with the. Apple team today."), "We met with the Apple team today.")
        XCTAssertEqual(DictationPunctuation.repaired("I talked to. I mean, I emailed her."), "I talked to I mean, I emailed her.")
    }

    func test_liveInsertionStaysAppendOnlyWhileHealingIncompleteSentences() {
        var ledger = DictationLedger()
        ledger.commit("I think the team needs.")
        let pasted = ledger.committed
        XCTAssertEqual(pasted, "I think the team needs")
        ledger.commit("A little more time.")
        XCTAssertTrue(ledger.committed.hasPrefix(pasted))
        XCTAssertEqual(ledger.text, "I think the team needs a little more time.")

        ledger.commit("We should.")
        ledger.commit("Ship on Monday.")
        XCTAssertEqual(ledger.text, "I think the team needs a little more time. We should. Ship on Monday.")
    }

    func test_fillersAreRemovedAndCapitalsRepaired() {
        XCTAssertEqual(DictationDisfluency.removed("Um, I think we should go."), "I think we should go.")
        XCTAssertEqual(DictationDisfluency.removed("So, uh, I was thinking."), "So, I was thinking.")
        XCTAssertEqual(DictationDisfluency.removed("It was um really good uhh."), "It was really good.")
        XCTAssertEqual(DictationDisfluency.removed("That is it. Hmm, let me check."), "That is it. Let me check.")
        XCTAssertEqual(DictationDisfluency.removed("Uh-huh, the umbrella is here."), "Uh-huh, the umbrella is here.")
    }

    func test_stuttersCollapseButDeliberateRepeatsStay() {
        XCTAssertEqual(DictationDisfluency.removed("I I I think the the plan works."), "I think the plan works.")
        XCTAssertEqual(DictationDisfluency.removed("No, no, that that is what had had happened."), "No, no, that that is what had had happened.")
    }

    func test_otherLanguagesAreLeftAlone() {
        XCTAssertEqual(DictationTextRules.forLocale("de-DE"), .none)
        XCTAssertEqual(DictationTextRules.forLocale("en-GB"), .english)
        XCTAssertEqual(DictationTextRules.none.polished("Ich gehe um. Die Ecke."), "Ich gehe um. Die Ecke.")
        XCTAssertEqual(dictate(["Wir sollten und.", "Die Ecke."], rules: .none), "Wir sollten und. Die Ecke.")
    }

    func test_wholeUtteranceTranscriptReplacesStitchedSegments() {
        var machine = DictationStateMachine()
        _ = machine.handle(.toggle)
        _ = machine.handle(.ready)
        _ = machine.handle(.segmentFinalized("We should."))
        _ = machine.handle(.segmentFinalized("Probably go."))
        _ = machine.handle(.transcriptReplaced("We should probably go."))
        _ = machine.handle(.toggle)
        XCTAssertEqual(machine.handle(.recognitionEnded), .insert("We should probably go."))
    }
}
