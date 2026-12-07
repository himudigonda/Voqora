import SwiftUI

struct NavigationDrawerView: View {
    @EnvironmentObject var vm: DashboardViewModel
    @EnvironmentObject var inbox: InboxViewModel
    @Environment(\.voqoraTheme) private var theme
    private static let titlebarClearance: CGFloat = 40

    static func highlightedKey(for tab: String?) -> String? {
        let key = TabKey.canonical(tab)
        if TabKey.isCreate(key) {
            return TabKey.createAudiobook
        }
        if let key, VoicesPage(tab: key) != nil {
            return VoicesPage.catalog.tab
        }
        switch key {
        case TabKey.booksPlayer: return TabKey.books
        case TabKey.history, TabKey.stats: return TabKey.home
        default: return key
        }
    }

    private var key: String? {
        Self.highlightedKey(for: vm.selectedTab)
    }

    private var isSettingsActive: Bool {
        TabKey.settingsTab(for: key) != nil
    }

    private var isHelpActive: Bool {
        key == TabKey.about || key == TabKey.feedback
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: Self.titlebarClearance)
            ScrollView {
                VStack(spacing: 2) {
                    item("Dashboard", icon: "house", tab: TabKey.home)
                    item("Library", icon: "books.vertical", tab: TabKey.books)
                    item("Inbox", icon: "tray", tab: TabKey.inbox, badge: inbox.count(for: .unread))
                    item("Create", icon: "wand.and.stars", tab: TabKey.createAudiobook)
                    item("Voices", icon: "person.wave.2", tab: VoicesPage.catalog.tab)
                    item("Dictation", icon: "mic", tab: TabKey.dictation)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: .infinity)
            .clipped()
            pinnedFooter
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.surfaceContainerLow.ignoresSafeArea())
        .ignoresSafeArea(.container, edges: .top)
        .navigationSplitViewColumnWidth(min: 240, ideal: 264, max: 300)
    }

    private var pinnedFooter: some View {
        VStack(spacing: 2) {
            Rectangle()
                .fill(theme.outlineVariant)
                .frame(height: 1)
                .padding(.bottom, 8)
            NavDrawerItem(title: "Settings", systemImage: "gearshape", isSelected: isSettingsActive) {
                if !isSettingsActive {
                    vm.selectedTab = TabKey.settings(.general)
                }
            }
            NavDrawerItem(title: "Help", systemImage: "questionmark.circle", isSelected: isHelpActive) {
                if !isHelpActive {
                    vm.selectedTab = TabKey.about
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func item(_ title: String, icon: String, tab: String, badge: Int? = nil) -> some View {
        NavDrawerItem(title: title, systemImage: icon, isSelected: key == tab, badge: badge) {
            if tab == TabKey.books {
                vm.showLibrary()
            } else if key != tab {
                vm.selectedTab = tab
            }
        }
    }
}
