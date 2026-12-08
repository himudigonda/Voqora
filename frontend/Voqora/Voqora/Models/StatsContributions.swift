import Foundation

struct ContributionCell: Identifiable, Equatable {
    let week: Int
    let weekday: Int
    let date: Date
    let minutes: Double
    let level: Int
    let isFuture: Bool

    var id: Int {
        week * 7 + weekday
    }
}

struct MonthLabel: Equatable {
    let week: Int
    let text: String
}

struct Contributions: Equatable {
    var weeks = 0
    var cells: [ContributionCell] = []
    var monthLabels: [MonthLabel] = []
    var activeDays = 0

    static func level(minutes: Double, isActive: Bool, peak: Double) -> Int {
        guard isActive || minutes > 0 else { return 0 }
        guard peak > 0 else { return 1 }
        let fraction = minutes / peak
        if fraction > 0.75 {
            return 4
        }
        if fraction > 0.5 {
            return 3
        }
        if fraction > 0.25 {
            return 2
        }
        return 1
    }

    static func make(days: [Date: DayUsage], weeks: Int, now: Date, calendar: Calendar) -> Contributions {
        let grid = heatmap(days: days, weeks: weeks, now: now, calendar: calendar)
        let peak = grid.joined().filter { !$0.isFuture }.map(\.minutes).max() ?? 0
        var cells: [ContributionCell] = []
        var labels: [MonthLabel] = []
        var previousMonth: Int?
        var active = 0
        for (week, days) in grid.enumerated() {
            if let first = days.first {
                let month = calendar.component(.month, from: first.date)
                if month != previousMonth {
                    labels.append(MonthLabel(week: week, text: first.date.formatted(Date.FormatStyle(calendar: calendar).month(.abbreviated))))
                    previousMonth = month
                }
            }
            for (weekday, day) in days.enumerated() {
                let level = day.isFuture ? 0 : level(minutes: day.minutes, isActive: day.isActive, peak: peak)
                if level > 0 {
                    active += 1
                }
                cells.append(ContributionCell(week: week, weekday: weekday, date: day.date, minutes: day.minutes, level: level, isFuture: day.isFuture))
            }
        }
        if labels.count > 1, labels[1].week - labels[0].week < 3 {
            labels.removeFirst()
        }
        return Contributions(weeks: weeks, cells: cells, monthLabels: labels, activeDays: active)
    }

    static func heatmap(days: [Date: DayUsage], weeks: Int, now: Date, calendar: Calendar) -> [[HeatmapDay]] {
        let today = calendar.startOfDay(for: now)
        let weekday = (calendar.component(.weekday, from: today) + 5) % 7
        let thisMonday = calendar.shifting(today, .day, -weekday)
        let firstMonday = calendar.shifting(thisMonday, .weekOfYear, -(weeks - 1))
        return (0 ..< weeks).map { week in
            (0 ..< 7).map { offset in
                let date = calendar.shifting(firstMonday, .day, week * 7 + offset)
                let day = days[calendar.startOfDay(for: date)]
                return HeatmapDay(
                    date: date,
                    minutes: (day?.activeSeconds ?? 0) / 60,
                    isActive: day?.isActive ?? false,
                    isFuture: date > today
                )
            }
        }
    }
}

struct HeatmapDay: Identifiable, Equatable {
    let date: Date
    let minutes: Double
    let isActive: Bool
    let isFuture: Bool

    var id: Date {
        date
    }
}

extension [[Double]] {
    var matrixPeak: Double {
        joined().max() ?? 0
    }

    var weekdayRowTotals: [Double] {
        map { $0.reduce(0, +) }
    }

    var hourColumnTotals: [Double] {
        (0 ..< 24).map { hour in reduce(0) { $0 + $1[hour] } }
    }
}
