import SwiftUI
@testable import Voqora
import XCTest

@MainActor
final class ListItemRowLayoutTests: XCTestCase {
    private let suiteName = "ListItemRowLayoutTests"

    func test_longTextKeepsTrailingControlsBesideTheTitle() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let vm = DashboardViewModel(
            backend: BackendService(),
            system: SystemService(),
            audio: AudioService(startingEngine: false),
            history: HistoryManager(),
            startsBackgroundWork: false,
            defaults: defaults
        )

        let short = height(title: "Short", vm: vm)
        let long = height(title: String(repeating: "a very long pronunciation ", count: 12), vm: vm)

        XCTAssertEqual(long, short, accuracy: 1)
    }

    private func height(title: String, vm: DashboardViewModel) -> CGFloat {
        let row = ListItemRow(
            title: title,
            leading: Color.clear.frame(width: 40, height: 40),
            trailing: Color.clear.frame(width: 100, height: 30)
        )
        .environmentObject(vm)
        return NSHostingController(rootView: row).sizeThatFits(in: CGSize(width: 500, height: 1000)).height
    }
}
