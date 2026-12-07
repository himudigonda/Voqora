import SwiftUI

struct PageHub: Equatable {
    struct Entry: Equatable, Identifiable {
        let tab: String
        let title: String
        let systemImage: String

        var id: String {
            tab
        }
    }

    let title: String
    let entries: [Entry]

    static let dashboard = PageHub(title: "Dashboard", entries: [
        Entry(tab: TabKey.home, title: "Overview", systemImage: "house"),
        Entry(tab: TabKey.history, title: "History", systemImage: "clock.arrow.circlepath"),
        Entry(tab: TabKey.stats, title: "Stats", systemImage: "chart.bar"),
    ])

    static let create = PageHub(title: "Create", entries: [
        Entry(tab: TabKey.createAudiobook, title: "Audiobook", systemImage: "book"),
        Entry(tab: TabKey.createPodcast, title: "Podcast", systemImage: "waveform.and.mic"),
        Entry(tab: TabKey.createScripts, title: "Scripts", systemImage: "doc.text"),
    ])

    static let voices = PageHub(
        title: "Voices",
        entries: VoicesPage.allCases.map { Entry(tab: $0.tab, title: $0.title, systemImage: $0.icon) }
    )

    static func owning(_ tab: String?) -> PageHub? {
        let key = TabKey.canonical(tab)
        guard key != TabKey.createScriptEditor else { return nil }
        switch NavigationDrawerView.highlightedKey(for: key) {
        case TabKey.home: return dashboard
        case TabKey.createAudiobook: return create
        case VoicesPage.catalog.tab: return voices
        default: return nil
        }
    }

    func selectedKey(for tab: String?) -> String? {
        let key = TabKey.canonical(tab)
        return entries.first { $0.tab == key }?.tab
    }
}

extension EnvironmentValues {
    @Entry var pageHub: PageHub? = nil
}
