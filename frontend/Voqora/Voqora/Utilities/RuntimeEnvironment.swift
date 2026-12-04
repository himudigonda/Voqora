import Foundation

enum RuntimeEnvironment {
    nonisolated static func disablesTelemetry(in environment: [String: String]) -> Bool {
        environment["VOQORA_DISABLE_TELEMETRY"] == "1"
    }

    nonisolated static var disablesTelemetry: Bool {
        disablesTelemetry(in: ProcessInfo.processInfo.environment)
    }

    nonisolated static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    nonisolated static var usesEphemeralSecrets: Bool {
        isRunningTests || ProcessInfo.processInfo.environment["VOQORA_SNAPSHOT_DIR"] != nil
    }

    nonisolated static let testDefaultsSuite = "com.himudigonda.Voqora.tests.host"

    nonisolated static func testDefaults() -> UserDefaults {
        let defaults = UserDefaults(suiteName: testDefaultsSuite)!
        defaults.removePersistentDomain(forName: testDefaultsSuite)
        return defaults
    }
}
