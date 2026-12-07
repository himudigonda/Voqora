import Foundation

enum StatsRange: String, CaseIterable, Identifiable {
    case week
    case month
    case quarter
    case year
    case all

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .week: "7 Days"
        case .month: "30 Days"
        case .quarter: "90 Days"
        case .year: "Year"
        case .all: "All"
        }
    }

    var shortTitle: String {
        switch self {
        case .week: "7D"
        case .month: "30D"
        case .quarter: "90D"
        case .year: "1Y"
        case .all: "All"
        }
    }

    var phrase: String {
        switch self {
        case .week: "the past 7 days"
        case .month: "the past 30 days"
        case .quarter: "the past 90 days"
        case .year: "the past 12 months"
        case .all: "all recorded time"
        }
    }

    var narrativeLead: String {
        switch self {
        case .week: "Over the past 7 days"
        case .month: "Over the past 30 days"
        case .quarter: "Over the past 90 days"
        case .year: "Over the past 12 months"
        case .all: "Overall"
        }
    }

    var previousPeriodName: String? {
        switch self {
        case .week: "previous 7 days"
        case .month: "previous 30 days"
        case .quarter: "previous 90 days"
        case .year: "previous 12 months"
        case .all: nil
        }
    }

    var comparisonLabel: String? {
        previousPeriodName.map { "vs \($0)" }
    }

    var bucket: Calendar.Component {
        switch self {
        case .week, .month, .quarter: .day
        case .year, .all: .month
        }
    }

    func interval(endingAt now: Date, firstRecorded: Date?, calendar: Calendar) -> DateInterval {
        let end = calendar.shifting(calendar.startOfDay(for: now), .day, 1)
        let currentMonthStart = calendar.start(of: .month, for: now)
        let start: Date = switch self {
        case .week:
            calendar.shifting(end, .day, -7)
        case .month:
            calendar.shifting(end, .day, -30)
        case .quarter:
            calendar.shifting(end, .day, -90)
        case .year:
            calendar.shifting(currentMonthStart, .month, -11)
        case .all:
            min(
                calendar.start(of: .month, for: firstRecorded ?? now),
                calendar.shifting(currentMonthStart, .month, -5)
            )
        }
        return DateInterval(start: min(start, end), end: end)
    }

    func previousInterval(before interval: DateInterval, calendar: Calendar) -> DateInterval? {
        switch self {
        case .week:
            DateInterval(start: calendar.shifting(interval.start, .day, -7), end: interval.start)
        case .month:
            DateInterval(start: calendar.shifting(interval.start, .day, -30), end: interval.start)
        case .quarter:
            DateInterval(start: calendar.shifting(interval.start, .day, -90), end: interval.start)
        case .year:
            DateInterval(start: calendar.shifting(interval.start, .month, -12), end: interval.start)
        case .all:
            nil
        }
    }
}

extension Calendar {
    func shifting(_ date: Date, _ component: Component, _ value: Int) -> Date {
        self.date(byAdding: component, value: value, to: date)
            ?? date.addingTimeInterval(Double(value) * Self.approximateSeconds(component))
    }

    func start(of component: Component, for date: Date) -> Date {
        dateInterval(of: component, for: date)?.start ?? startOfDay(for: date)
    }

    private static func approximateSeconds(_ component: Component) -> TimeInterval {
        switch component {
        case .month: 30 * 86400
        case .weekOfYear: 7 * 86400
        default: 86400
        }
    }
}

struct LibraryStats: Equatable {
    var books = 0
    var ready = 0
    var inProgress = 0
    var pages = 0
    var words = 0
    var audioSeconds: Double = 0
    var processingSeconds: Double = 0
    var cleanupCostUsd: Double = 0
    var tokens = 0
    var cleanedBooks = 0
    var longest: (title: String, seconds: Double)?
    var voices: [String: Int] = [:]

    static func == (lhs: LibraryStats, rhs: LibraryStats) -> Bool {
        lhs.books == rhs.books && lhs.ready == rhs.ready && lhs.pages == rhs.pages && lhs.words == rhs.words
            && lhs.audioSeconds == rhs.audioSeconds && lhs.cleanupCostUsd == rhs.cleanupCostUsd
            && lhs.tokens == rhs.tokens && lhs.longest?.title == rhs.longest?.title
    }

    init() {}

    init(books library: [Audiobook]) {
        books = library.count
        for book in library {
            pages += book.pageCount
            if book.displayStatus.isReady {
                ready += 1
            } else if book.displayStatus.isProcessing {
                inProgress += 1
            }
            if let actual = book.actual {
                words += actual.words
                processingSeconds += actual.processingSeconds
                tokens += actual.tokensUsed
                cleanupCostUsd += actual.costUsd
            } else if let estimated = book.estimated {
                words += book.displayStatus.isReady ? estimated.words : 0
            }
            if book.requiresLLMCleanup, book.actual != nil {
                cleanedBooks += 1
            }
            audioSeconds += book.totalAudioSeconds
            if book.totalAudioSeconds > (longest?.seconds ?? 0) {
                longest = (book.displayTitle, book.totalAudioSeconds)
            }
            voices[book.voice, default: 0] += 1
        }
    }
}
