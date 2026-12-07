@testable import Voqora
import XCTest

@MainActor
final class DashboardHubTests: XCTestCase {
    func test_homeTabTitleIsDashboard() {
        XCTAssertEqual(TabKey.title(for: TabKey.home), "Dashboard")
        XCTAssertEqual(TabKey.title(for: nil), "Dashboard")
        XCTAssertEqual(VoqoraWindow.title(forTab: TabKey.home), "Dashboard")
    }

    func test_hubsOwnTheirSubPages() {
        XCTAssertEqual(PageHub.owning(TabKey.history), .dashboard)
        XCTAssertEqual(PageHub.owning(TabKey.stats), .dashboard)
        XCTAssertEqual(PageHub.owning(TabKey.createPodcast), .create)
        XCTAssertEqual(PageHub.owning(TabKey.createScripts), .create)
        XCTAssertEqual(PageHub.owning(VoicesPage.pronunciations.tab), .voices)
        XCTAssertNil(PageHub.owning(TabKey.createScriptEditor))
        XCTAssertNil(PageHub.owning(TabKey.books))
        XCTAssertNil(PageHub.owning(TabKey.settings(.general)))
    }

    func test_hubSelectsTheTabItIsShowing() {
        XCTAssertEqual(PageHub.dashboard.selectedKey(for: TabKey.history), TabKey.history)
        XCTAssertEqual(PageHub.create.selectedKey(for: TabKey.createPodcast), TabKey.createPodcast)
        XCTAssertEqual(PageHub.voices.selectedKey(for: VoicesPage.myVoices.tab), VoicesPage.myVoices.tab)
        XCTAssertNil(PageHub.dashboard.selectedKey(for: TabKey.createAudiobook))
    }

    func test_windowTitlesReadAsHubTitles() {
        XCTAssertEqual(VoqoraWindow.title(forTab: TabKey.history), "Dashboard")
        XCTAssertEqual(VoqoraWindow.title(forTab: TabKey.stats), "Dashboard")
        XCTAssertEqual(VoqoraWindow.title(forTab: TabKey.createAudiobook), "Create")
        XCTAssertEqual(VoqoraWindow.title(forTab: VoicesPage.catalog.tab), "Voices")
        XCTAssertEqual(VoqoraWindow.title(forTab: TabKey.books), "Library")
    }

    func test_eachHubSharesOneSidebarEntry() {
        for hub in [PageHub.dashboard, .create, .voices] {
            let sidebarKey = NavigationDrawerView.highlightedKey(for: hub.entries[0].tab)
            for entry in hub.entries {
                XCTAssertEqual(NavigationDrawerView.highlightedKey(for: entry.tab), sidebarKey, entry.title)
            }
        }
    }
}
