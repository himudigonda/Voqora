import Foundation

struct StatsAggregates: Equatable {
    let range: StatsRange
    let interval: DateInterval
    let previousInterval: DateInterval?
    let current: PeriodAggregate
    let previous: PeriodAggregate?
    let lifetime: PeriodAggregate
    let timeline: [TimelinePoint]
    let trend: [TimelinePoint]
    let hourWeekday: [[Double]]
    let readAloudHourWeekday: [[Double]]
    let audiobookHourWeekday: [[Double]]
    let dictationHourWeekday: [[Double]]
    let contributions: Contributions
    let currentStreak: Int
    let longestStreak: Int
    let recentWeek: [Bool]
    let engines: [EngineRow]
    let firstRecorded: Date?
    let dayCount: Int

    static let contributionWeeks = 26

    var trendUnit: Calendar.Component {
        range == .quarter ? .weekOfYear : range.bucket
    }

    var trendUnitName: String {
        switch trendUnit {
        case .day: "day"
        case .weekOfYear: "week"
        default: "month"
        }
    }

    var comparison: String? {
        previous == nil ? nil : range.comparisonLabel
    }

    var previousPeriodName: String? {
        previous == nil ? nil : range.previousPeriodName
    }

    func change(_ value: (PeriodAggregate) -> Double) -> Double? {
        Self.change(value(current), previous.map(value))
    }

    static func change(_ current: Double, _ previous: Double?) -> Double? {
        guard let previous, previous > 0 else { return nil }
        return (current - previous) / previous
    }

    var peakHour: Int? {
        guard let peak = current.hours.max(), peak > 0 else { return nil }
        return current.hours.firstIndex(of: peak)
    }

    var weekdayTotals: [Double] {
        hourWeekday.map { $0.reduce(0, +) }
    }

    var peakWeekday: Int? {
        let totals = weekdayTotals
        guard let peak = totals.max(), peak > 0 else { return nil }
        return totals.firstIndex(of: peak)
    }

    var hourWeekdayPeak: Double {
        hourWeekday.joined().max() ?? 0
    }

    var busiest: TimelinePoint? {
        timeline.filter { $0.totalMinutes > 0 }.max { $0.totalMinutes < $1.totalMinutes }
    }

    var enginesWithRealTime: [EngineRow] {
        engines.filter { $0.usage.realTimeFactor != nil }
    }

    var fastestEngine: EngineRow? {
        enginesWithRealTime.max { ($0.usage.realTimeFactor ?? 0) < ($1.usage.realTimeFactor ?? 0) }
    }

    var quickestStartEngine: EngineRow? {
        engines.filter { $0.usage.averageFirstAudioMs != nil }.min { ($0.usage.averageFirstAudioMs ?? 0) < ($1.usage.averageFirstAudioMs ?? 0) }
    }

    var engineSeries: [String] {
        engines.map(\.id)
    }

    static func make(ledger: UsageLedger, range: StatsRange, now: Date, calendar: Calendar) -> StatsAggregates {
        let interval = range.interval(endingAt: now, firstRecorded: ledger.firstRecorded, calendar: calendar)
        let previousInterval = range.previousInterval(before: interval, calendar: calendar)
        let dated = datedUsage(ledger, calendar: calendar)
        let days = Dictionary(
            dated.map { (calendar.startOfDay(for: $0.date), $0.day) },
            uniquingKeysWith: { _, latest in latest }
        )
        let periods = periodTotals(dated, interval: interval, previousInterval: previousInterval)
        let matrices = HourMatrices(dated.filter { $0.date >= interval.start && $0.date < interval.end }, calendar: calendar)
        let timeline = timelinePoints(dated, interval: interval, range: range, calendar: calendar)
        let streaks = Self.streaks(days: days, now: now, calendar: calendar)
        return StatsAggregates(
            range: range,
            interval: interval,
            previousInterval: previousInterval,
            current: periods.current,
            previous: periods.previous,
            lifetime: periods.lifetime,
            timeline: timeline,
            trend: trendPoints(timeline, range: range, calendar: calendar),
            hourWeekday: matrices.all,
            readAloudHourWeekday: matrices.readAloud,
            audiobookHourWeekday: matrices.audiobook,
            dictationHourWeekday: matrices.dictation,
            contributions: Contributions.make(days: days, weeks: contributionWeeks, now: now, calendar: calendar),
            currentStreak: streaks.current,
            longestStreak: streaks.longest,
            recentWeek: recentWeek(days: days, now: now, calendar: calendar),
            engines: engineRows(periods.current),
            firstRecorded: ledger.firstRecorded,
            dayCount: max(1, Int((interval.duration / 86400).rounded()))
        )
    }

