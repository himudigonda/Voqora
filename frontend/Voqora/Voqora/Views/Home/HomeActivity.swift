import SwiftUI

struct HomeThisWeek: View {
    @EnvironmentObject var vm: DashboardViewModel
    @EnvironmentObject var stats: UsageStatsStore

    var body: some View {
        let data = StatsAggregates.make(ledger: stats.ledger, range: .week, now: Date(), calendar: stats.calendar)
        if data.lifetime.hasActivity {
            let current = data.current
            VStack(alignment: .leading, spacing: Theme.Space.item) {
                HomeSectionHeader(title: "This week", actionTitle: "See stats") {
                    vm.selectedTab = TabKey.stats
                }
                AdaptiveGrid(minColumnWidth: 150, spacing: Theme.Space.item, maxColumns: 4) {
                    HomeMetricTile(title: "Time saved", value: StatsFormat.duration(current.totalSavedSeconds))
                    HomeMetricTile(title: "Listened", value: StatsFormat.duration(current.heardSeconds))
                    HomeMetricTile(title: "Dictations", value: StatsFormat.count(current.dictation.sessions))
                    HomeMetricTile(
                        title: "Current streak",
                        value: "\(data.currentStreak) \(data.currentStreak == 1 ? "day" : "days")"
                    )
                }
            }
        }
    }
}

private struct HomeMetricTile: View {
    @EnvironmentObject var vm: DashboardViewModel
    @Environment(\.voqoraTheme) private var theme
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.unit) {
            Text(title)
                .font(vm.font(.label))
                .foregroundStyle(theme.onSurfaceVariant)
            Text(value)
                .font(vm.font(.title).monospacedDigit())
                .foregroundStyle(theme.onSurface)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(Theme.Space.item + 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surfaceContainer, in: RoundedRectangle(cornerRadius: Theme.Shape.lg, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct HomeRecentSpeech: View {
    @EnvironmentObject var vm: DashboardViewModel
    @EnvironmentObject var history: HistoryManager

    static let limit = 5

    var body: some View {
        let entries = Array(history.history.prefix(Self.limit))
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.item) {
                HomeSectionHeader(title: "Recent", actionTitle: "Show all") {
                    vm.selectedTab = TabKey.history
                }
                ListGroup {
                    ForEach(entries) { entry in
                        HomeRecentSpeechRow(entry: entry)
                    }
                }
            }
        }
    }
}

private struct HomeRecentSpeechRow: View {
    @EnvironmentObject var vm: DashboardViewModel
    @Environment(\.voqoraTheme) private var theme
    let entry: HistoryEntry

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.item + 4) {
            Button {
                vm.replay(entry)
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(.voqoraIconTonal)
            .help("Play")
            .accessibilityLabel("Play")
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.text)
                    .font(vm.font(.body))
                    .foregroundStyle(theme.onSurface)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text("\(DashboardViewModel.voiceName(for: entry.voice)) · \(entry.timestamp.formatted(.relative(presentation: .named)))")
                    .font(vm.font(.bodySmall))
                    .foregroundStyle(theme.onSurfaceVariant)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 72)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surfaceContainer, in: RoundedRectangle(cornerRadius: Theme.Shape.md, style: .continuous))
    }
}
