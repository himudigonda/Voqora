import Foundation
@testable import Voqora
import XCTest

final class RuntimeEnvironmentTests: XCTestCase {
    func test_testDefaultsReuseOneSuiteAndStartEmpty() {
        let first = RuntimeEnvironment.testDefaults()
        first.set("left over", forKey: "probe")

        let second = RuntimeEnvironment.testDefaults()

        XCTAssertNil(second.string(forKey: "probe"))
        XCTAssertFalse(RuntimeEnvironment.testDefaultsSuite.contains("\(ProcessInfo.processInfo.processIdentifier)"))
        second.removePersistentDomain(forName: RuntimeEnvironment.testDefaultsSuite)
    }
}