    private static func datedUsage(_ ledger: UsageLedger, calendar: Calendar) -> [(date: Date, day: DayUsage)] {
        ledger.days
            .compactMap { key, day in UsageLedger.date(forKey: key, calendar: calendar).map { ($0, day) } }
            .sorted { $0.date < $1.date }
    }

    private struct PeriodTotals {
        let current: PeriodAggregate
        let previous: PeriodAggregate?
        let lifetime: PeriodAggregate
    }

    private static func periodTotals(
        _ dated: [(date: Date, day: DayUsage)],
        interval: DateInterval,
        previousInterval: DateInterval?
    ) -> PeriodTotals {
        var current = PeriodAggregate()
        var previous = previousInterval.map { _ in PeriodAggregate() }
        var lifetime = PeriodAggregate()
        for (date, day) in dated {
            lifetime.add(day)
            if let previousInterval, date >= previousInterval.start, date < previousInterval.end {
                previous?.add(day)
            }
            if date >= interval.start, date < interval.end {
                current.add(day)
            }
        }
        return PeriodTotals(current: current, previous: previous, lifetime: lifetime)
    }

    private static func timelinePoints(
        _ dated: [(date: Date, day: DayUsage)],
        interval: DateInterval,
        range: StatsRange,
        calendar: Calendar
    ) -> [TimelinePoint] {
        var points: [Date: TimelinePoint] = [:]
        for (date, day) in dated where date >= interval.start && date < interval.end {
            let bucket = calendar.start(of: range.bucket, for: date)
            points[bucket, default: TimelinePoint(date: bucket)].add(day)
        }
        var timeline: [TimelinePoint] = []
        var cursor = interval.start
        while cursor < interval.end {
            timeline.append(points[cursor] ?? TimelinePoint(date: cursor))
            cursor = calendar.shifting(cursor, range.bucket, 1)
        }
        return timeline
    }

    private static func trendPoints(_ timeline: [TimelinePoint], range: StatsRange, calendar: Calendar) -> [TimelinePoint] {
        let unit: Calendar.Component = range == .quarter ? .weekOfYear : range.bucket
        guard unit != range.bucket else { return timeline }
        var merged: [Date: TimelinePoint] = [:]
        for point in timeline {
            let start = calendar.start(of: unit, for: point.date)
            var bucket = merged[start] ?? TimelinePoint(date: start)
            bucket.absorb(point)
            merged[start] = bucket
        }
        return merged.values.sorted { $0.date < $1.date }
    }

    private static func engineRows(_ current: PeriodAggregate) -> [EngineRow] {
        let totalUses = max(1, current.speech.engines.values.reduce(0) { $0 + $1.uses })
        return current.speech.engines
            .filter { $0.value.uses > 0 || $0.value.failures > 0 }
            .map { EngineRow(id: $0.key, usage: $0.value, share: Double($0.value.uses) / Double(totalUses)) }
            .sorted { ($0.usage.uses, $1.id) > ($1.usage.uses, $0.id) }
    }

    private static func recentWeek(days: [Date: DayUsage], now: Date, calendar: Calendar) -> [Bool] {
        let today = calendar.startOfDay(for: now)
        return (0 ..< 7).reversed().map { offset -> Bool in
            let date = calendar.shifting(today, .day, -offset)
            return days[date]?.isActive ?? false
        }
    }

    private struct HourMatrices {
        private static let blank = Array(repeating: Array(repeating: 0.0, count: 24), count: 7)
        var all = blank
        var readAloud = blank
        var audiobook = blank
        var dictation = blank

        init(_ dated: [(date: Date, day: DayUsage)], calendar: Calendar) {
            for (date, day) in dated {
                let weekday = (calendar.component(.weekday, from: date) + 5) % 7
                let readAloudHours = day.readAloudHours
                let audiobookHours = day.audiobookHours
                for hour in 0 ..< 24 {
                    all[weekday][hour] += (day.hours[hour] + day.dictation.hours[hour]) / 60
                    readAloud[weekday][hour] += readAloudHours[hour] / 60
                    audiobook[weekday][hour] += audiobookHours[hour] / 60
                    dictation[weekday][hour] += day.dictation.hours[hour] / 60
                }
            }
        }
    }
}
