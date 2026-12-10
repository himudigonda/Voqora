import SwiftUI

nonisolated enum DictationOutcomeTone: Equatable {
    case success
    case warning
    case danger

    static func resolve(_ outcome: DictationInsertionOutcome?, tidyFailed: Bool) -> DictationOutcomeTone {
        if outcome == .notInserted {
            return .danger
        }
        return tidyFailed ? .warning : .success
    }
}

nonisolated enum DictationHUDMetrics {
    static let barCount = 24
    static let minBarHeight: CGFloat = 4
    static let maxBarHeight: CGFloat = 24

    static func elapsed(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds))
        return String(format: "%02d:%02d", whole / 60, whole % 60)
    }

    static func rolling(_ levels: [Float], adding level: Float) -> [Float] {
        var next = levels
        if next.count >= barCount {
            next.removeFirst(next.count - barCount + 1)
        }
        next.append(min(1, max(0, level)))
        return next
    }

    static func barHeight(for level: Float) -> CGFloat {
        let shaped = CGFloat(Double(min(1, max(0, level))).squareRoot())
        return minBarHeight + (maxBarHeight - minBarHeight) * shaped
    }
}

nonisolated struct DictationHUDSizeKey: PreferenceKey {
    static let defaultValue = CGSize.zero

    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

struct DictationHUDView: View {
    @EnvironmentObject var vm: DashboardViewModel
    @EnvironmentObject var dictation: DictationController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var levels = Array(repeating: Float(0), count: DictationHUDMetrics.barCount)
    @State private var listeningSince: Date?

    private var theme: Theme {
        vm.theme
    }

    var body: some View {
        VStack(spacing: 8) {
            content
        }
        .fixedSize()
        .padding(DictationHUDLayout.shadowInset)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: DictationHUDSizeKey.self, value: proxy.size)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(Theme.Motion.selection, value: dictation.phase)
        .animation(Theme.Motion.hover, value: dictation.liveTranscript.isEmpty)
        .onChange(of: dictation.level) { _, level in
            guard dictation.phase == .listening else { return }
            levels = DictationHUDMetrics.rolling(levels, adding: level)
        }
        .onChange(of: dictation.phase) { _, phase in
            levels = Array(repeating: 0, count: DictationHUDMetrics.barCount)
            listeningSince = phase == .listening ? Date() : nil
        }
        .onAppear {
            if dictation.phase == .listening, listeningSince == nil {
                listeningSince = Date()
            }
        }
        .voqoraTheme()
    }

    @ViewBuilder
    private var content: some View {
        if dictation.phase == .idle, let issue = dictation.issue {
            messageCard {
                DictationMessageRow(
                    systemImage: "exclamationmark.triangle.fill",
                    tint: theme.warning,
                    message: issue.message,
                    settingsPane: issue.settingsPane
                )
            }
        } else if dictation.phase == .idle, let message = dictation.outcomeMessage {
            let tone = DictationOutcomeTone.resolve(dictation.outcome, tidyFailed: dictation.tidyFailure != nil)
            messageCard {
                DictationMessageRow(
                    systemImage: tone == .success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                    tint: outcomeTint(tone),
                    message: message,
                    settingsPane: dictation.outcome?.settingsPane
                )
            }
        } else if dictation.phase != .idle {
            preview
            pill
        }
    }

    private func outcomeTint(_ tone: DictationOutcomeTone) -> Color {
        switch tone {
        case .success: theme.success
        case .warning: theme.warning
        case .danger: theme.danger
        }
    }

    private func messageCard(@ViewBuilder _ row: () -> some View) -> some View {
        row()
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(width: DictationHUDLayout.cardWidth, alignment: .leading)
            .voqoraCardBackground(.elevated, radius: Theme.Shape.lg)
            .transition(.opacity)
    }

    @ViewBuilder
    private var preview: some View {
        if !dictation.liveTranscript.isEmpty {
            Text(dictation.liveTranscript)
                .font(vm.font(.bodySmall))
                .foregroundStyle(theme.onSurfaceVariant)
                .lineLimit(1)
                .truncationMode(.head)
                .frame(maxWidth: DictationHUDLayout.previewWidth)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .voqoraCardBackground(.elevated, radius: Theme.Shape.md)
                .transition(.opacity)
                .accessibilityLabel("Live transcript")
                .accessibilityValue(dictation.liveTranscript)
        } else if let model = DictationPreferences(defaults: .standard).engine.localModel, dictation.phase != .inserting {
            DictationLocalPlaceholder(phase: dictation.phase, models: .store(for: model))
        }
    }

    private var pill: some View {
        HStack(spacing: Theme.Space.item - 2) {
            DictationHUDButton(
                systemImage: "xmark",
                label: "Cancel dictation",
                fill: theme.surfaceContainerHigh,
                glyph: theme.onSurfaceVariant
            ) {
                await dictation.cancel()
            }
            center
                .frame(minWidth: 176)
            trailingButton
        }
        .padding(.horizontal, 8)
        .frame(height: DictationHUDLayout.pillHeight)
        .voqoraCardBackground(.elevated, radius: DictationHUDLayout.pillHeight / 2)
        .transition(.opacity)
    }

    @ViewBuilder
    private var trailingButton: some View {
        switch dictation.phase {
        case .listening, .preparing:
            DictationHUDButton(
                systemImage: "checkmark",
                label: "Finish dictation",
                fill: theme.primary,
                glyph: theme.onPrimary
            ) {
                await dictation.toggle()
            }
        case .inserting where dictation.isTidying:
            DictationHUDButton(
                systemImage: "forward.fill",
                label: "Skip tidying",
                fill: theme.primary,
                glyph: theme.onPrimary
            ) {
                await dictation.toggle()
            }
        case .idle, .finishing, .inserting:
            Color.clear.frame(width: DictationHUDButton.diameter, height: DictationHUDButton.diameter)
        }
    }

    @ViewBuilder
    private var center: some View {
        switch dictation.phase {
        case .listening:
            HStack(spacing: Theme.Space.item - 2) {
                DictationWaveform(levels: levels, color: theme.primary, isStatic: reduceMotion)
                if let listeningSince {
                    DictationElapsedLabel(since: listeningSince)
                        .font(vm.font(.labelSmall).monospacedDigit())
                        .foregroundStyle(theme.onSurfaceVariant)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(DictationStateLabel.title(for: .listening, isTidying: false))
        case .preparing:
            HStack(spacing: Theme.Space.item - 2) {
                DictationPulsingDot(color: theme.primary, isStatic: reduceMotion)
                Text("Starting…")
                    .font(vm.font(.labelSmall))
                    .foregroundStyle(theme.onSurfaceVariant)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        case .finishing, .inserting, .idle:
            HStack(spacing: Theme.Space.item - 2) {
                DictationShimmerBar(color: theme.primary, track: theme.outlineVariant, isStatic: reduceMotion)
                Text(DictationStateLabel.title(for: dictation.phase, isTidying: dictation.isTidying))
                    .font(vm.font(.labelSmall))
                    .foregroundStyle(theme.onSurfaceVariant)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        }
    }
}

private struct DictationHUDButton: View {
    static let diameter: CGFloat = 28

    let systemImage: String
    let label: String
    let fill: Color
    let glyph: Color
    let action: () async -> Void

    var body: some View {
        Button {
            Task { await action() }
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(glyph)
                .frame(width: Self.diameter, height: Self.diameter)
                .background(fill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct DictationLocalPlaceholder: View {
    @EnvironmentObject var vm: DashboardViewModel
    let phase: DictationPhase
    @ObservedObject var models: LocalSpeechModelStore

    var body: some View {
        if models.isPreparing {
            Text(DictationStateLabel.placeholder(for: phase, shortcut: DictationController.shortcutLabel, isWarmingUp: true))
                .font(vm.font(.bodySmall))
                .foregroundStyle(vm.theme.onSurfaceMuted)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .frame(width: DictationHUDLayout.previewWidth - 40)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .voqoraCardBackground(.elevated, radius: Theme.Shape.md)
                .transition(.opacity)
        }
    }
}

private struct DictationWaveform: View {
    let levels: [Float]
    let color: Color
    let isStatic: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(Array(levels.enumerated()), id: \.offset) { index, level in
                Capsule()
                    .fill(color.opacity(0.35 + 0.65 * Double(index) / Double(max(1, levels.count - 1))))
                    .frame(width: 3, height: isStatic ? 8 : DictationHUDMetrics.barHeight(for: level))
            }
        }
        .frame(height: DictationHUDMetrics.maxBarHeight)
        .animation(isStatic ? nil : Theme.Motion.hover, value: levels)
        .accessibilityHidden(true)
    }
}

private struct DictationElapsedLabel: View {
    let since: Date

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            Text(DictationHUDMetrics.elapsed(context.date.timeIntervalSince(since)))
        }
    }
}

private struct DictationPulsingDot: View {
    let color: Color
    let isStatic: Bool
    @State private var expanded = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 10, height: 10)
            .scaleEffect(expanded ? 1.2 : 0.8)
            .opacity(expanded ? 1 : 0.55)
            .onAppear {
                guard !isStatic else { return }
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                    expanded = true
                }
            }
            .accessibilityHidden(true)
    }
}

private struct DictationShimmerBar: View {
    private static let width: CGFloat = 56
    private static let highlight: CGFloat = 22

    let color: Color
    let track: Color
    let isStatic: Bool
    @State private var travelling = false

    var body: some View {
        Capsule()
            .fill(track)
            .frame(width: Self.width, height: 4)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(color)
                    .frame(width: Self.highlight, height: 4)
                    .offset(x: isStatic ? (Self.width - Self.highlight) / 2 : (travelling ? Self.width : -Self.highlight))
            }
            .clipShape(Capsule())
            .onAppear {
                guard !isStatic else { return }
                withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
                    travelling = true
                }
            }
            .accessibilityHidden(true)
    }
}

struct DictationMessageRow: View {
    @EnvironmentObject var vm: DashboardViewModel
    @EnvironmentObject var dictation: DictationController
    let systemImage: String
    let tint: Color
    let message: String
    let settingsPane: PrivacySettingsPane?

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.item + 4) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Space.item) {
                Text(message)
                    .font(vm.font(.body))
                    .foregroundStyle(vm.theme.onSurface)
                    .fixedSize(horizontal: false, vertical: true)
                if let settingsPane {
                    Button("Open System Settings") {
                        dictation.openSystemSettings(settingsPane)
                    }
                    .buttonStyle(.voqoraTonal)
                }
            }
            Spacer(minLength: 0)
            Button {
                dictation.dismissMessage()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(vm.theme.onSurfaceVariant)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
            .help("Dismiss")
        }
    }
}
