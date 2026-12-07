import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case permissions
    case appearance
    case speech
    case reading
    case audiobooks
    case dictation
    case engines
    case shortcuts
    case ai
    case integrations
    case privacy

    var id: String {
        rawValue
    }

    static var rail: [SettingsTab] {
        allCases.filter { $0.host == $0 }
    }

    var host: SettingsTab {
        switch self {
        case .permissions, .appearance: .general
        case .audiobooks: .speech
        case .integrations: .ai
        case .general, .speech, .reading, .dictation, .engines, .shortcuts, .ai, .privacy: self
        }
    }

    var title: String {
        switch self {
        case .general: "General"
        case .permissions: "Permissions"
        case .appearance: "Appearance"
        case .speech: "Voices"
        case .reading: "Reading Mode"
        case .audiobooks: "Audiobooks"
        case .dictation: "Dictation"
        case .engines: "Engines"
        case .shortcuts: "Shortcuts"
        case .ai: "AI & Integrations"
        case .integrations: "Integrations"
        case .privacy: "Privacy & Data"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .permissions: "lock.shield"
        case .appearance: "paintpalette"
        case .speech: "waveform"
        case .reading: "text.book.closed"
        case .audiobooks: "books.vertical"
        case .dictation: "mic"
        case .engines: "cpu"
        case .shortcuts: "keyboard"
        case .ai: "sparkles"
        case .integrations: "puzzlepiece.extension"
        case .privacy: "hand.raised"
        }
    }

    var summary: String {
        switch self {
        case .general: "Startup, updates and setup, plus appearance and macOS permissions."
        case .permissions: "What macOS lets Voqora do, and how to turn it on."
        case .appearance: "Theme, accent color, app icon and font."
        case .speech: "Voices for reading aloud, plus audiobook narration and export."
        case .reading: "How Reading Mode looks and scrolls."
        case .audiobooks: "Defaults for audiobooks you create."
        case .dictation: "Shortcut, language and what happens after you speak."
        case .engines: "Install and switch the speech engines that voice your audio."
        case .shortcuts: "Global keyboard shortcuts for reading and dictation."
        case .ai: "AI providers for cleanup and summaries, plus connections to other apps."
        case .integrations: "Connect Voqora to other apps and services."
        case .privacy: "Analytics, diagnostics and your data."
        }
    }
}

struct SettingsDetailView: View {
    let tab: SettingsTab

    var body: some View {
        CategoryRailHost(
            title: "Settings",
            items: SettingsTab.rail.map { CategoryRailItem(key: TabKey.settings($0), title: $0.title, symbol: $0.symbol) },
            selectedKey: TabKey.settings(tab.host)
        ) {
            page.id(tab)
        }
    }

    @ViewBuilder
    private var page: some View {
        switch tab {
        case .general, .permissions, .appearance: GeneralSettingsPage(focus: tab)
        case .speech, .audiobooks: SpeechSettingsPage(focus: tab)
        case .reading: ReadingSettingsPage()
        case .dictation: DictationSettingsPage()
        case .engines: EnginesSettingsPage()
        case .shortcuts: ShortcutsSettingsPage()
        case .ai, .integrations: AISettingsPage(focus: tab)
        case .privacy: PrivacySettingsPage()
        }
    }
}

struct HelpDetailView: View {
    @EnvironmentObject var vm: DashboardViewModel

    private static let items = [
        CategoryRailItem(key: TabKey.about, title: "About", symbol: "info.circle"),
        CategoryRailItem(key: TabKey.feedback, title: "Send Feedback", symbol: "bubble.left"),
    ]

    var body: some View {
        CategoryRailHost(title: "Help", items: Self.items, selectedKey: vm.selectedTab ?? TabKey.about) {
            if vm.selectedTab == TabKey.feedback {
                FeedbackView()
            } else {
                AboutView()
            }
        }
    }
}
