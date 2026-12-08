import SwiftUI

struct StatsTimeSavedCard: View {
    @EnvironmentObject var vm: DashboardViewModel
    let context: StatsContext
    let onSelect: (StatsProduct) -> Void

    var body: some View {
        let theme = context.theme
        let current = context.current
        let ink = theme.base.onPrimaryContainer
        VStack(alignment: .leading, spacing: Theme.Space.item) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: Theme.Space.card) {
                    headline(current: current, ink: ink)
                        .frame(width: 190, alignment: .leading)
                    readAloudSaving(current: current, ink: ink)
                    dictationSaving(current: current, ink: ink)
                }
                VStack(alignment: .leading, spacing: Theme.Space.item) {
                    headline(current: current, ink: ink)
                    HStack(alignment: .top, spacing: Theme.Space.card) {
                        readAloudSaving(current: current, ink: ink)
                            .frame(minWidth: 200)
                        dictationSaving(current: current, ink: ink)
                            .frame(minWidth: 200)
                    }
                }
                VStack(alignment: .leading, spacing: Theme.Space.item) {
                    headline(current: current, ink: ink)
                    readAloudSaving(current: current, ink: ink)
                    dictationSaving(current: current, ink: ink)
                }
            }
            definition(ink: ink)
        }
        .padding(.horizontal, Theme.Space.card)
        .padding(.vertical, Theme.Space.item + 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.base.primaryContainer.opacity(0.6), in: RoundedRectangle(cornerRadius: Theme.Shape.xl, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func definition(ink: Color) -> some View {
        (
            Text(StatsProduct.overview.definition)
                + Text(context.data.previousPeriodName.map { " Changes compare to the \($0)." } ?? "")
        )
        .font(vm.font(.bodySmall))
        .foregroundStyle(ink.opacity(0.75))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func headline(current: PeriodAggregate, ink: Color) -> some View {
        let change = context.data.change { $0.totalSavedSeconds }
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text("Time saved")
                    .font(vm.font(.label))
                    .foregroundStyle(ink.opacity(0.8))
                StatsHelpButton("How time saved is estimated", theme: context.theme) { formula }
            }
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.unit * 2) {
                Text(current.totalSavedSeconds >= 1 ? StatsFormat.duration(current.totalSavedSeconds) : "0m")
                    .font(vm.font(.display).monospacedDigit())
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let label = StatsFormat.change(change) {
                    StatsChangeChip(label: label, change: change ?? 0, theme: context.theme)
                        .fixedSize()
                }
            }
            Text(StatsFormat.rangeCaption(context.data.interval, range: context.data.range))
                .font(vm.font(.bodySmall))
                .foregroundStyle(ink.opacity(0.7))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Time saved, \(StatsFormat.duration(current.totalSavedSeconds))\(StatsFormat.change(change).map { ", \($0) \(context.data.comparison ?? "")" } ?? "")")
    }

    private func readAloudSaving(current: PeriodAggregate, ink: Color) -> some View {
        saving(
            SavingModel(
                product: .readAloud,
                wouldTake: current.readingEquivalentSeconds,
                took: current.speechSeconds,
                saved: current.listeningSavedSeconds,
                wouldTakeLabel: "Reading \(StatsFormat.count(current.speechWords)) words",
                tookLabel: "Listening",
                isEmpty: current.speechWords == 0,
                emptyText: "Read some text aloud to see this."
            ),
            ink: ink
        )
    }

    private func dictationSaving(current: PeriodAggregate, ink: Color) -> some View {
        saving(
            SavingModel(
                product: .dictation,
                wouldTake: current.typingEquivalentSeconds,
                took: current.dictation.seconds,
                saved: current.dictationSavedSeconds,
                wouldTakeLabel: "Typing \(StatsFormat.count(current.dictation.timedWords)) words",
                tookLabel: "Dictating",
                isEmpty: current.dictation.timedWords == 0,
                emptyText: "Dictate a note to see this."
            ),
            ink: ink
        )
    }

    private struct SavingModel {
        let product: StatsProduct
        let wouldTake: Double
        let took: Double
        let saved: Double
        let wouldTakeLabel: String
        let tookLabel: String
        let isEmpty: Bool
        let emptyText: String
    }

    private func savingCaption(_ model: SavingModel) -> String {
        if model.saved >= 60 {
            return "saved \(StatsFormat.duration(model.saved))"
        }
        return model.took - model.wouldTake >= 60 ? "took longer" : "about even"
    }

    private func saving(_ model: SavingModel, ink: Color) -> some View {
        let peak = max(model.wouldTake, model.took, 1)
        let tint = model.product.tint(in: context.theme)
        return Button {
            onSelect(model.product)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: model.product.icon)
                        .font(vm.font(.labelSmall))
                        .foregroundStyle(tint)
                        .frame(width: 22, height: 22)
                        .background(tint.opacity(0.22), in: Circle())
                        .accessibilityHidden(true)
                    Text(model.product.title)
                        .font(vm.font(.label))
                    Spacer(minLength: 8)
                    if !model.isEmpty {
                        Text(savingCaption(model))
                            .font(vm.font(.label).monospacedDigit())
                    }
                    Image(systemName: "chevron.right")
                        .font(vm.font(.labelSmall))
                        .foregroundStyle(ink.opacity(0.5))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(ink)
                if model.isEmpty {
                    Text(model.emptyText)
                        .font(vm.font(.bodySmall))
                        .foregroundStyle(ink.opacity(0.7))
                        .padding(.vertical, Theme.Space.unit * 2)
                } else {
                    comparisonBar(label: model.wouldTakeLabel, value: model.wouldTake, fraction: model.wouldTake / peak, fill: ink.opacity(0.32), ink: ink)
                    comparisonBar(label: model.tookLabel, value: model.took, fraction: model.took / peak, fill: tint, ink: ink)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(model.product.title)")
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens \(model.product.title)")
    }

    private func comparisonBar(label: String, value: Double, fraction: Double, fill: Color, ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label)
                    .font(vm.font(.bodySmall))
                    .foregroundStyle(ink.opacity(0.85))
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(StatsFormat.duration(value))
                    .font(vm.font(.bodySmall).monospacedDigit())
                    .foregroundStyle(ink)
            }
            StatsShareBar(fraction: fraction, tint: fill, track: ink.opacity(0.1))
        }
    }

    private var formula: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How time saved is estimated")
                .font(vm.font(.titleSmall))
                .foregroundStyle(context.theme.text)
            formulaLine(
                "Read Aloud",
                "Words read aloud ÷ \(Int(StatsAssumptions.readingWordsPerMinute)) words per minute (average silent reading speed), minus the audio time you listened."
            )
            formulaLine(
                "Dictation",
                "Dictated words ÷ \(Int(StatsAssumptions.typingWordsPerMinute)) words per minute (average typing speed), minus the time you spent speaking. Only timed sessions count."
            )
            Text("Each total is never below zero. Audiobook listening isn't included because Voqora doesn't track the words in those hours.")
                .font(vm.font(.bodySmall))
                .foregroundStyle(context.theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func formulaLine(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(vm.font(.label))
                .foregroundStyle(context.theme.text)
            Text(text)
                .font(vm.font(.bodySmall))
                .foregroundStyle(context.theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
