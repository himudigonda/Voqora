import AppKit
import KeyboardShortcuts
import SwiftUI

struct DictationView: View {
    @EnvironmentObject var vm: DashboardViewModel
    @EnvironmentObject var dictation: DictationController
    @EnvironmentObject var transcripts: DictationTranscriptStore
    @ObservedObject private var permissions = PermissionsService.shared
    @Environment(\.voqoraTheme) private var theme
    @AppStorage(DictationPreferences.localeKey) private var localeIdentifier = ""
    @State private var searchText = ""
    @State private var confirmingClear = false
    @State private var microphone = DictationPermissionStatus.granted
    @State private var speechRecognition = DictationPermissionStatus.granted

    private var gaps: [DictationAccessGap] {
        DictationAccessGaps.make(microphone: microphone, speechRecognition: speechRecognition, accessibilityGranted: permissions.accessibilityGranted)
    }

    private var languageLabel: String {
        localeIdentifier.isEmpty ? "System language" : (Locale.current.localizedString(forIdentifier: localeIdentifier) ?? localeIdentifier)
    }

    @State private var dismissedIssue: DictationIssue?

    var body: some View {
        let matches = DictationTranscriptStore.matching(transcripts.transcripts, query: searchText)
        PageScaffold(
            title: "Dictation",
            subtitle: "Speak in any app and Voqora types what you said at your cursor."
        ) {
            DictationHeroCard(languageLabel: languageLabel) {
                vm.selectedTab = TabKey.settings(.dictation)
            }
            if !gaps.isEmpty {
                DictationPermissionCard(gaps: gaps, permissions: permissions)
            }
            if dictation.phase == .idle, let issue = dictation.issue, issue.settingsPane == nil, issue != dismissedIssue {
                SettingsNoticeRow(text: issue.message, kind: .warning, onDismiss: { dismissedIssue = issue })
            }
            transcriptSection(matches)
        }
        .navigationTitle("Dictation")
        .onAppear(perform: refreshAccess)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshAccess() }
        .onChange(of: dictation.phase) { _, _ in refreshAccess() }
        .onChange(of: dictation.issue) { _, issue in
            if issue == nil {
                dismissedIssue = nil
            }
            refreshAccess()
        }
        .confirmationDialog("Clear Transcripts?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear Transcripts", role: .destructive) { transcripts.clear() }
        } message: {
            Text("This removes every saved dictation transcript from this Mac.")
        }
    }

    private func refreshAccess() {
        let authorizer = SystemDictationAuthorizer()
        microphone = authorizer.microphoneStatus()
        speechRecognition = authorizer.speechRecognitionStatus()
        permissions.refreshAccessibility()
    }

    private func transcriptSection(_ matches: [DictationTranscript]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.item) {
            HStack(spacing: Theme.Space.item) {
                Text("Recent transcripts")
                    .font(vm.font(.title))
                    .foregroundStyle(theme.onSurface)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Theme.Space.item)
                SearchField(text: $searchText, prompt: "Search transcripts")
                    .frame(minWidth: 140, maxWidth: 240)
                PageActionsMenu {
                    Button("Clear Transcripts…", role: .destructive) { confirmingClear = true }
                        .disabled(transcripts.transcripts.isEmpty)
                }
            }
            if let persistenceError = transcripts.persistenceError {
                SettingsNoticeRow(text: persistenceError, kind: .warning, actionTitle: "Try Again", action: { transcripts.retryPersistence() })
            }
            if matches.isEmpty {
                EmptyStateView(
                    symbol: transcripts.transcripts.isEmpty ? "text.quote" : "magnifyingglass",
                    title: transcripts.transcripts.isEmpty ? "No transcripts yet" : "No matches",
                    message: emptyMessage
                )
            } else {
                ListGroup {
                    ForEach(matches) { transcript in
                        DictationTranscriptRow(transcript: transcript)
                    }
                }
            }
        }
    }

    private var emptyMessage: String {
        guard transcripts.transcripts.isEmpty else {
            return "No transcripts match “\(searchText)”."
        }
        return "What you dictate appears here. Voqora keeps the last \(DictationTranscriptStore.capacity) transcripts on this Mac."
    }
}

private struct DictationHeroCard: View {
    @EnvironmentObject var vm: DashboardViewModel
    @EnvironmentObject var dictation: DictationController
    @Environment(\.voqoraTheme) private var theme
    let languageLabel: String
    let openSettings: () -> Void

    private var keycaps: [String] {
        DictationStateLabel.keycaps(from: KeyboardShortcuts.getShortcut(for: .toggleDictation).map { "\($0)" })
    }

    private var isActive: Bool {
        dictation.phase != .idle
    }

