import Foundation
import ServiceManagement
@testable import Voqora
import XCTest

@MainActor
final class LaunchAtLoginIssueTests: XCTestCase {
    private final class FakeLoginItem: LoginItemService {
        var status: SMAppService.Status
        var registerError: Error?

        init(status: SMAppService.Status) {
            self.status = status
        }

        func register() throws {
            if let registerError {
                throw registerError
            }
            status = .enabled
        }

        func unregister() throws {
            status = .notRegistered
        }
    }

    private struct RegistrationFailure: Error {}

    private let failureMessage = "Voqora couldn't change this. Move it to Applications, then try again."

    func test_failedRegistrationMessageSurvivesTheToggleRevert() {
        let item = FakeLoginItem(status: .notRegistered)
        item.registerError = RegistrationFailure()
        let manager = LaunchManager(loginItem: item)

        manager.isLaunchAtLoginEnabled = true

        XCTAssertEqual(manager.launchAtLoginIssue, failureMessage)
        XCTAssertFalse(manager.isLaunchAtLoginEnabled)
    }

    func test_statusRefreshWithoutAnIssueClearsTheFailureMessage() {
        let item = FakeLoginItem(status: .notRegistered)
        item.registerError = RegistrationFailure()
        let manager = LaunchManager(loginItem: item)
        manager.isLaunchAtLoginEnabled = true
        XCTAssertNotNil(manager.launchAtLoginIssue)

        manager.refreshLoginItemStatus()

        XCTAssertNil(manager.launchAtLoginIssue)
        XCTAssertFalse(manager.isLaunchAtLoginEnabled)
    }

    func test_successfulToggleClearsTheFailureMessage() {
        let item = FakeLoginItem(status: .notRegistered)
        item.registerError = RegistrationFailure()
        let manager = LaunchManager(loginItem: item)
        manager.isLaunchAtLoginEnabled = true
        XCTAssertNotNil(manager.launchAtLoginIssue)

        item.registerError = nil
        manager.isLaunchAtLoginEnabled = true

        XCTAssertNil(manager.launchAtLoginIssue)
        XCTAssertTrue(manager.isLaunchAtLoginEnabled)
        XCTAssertEqual(item.status, .enabled)
    }
}
