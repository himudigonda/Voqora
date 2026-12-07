@testable import Voqora
import XCTest

@MainActor
final class CreateRoutingTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "CreateRoutingTests.runtime"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.discardTestSuite(suite)
    }

    override func tearDown() {
        defaults.discardTestSuite(suite)
        defaults = nil
        super.tearDown()
    }

    func test_drawerHighlightsTheParentOfChildPages() {
        XCTAssertEqual(NavigationDrawerView.highlightedKey(for: TabKey.createScriptEditor), TabKey.createAudiobook)
        XCTAssertEqual(NavigationDrawerView.highlightedKey(for: TabKey.booksPlayer), TabKey.books)
        XCTAssertEqual(NavigationDrawerView.highlightedKey(for: TabKey.createPodcast), TabKey.createAudiobook)
        XCTAssertEqual(NavigationDrawerView.highlightedKey(for: TabKey.createScripts), TabKey.createAudiobook)
        XCTAssertEqual(NavigationDrawerView.highlightedKey(for: "studio"), TabKey.createAudiobook)
        XCTAssertEqual(NavigationDrawerView.highlightedKey(for: TabKey.history), TabKey.home)
        XCTAssertEqual(NavigationDrawerView.highlightedKey(for: TabKey.stats), TabKey.home)
        XCTAssertEqual(NavigationDrawerView.highlightedKey(for: VoicesPage.myVoices.tab), VoicesPage.catalog.tab)
        XCTAssertEqual(NavigationDrawerView.highlightedKey(for: VoicesPage.pronunciations.tab), VoicesPage.catalog.tab)
        XCTAssertNil(NavigationDrawerView.highlightedKey(for: nil))
    }

    func test_showNewAudiobookStagesTheSourceAndSelectsTheCreatePage() {
        let vm = DashboardViewModel(
            backend: BackendService(),
            system: SystemService(),
            audio: AudioService(),
            history: HistoryManager(),
            startsBackgroundWork: false,
            defaults: defaults
        )
        let request = AudiobookCreateRequest()
        vm.selectedTab = TabKey.stats

        vm.showNewAudiobook(with: .text("Hello there, selected text.", title: "Hello"), request: request)

        XCTAssertEqual(request.pending, .text("Hello there, selected text.", title: "Hello"))
        XCTAssertEqual(vm.selectedTab, TabKey.createAudiobook)
    }
}
