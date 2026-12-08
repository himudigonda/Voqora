import SwiftUI

struct StatsStreakCard: View {
    @EnvironmentObject var vm: DashboardViewModel
    let context: StatsContext

    var body: some View {
        let theme = context.theme
        let data = context.data
        StatsCard("Streak", subtitle: "Days in a row with any activity", theme: theme) {
            HStack(alignment: .firstTextBaseline, spacing: 28) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(data.currentStreak > 0 ? theme.accent : theme.tertiaryText)
                            .accessibilityHidden(true)
                        Text("\(data.currentStreak)")
                            .font(vm.font(.display).monospacedDigit())
                            .foregroundStyle(theme.text)
                            .contentTransition(.numericText())
                        Text(data.currentStreak == 1 ? "day" : "days")
                            .font(vm.font(.label))
                            .foregroundStyle(theme.secondaryText)
                    }
                    Text("Current streak")
                        .font(vm.font(.bodySmall))
                        .foregroundStyle(theme.tertiaryText)
                }
                StatsMiniStat(label: "Longest", value: "\(data.longestStreak)d", detail: nil, theme: theme)
                StatsMiniStat(label: "Active days", value: "\(data.lifetime.activeDays)", detail: "all time", theme: theme)
            }
            HStack(spacing: 8) {
                ForEach(Array(zip(0..., data.recentWeek)), id: \.0) { index, active in
                    VStack(spacing: 5) {
                        Circle()
                            .fill(active ? theme.accent : theme.emptyCell)
                            .frame(width: 26, height: 26)
                            .overlay {
                                if active {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(theme.base.onPrimary)
                                }
                            }
                        Text(dayLetter(offset: 6 - index))
                            .font(vm.font(.bodySmall))
                            .foregroundStyle(theme.tertiaryText)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Last 7 days: \(data.recentWeek.filter(\.self).count) active")
            if data.currentStreak > 0, data.currentStreak == data.longestStreak {
                Label("Personal best", systemImage: "trophy.fill")
                    .font(vm.font(.bodySmall))
                    .foregroundStyle(theme.accent)
            }
        }
    }

    private func dayLetter(offset: Int) -> String {
        let date = context.calendar.date(byAdding: .day, value: -offset, to: Date()) ?? Date()
        return date.formatted(Date.FormatStyle(calendar: context.calendar).weekday(.narrow))
    }
}
