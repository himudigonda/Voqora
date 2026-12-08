import SwiftUI

struct SpeakerStrip: View {
    @ObservedObject var editor: PodcastScriptEditor
    let issues: [PodcastScriptIssue]

    @Environment(\.voqoraTheme) private var theme
    @ObservedObject private var blendStore = VoiceBlendStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.item) {
            Text("Speakers")
                .voqoraFont(.titleSmall)
                .foregroundStyle(theme.primary)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            FlowLayout {
                ForEach(editor.script.speakers) { speaker in
                    SpeakerChip(editor: editor, speaker: speaker)
                }
                AssistChip(title: "Add Speaker", systemImage: "person.badge.plus") {
                    editor.addSpeaker(voice: suggestedVoice())
                }
                .disabled(!editor.canAddSpeaker)
            }
            ForEach(Array(editor.script.speakers.enumerated()), id: \.element.id) { index, _ in
                ForEach(issues.filter { $0.speakerIndex == index }, id: \.self) { issue in
                    StudioIssueLabel(message: issue.message)
                }
            }
            Text("Up to \(PodcastLimits.speakers.upperBound) speakers. Tap one to change the name or voice.")
                .voqoraFont(.bodySmall)
                .foregroundStyle(theme.onSurfaceVariant)
        }
    }

    private func suggestedVoice() -> String {
        let blends = blendStore.blends.map { PodcastVoiceBlend(id: $0.id, name: $0.name, lang: $0.lang) }
        return StudioVoiceCatalog.suggestedVoice(excluding: editor.script.speakers.map(\.voice), blends: blends)
    }
}

private struct SpeakerChip: View {
    @ObservedObject var editor: PodcastScriptEditor
    let speaker: PodcastSpeaker

    @EnvironmentObject var vm: DashboardViewModel
    @Environment(\.voqoraTheme) private var theme
    @ObservedObject private var blendStore = VoiceBlendStore.shared
    @State private var isEditing = false

    private var voiceName: String {
        VoicePickerCatalog.descriptor(forVoice: speaker.voice, blends: blendStore.blends).name
    }

    private var displayName: String {
        speaker.name.isEmpty ? "Unnamed" : speaker.name
    }

    var body: some View {
        Button {
            isEditing = true
        } label: {
            HStack(spacing: 10) {
                StudioVoiceAvatar(name: displayName, size: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text(displayName)
                        .voqoraFont(.label)
                        .foregroundStyle(theme.onSurface)
                        .lineLimit(1)
                    Text(voiceName)
                        .voqoraFont(.labelSmall)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .lineLimit(1)
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, 14)
            .frame(minHeight: 40)
            .background(theme.surfaceContainer, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(displayName), voice \(voiceName)")
        .accessibilityHint("Edit speaker")
        .popover(isPresented: $isEditing, arrowEdge: .bottom) {
            editor(for: speaker.id)
                .environmentObject(vm)
                .environment(\.voqoraTheme, theme)
        }
    }

    private func editor(for id: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.card) {
            StudioCapsuleField(prompt: "Speaker name", text: nameBinding(id), label: "Speaker name")
            VoicePickerCard(title: "Voice", voiceID: voiceBinding(id), scope: .podcast(nil))
            HStack {
                Text(turnCountLabel(for: id))
                    .voqoraFont(.bodySmall)
                    .foregroundStyle(theme.onSurfaceVariant)
                Spacer()
                if editor.canRemoveSpeaker {
                    Button("Remove Speaker") {
                        isEditing = false
                        editor.removeSpeaker(id: id)
                    }
                    .buttonStyle(.voqoraText)
                    .help("Their turns move to the first speaker.")
                }
            }
        }
        .padding(Theme.Space.card)
        .frame(width: 400)
        .background(theme.surfaceContainerHigh)
    }

    private func turnCountLabel(for speakerID: String) -> String {
        let count = editor.script.turns.count { $0.speakerID == speakerID }
        return "\(count) \(count == 1 ? "turn" : "turns")"
    }

    private func nameBinding(_ id: String) -> Binding<String> {
        Binding(
            get: { editor.script.speaker(withID: id)?.name ?? "" },
            set: { name in
                if let index = editor.script.speakers.firstIndex(where: { $0.id == id }) {
                    editor.script.speakers[index].name = name
                }
            }
        )
    }

    private func voiceBinding(_ id: String) -> Binding<String> {
        Binding(
            get: { editor.script.speaker(withID: id)?.voice ?? "" },
            set: { voice in
                if let index = editor.script.speakers.firstIndex(where: { $0.id == id }) {
                    editor.script.speakers[index].voice = voice
                }
            }
        )
    }
}
