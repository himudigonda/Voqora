import SwiftUI

struct ScriptEditorView: View {
    @EnvironmentObject var vm: DashboardViewModel
    @EnvironmentObject var studio: StudioViewModel
    @ObservedObject var editor: PodcastScriptEditor
    @Environment(\.voqoraTheme) private var theme
    @FocusState private var focusedTurn: PodcastTurn.ID?

    private var isRendered: Bool {
        if case .rendered = editor.renderState {
            return true
        }
        return false
    }

    var body: some View {
        let issues = editor.issues
        PageScaffold(
            title: "Edit Script",
            subtitle: "\(summary) · \(saveStatus)",
            accessory: { actions }
        ) {
            VStack(alignment: .leading, spacing: Theme.Space.section) {
                if let notice = editor.notice {
                    SettingsNoticeRow(text: notice, kind: .info, systemImage: "info.circle.fill", onDismiss: {
                        editor.notice = nil
                    })
                }
                ScriptRenderStatus(editor: editor, issues: issues)
                titleField
                SpeakerStrip(editor: editor, issues: issues)
                turnsSection(issues: issues)
            }
        }
        .backButton("Scripts") {
            studio.closeEditor()
            vm.selectedTab = TabKey.createScripts
        }
        .onDisappear {
            if editor.hasUnsavedChanges {
                editor.save()
            }
        }
    }

    private var summary: String {
        let minutes = max(1, Int((editor.script.estimatedAudioSeconds / 60).rounded()))
        let speakers = editor.script.speakers.count
        return "\(speakers) \(speakers == 1 ? "speaker" : "speakers") · about \(minutes) min of audio"
    }

    private var saveStatus: String {
        editor.storageError ?? (editor.hasUnsavedChanges ? "Editing…" : "Saved on this Mac")
    }

    private var actions: some View {
        HStack(spacing: Theme.Space.item) {
            Button {
                editor.save()
            } label: {
                Label("Save", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.voqoraTonal)
            .keyboardShortcut("s", modifiers: .command)
            .help("Save this script on your Mac (Command-S)")
            if isRendered {
                Button("Show in Library") { vm.showLibrary() }
                    .buttonStyle(.voqoraTonal)
            }
            Button {
                Task { await editor.render() }
            } label: {
                if editor.renderState == .rendering {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Starting…")
                    }
                } else {
                    Text(isRendered ? "Render Again" : "Render Podcast")
                }
            }
            .buttonStyle(.voqoraFilled)
            .keyboardShortcut("r", modifiers: .command)
            .disabled(!editor.canRender)
            .help("Narrate this script and add it to your Library (Command-R)")
        }
    }

    private var titleField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Title")
                .voqoraFont(.label)
                .foregroundStyle(theme.onSurfaceVariant)
            TextField("Title", text: $editor.script.title)
                .textFieldStyle(.plain)
                .voqoraFont(.headline)
                .foregroundStyle(theme.onSurface)
                .padding(.horizontal, 20)
                .frame(height: 56)
                .background(theme.surfaceContainer, in: RoundedRectangle(cornerRadius: Theme.Shape.lg, style: .continuous))
                .accessibilityLabel("Script title")
        }
    }

    private func turnsSection(issues: [PodcastScriptIssue]) -> some View {
        let issuesByTurn = PodcastScriptValidator.issuesByTurn(issues)
        return VStack(alignment: .leading, spacing: Theme.Space.item) {
            Text("Script · \(editor.script.turns.count) of \(PodcastLimits.turns.upperBound) turns")
                .voqoraFont(.titleSmall)
                .foregroundStyle(theme.primary)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            LazyVStack(alignment: .leading, spacing: Theme.Space.item) {
                ForEach(Array(editor.script.turns.enumerated()), id: \.element.id) { index, turn in
                    ScriptTurnCard(
                        turn: turnBinding(at: index, fallback: turn),
                        index: index,
                        speakers: editor.script.speakers,
                        issues: issuesByTurn[index] ?? [],
                        isFirst: index == 0,
                        isLast: index == editor.script.turns.count - 1,
                        canInsert: editor.canAddTurn,
                        focusedTurn: $focusedTurn,
                        actions: turnActions
                    )
                }
            }
            Button {
                focusedTurn = editor.insertTurn(after: editor.script.turns.last?.id)
            } label: {
                Label("Add Turn", systemImage: "plus")
            }
            .buttonStyle(.voqoraTonal)
            .disabled(!editor.canAddTurn)
        }
    }

    private var turnActions: ScriptTurnCard.Actions {
        ScriptTurnCard.Actions(
            insertBelow: { id in focusedTurn = editor.insertTurn(after: id) },
            delete: { id in
                if focusedTurn == id {
                    focusedTurn = nil
                }
                editor.deleteTurn(id)
            },
            move: { id, offset in editor.moveTurn(id, by: offset) },
            setChapter: { id, title in editor.setChapter(title, forTurn: id) }
        )
    }

    private func turnBinding(at index: Int, fallback: PodcastTurn) -> Binding<PodcastTurn> {
        Binding(
            get: { editor.script.turns.indices.contains(index) ? editor.script.turns[index] : fallback },
            set: { updated in
                guard editor.script.turns.indices.contains(index), editor.script.turns[index].id == updated.id else { return }
                editor.script.turns[index] = updated
            }
        )
    }
}
