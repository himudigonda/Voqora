@testable import Voqora
import XCTest

final class DictationHUDMetricsTests: XCTestCase {
    func testElapsedFormatsMinutesAndSeconds() {
        XCTAssertEqual(DictationHUDMetrics.elapsed(0), "00:00")
        XCTAssertEqual(DictationHUDMetrics.elapsed(7.9), "00:07")
        XCTAssertEqual(DictationHUDMetrics.elapsed(125), "02:05")
        XCTAssertEqual(DictationHUDMetrics.elapsed(-3), "00:00")
    }

    func testRollingKeepsNewestSamplesAtBarCount() {
        var levels = Array(repeating: Float(0), count: DictationHUDMetrics.barCount)
        for step in 1 ... 30 {
            levels = DictationHUDMetrics.rolling(levels, adding: Float(step) / 100)
        }
        XCTAssertEqual(levels.count, DictationHUDMetrics.barCount)
        XCTAssertEqual(levels.last, 0.30)
        XCTAssertEqual(levels.first, 0.07)
    }

    func testRollingClampsOutOfRangeLevels() {
        let levels = DictationHUDMetrics.rolling([], adding: 4)
        XCTAssertEqual(levels, [1])
        XCTAssertEqual(DictationHUDMetrics.rolling(levels, adding: -1).last, 0)
    }

    func testOutcomeToneRendersFailedInsertionAsDanger() {
        XCTAssertEqual(DictationOutcomeTone.resolve(.notInserted, tidyFailed: false), .danger)
        XCTAssertEqual(DictationOutcomeTone.resolve(.notInserted, tidyFailed: true), .danger)
        XCTAssertEqual(DictationOutcomeTone.resolve(.pasted, tidyFailed: true), .warning)
        XCTAssertEqual(DictationOutcomeTone.resolve(.copied, tidyFailed: false), .success)
        XCTAssertEqual(DictationOutcomeTone.resolve(nil, tidyFailed: false), .success)
    }

    func testBarHeightIsFlatAtSilenceAndFullAtPeak() {
        XCTAssertEqual(DictationHUDMetrics.barHeight(for: 0), DictationHUDMetrics.minBarHeight)
        XCTAssertEqual(DictationHUDMetrics.barHeight(for: 1), DictationHUDMetrics.maxBarHeight)
        XCTAssertGreaterThan(DictationHUDMetrics.barHeight(for: 0.25), DictationHUDMetrics.minBarHeight)
    }
}
