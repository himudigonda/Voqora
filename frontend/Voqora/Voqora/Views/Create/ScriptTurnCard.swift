import SwiftUI

struct ScriptTurnCard: View {
    struct Actions {
        let insertBelow: (PodcastTurn.ID) -> Void
        let delete: (PodcastTurn.ID) -> Void
        let move: (PodcastTurn.ID, Int) -> Void
        let setChapter: (PodcastTurn.ID, String?) -> Void
    }

    @Binding var turn: PodcastTurn
    let index: Int
    let speakers: [PodcastSpeaker]
    let issues: [PodcastScriptIssue]
    let isFirst: Bool
    let isLast: Bool
    let canInsert: Bool
    var focusedTurn: FocusState<PodcastTurn.ID?>.Binding
    let actions: Actions

    @EnvironmentObject var vm: DashboardViewModel
    @Environment(\.voqoraTheme) private var theme

    private var length: Int {
        PodcastLimits.length(of: turn.text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var speakerName: String {
        speakers.first { $0.id == turn.speakerID }?.name ?? "No speaker"
    }

    private var pauseLabel: String {
        "\(turn.pauseAfterSeconds.formatted(.number.precision(.fractionLength(1)))) s"
    }

    var body: some View {
        VoqoraCard {
            VStack(alignment: .leading, spacing: Theme.Space.item) {
                header
                if let section = turn.section {
                    StudioCapsuleField(
                        prompt: "Chapter title",
                        text: Binding(get: { section }, set: { turn.section = $0 }),
                        label: "Chapter title starting at turn \(index + 1)"
                    )
                }
                TextEditor(text: $turn.text)
                    .voqoraFont(.body)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .frame(minHeight: 84)
                    .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: Theme.Shape.md, style: .continuous))
                    .focused(focusedTurn, equals: turn.id)
                    .overlay(alignment: .topLeading) {
                        if turn.text.isEmpty {
                            Text("What does \(speakerName) say?")
                                .voqoraFont(.body)
                                .foregroundStyle(theme.onSurfaceMuted)
                                .padding(.horizontal, 15)
                                .padding(.top, 10)
                                .allowsHitTesting(false)
                        }
                    }
                    .accessibilityLabel("Turn \(index + 1) text")
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(issues, id: \.self) { issue in
                            StudioIssueLabel(message: issue.message)
                        }
                    }
                    Spacer(minLength: 0)
                    Text("\(length) / \(PodcastLimits.turnCharacters)")
                        .voqoraFont(.labelSmall)
                        .monospacedDigit()
                        .foregroundStyle(length > PodcastLimits.turnCharacters ? theme.danger : theme.onSurfaceMuted)
                        .accessibilityLabel("\(length) of \(PodcastLimits.turnCharacters) characters")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Turn \(index + 1), \(speakerName)")
        .accessibilityAction(named: "Move Up") { actions.move(turn.id, -1) }
        .accessibilityAction(named: "Move Down") { actions.move(turn.id, 1) }
        .contextMenu { menuItems }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Space.item) {
                turnBadge
                speakerMenu
                Spacer(minLength: 0)
                chapterChip
                pauseStepper
                optionsMenu
            }
            VStack(alignment: .leading, spacing: Theme.Space.item) {
                HStack(spacing: Theme.Space.item) {
                    turnBadge
                    speakerMenu
                    Spacer(minLength: 0)
                    chapterChip
                    optionsMenu
                }
                pauseStepper
            }
        }
    }

    private var turnBadge: some View {
        Text("\(index + 1)")
            .voqoraFont(.label)
            .monospacedDigit()
            .foregroundStyle(theme.onPrimaryContainer)
            .frame(width: 28, height: 28)
            .background(theme.primaryContainer, in: Circle())
            .accessibilityHidden(true)
    }

    private var chapterChip: some View {
        FilterChip(title: "Chapter", isSelected: turn.section != nil) {
            actions.setChapter(turn.id, turn.section == nil ? "" : nil)
        }
    }

    private var optionsMenu: some View {
        Menu {
            menuItems
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button)
        .buttonStyle(.voqoraIcon)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Turn options")
        .accessibilityLabel("Options for turn \(index + 1)")
    }

    private var speakerMenu: some View {
        Menu {
            ForEach(speakers) { speaker in
                Button {
                    turn.speakerID = speaker.id
                } label: {
                    if speaker.id == turn.speakerID {
                        Label(speaker.name.isEmpty ? "Unnamed speaker" : speaker.name, systemImage: "checkmark")
                    } else {
                        Text(speaker.name.isEmpty ? "Unnamed speaker" : speaker.name)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(speakers.contains { $0.id == turn.speakerID } ? (speakerName.isEmpty ? "Unnamed speaker" : speakerName) : "Choose a speaker")
                    .voqoraFont(.label)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(theme.onPrimaryContainer)
            .padding(.horizontal, 14)
            .frame(minHeight: 32)
            .background(theme.primaryContainer.opacity(0.65), in: Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Speaker for turn \(index + 1)")
    }

    private var pauseStepper: some View {
        HStack(spacing: 4) {
            Button {
                turn.pauseAfterSeconds = max(PodcastLimits.pauseSeconds.lowerBound, (turn.pauseAfterSeconds - 0.1).rounded(toPlaces: 1))
            } label: {
                Image(systemName: "minus")
            }
            .buttonStyle(.voqoraIcon)
            .disabled(turn.pauseAfterSeconds <= PodcastLimits.pauseSeconds.lowerBound)
            .accessibilityLabel("Shorter pause after turn \(index + 1)")
            Text("Pause \(pauseLabel)")
                .voqoraFont(.labelSmall)
                .monospacedDigit()
                .foregroundStyle(theme.onSurfaceVariant)
                .frame(minWidth: 70)
            Button {
                turn.pauseAfterSeconds = min(PodcastLimits.pauseSeconds.upperBound, (turn.pauseAfterSeconds + 0.1).rounded(toPlaces: 1))
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(.voqoraIcon)
            .disabled(turn.pauseAfterSeconds >= PodcastLimits.pauseSeconds.upperBound)
            .accessibilityLabel("Longer pause after turn \(index + 1)")
        }
        .help("Silence after this turn")
        .accessibilityElement(children: .contain)
        .accessibilityValue("\(pauseLabel)")
    }

    @ViewBuilder
    private var menuItems: some View {
        Button("Insert Turn Below") { actions.insertBelow(turn.id) }
            .disabled(!canInsert)
        if turn.section == nil {
            Button("Start Chapter Here") { actions.setChapter(turn.id, "") }
        } else {
            Button("Remove Chapter") { actions.setChapter(turn.id, nil) }
        }
        Divider()
        Button("Move Up") { actions.move(turn.id, -1) }
            .disabled(isFirst)
        Button("Move Down") { actions.move(turn.id, 1) }
            .disabled(isLast)
        Divider()
        Button("Delete Turn", role: .destructive) { actions.delete(turn.id) }
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let factor = pow(10.0, Double(places))
        return (self * factor).rounded() / factor
    }
}