    private var shortcutBlock: some View {
        VStack(alignment: .leading, spacing: Theme.Space.item) {
            Text("Your shortcut")
                .font(vm.font(.label))
                .foregroundStyle(theme.onSurfaceVariant)
            HStack(spacing: 8) {
                if keycaps.isEmpty {
                    Text("Not set")
                        .font(vm.font(.title))
                        .foregroundStyle(theme.onSurfaceMuted)
                }
                ForEach(Array(keycaps.enumerated()), id: \.offset) { _, key in
                    Keycap(label: key)
                }
            }
            Text("Try it: click into any text field, press the shortcut, say something, then press it again.")
                .font(vm.font(.bodySmall))
                .foregroundStyle(theme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func statusBlock(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: Theme.Space.item) {
            HStack(spacing: 8) {
                Circle()
                    .fill(isActive ? theme.primary : theme.success)
                    .frame(width: 10, height: 10)
                Text(DictationStateLabel.title(for: dictation.phase, isTidying: dictation.isTidying))
                    .font(vm.font(.title))
                    .foregroundStyle(theme.onSurface)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            StatusChip(text: languageLabel, kind: .info, systemImage: "globe")
            Button(action: openSettings) {
                Label("Dictation settings", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.voqoraTonal)
        }
    }

    var body: some View {
        VoqoraCard {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: Theme.Space.section) {
                    shortcutBlock
                    Spacer(minLength: Theme.Space.card)
                    statusBlock(alignment: .trailing)
                }
                VStack(alignment: .leading, spacing: Theme.Space.card) {
                    shortcutBlock
                    statusBlock(alignment: .leading)
                }
            }
        }
    }
}

private struct Keycap: View {
    let label: String

    @EnvironmentObject var vm: DashboardViewModel
    @Environment(\.voqoraTheme) private var theme

    var body: some View {
        Text(label)
            .font(vm.appFont(size: label.count > 1 ? 18 : 28, weight: .semibold))
            .foregroundStyle(theme.onPrimaryContainer)
            .frame(minWidth: 56, minHeight: 56)
            .padding(.horizontal, label.count > 1 ? 10 : 0)
            .background(theme.primaryContainer, in: RoundedRectangle(cornerRadius: Theme.Shape.md, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 0, y: 2)
            .accessibilityHidden(true)
    }
}

private struct DictationPermissionCard: View {
    @EnvironmentObject var vm: DashboardViewModel
    @Environment(\.voqoraTheme) private var theme
    let gaps: [DictationAccessGap]
    @ObservedObject var permissions: PermissionsService

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.item) {
            Label("Dictation needs a little access", systemImage: "lock.shield")
                .font(vm.font(.titleSmall))
                .foregroundStyle(theme.onSurface)
            VStack(spacing: Theme.Space.listGap) {
                ForEach(gaps) { gap in
                    DictationGapRow(gap: gap, actionTitle: actionTitle(for: gap)) { open(gap) }
                }
            }
            .padding(Theme.Space.listGap)
            .background(theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.Shape.lg, style: .continuous))
        }
    }

    private func actionTitle(for gap: DictationAccessGap) -> String {
        gap.pane == .accessibility ? "Allow Accessibility" : "Open System Settings"
    }

    private func open(_ gap: DictationAccessGap) {
        if gap.pane == .accessibility {
            permissions.requestAccessibility()
        } else if let url = gap.pane.url {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct DictationGapRow: View {
    @EnvironmentObject var vm: DashboardViewModel
    @Environment(\.voqoraTheme) private var theme
    let gap: DictationAccessGap
    let actionTitle: String
    let action: () -> Void

    private var texts: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(gap.title)
                .font(vm.font(.body))
                .foregroundStyle(theme.onSurface)
            Text(gap.detail)
                .font(vm.font(.bodySmall))
                .foregroundStyle(theme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var button: some View {
        Button(actionTitle, action: action)
            .buttonStyle(.voqoraFilled)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            ListItemIcon(systemImage: "exclamationmark.triangle", tint: theme.warning)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    texts
                    Spacer(minLength: 12)
                    button
                }
                VStack(alignment: .leading, spacing: 10) {
                    texts
                    button
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surfaceContainer, in: RoundedRectangle(cornerRadius: Theme.Shape.md, style: .continuous))
    }
}

struct DictationTranscriptRow: View {
    @EnvironmentObject var vm: DashboardViewModel
    @EnvironmentObject var transcripts: DictationTranscriptStore
    @Environment(\.voqoraTheme) private var theme
    let transcript: DictationTranscript
    @State private var isHovering = false
    @State private var isExpanded = false

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.item + 4) {
            VStack(alignment: .leading, spacing: 4) {
                Text(transcript.createdAt, format: .dateTime.month().day().hour().minute())
                    .font(vm.font(.bodySmall))
                    .foregroundStyle(theme.onSurfaceVariant)
                Text(transcript.text)
                    .font(vm.font(.body))
                    .foregroundStyle(theme.onSurface)
                    .lineLimit(isExpanded ? nil : 3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { isExpanded.toggle() }
                    .help(isExpanded ? "Show less" : "Show full transcript")
                    .accessibilityAction(named: isExpanded ? "Show less" : "Show full transcript") { isExpanded.toggle() }
            }
            Button(action: copy) {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.voqoraIcon)
            .help("Copy")
            .accessibilityLabel("Copy transcript")
            Button { transcripts.delete(transcript) } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.voqoraIcon)
            .help("Delete")
            .accessibilityLabel("Delete transcript")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isHovering ? theme.surfaceContainerHigh : theme.surfaceContainer,
            in: RoundedRectangle(cornerRadius: Theme.Shape.md, style: .continuous)
        )
        .animation(Theme.Motion.hover, value: isHovering)
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Copy", action: copy)
            Divider()
            Button("Delete", role: .destructive) { transcripts.delete(transcript) }
        }
    }

    private func copy() {
        SystemPasteboard().write(transcript.text, transient: false)
    }
}
