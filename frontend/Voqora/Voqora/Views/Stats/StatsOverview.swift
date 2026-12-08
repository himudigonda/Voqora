import SwiftUI

struct StatsOverviewSection: View {
    let context: StatsContext
    let onSelect: (StatsProduct) -> Void

    private enum Lens: String, StatsLens {
        case activity
        case calendar
        case rhythm
        case summary

        var title: String {
            switch self {
            case .activity: "Activity"
            case .calendar: "Calendar"
            case .rhythm: "Rhythm"
            case .summary: "Summary"
            }
        }

        var icon: String {
            switch self {
            case .activity: "chart.xyaxis.line"
            case .calendar: "calendar"
            case .rhythm: "clock.fill"
            case .summary: "text.alignleft"
            }
        }

        var subtitle: String {
            switch self {
            case .activity: ""
            case .calendar: "Your streak and the days you showed up"
            case .rhythm: "When you use Voqora"
            case .summary: "This period in a few sentences"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.item) {
            StatsTimeSavedCard(context: context, onSelect: onSelect)
            StatsLensCard(context: context) { (lens: Lens) in
                switch lens {
                case .activity:
                    StatsActivityAreaCard(context: context)
                case .calendar:
                    AdaptiveGrid(minColumnWidth: 280, maxColumns: 2) {
                        StatsContributionCard(context: context)
                        StatsStreakCard(context: context)
                    }
                case .rhythm:
                    StatsOverviewRhythm(context: context)
                case .summary:
                    StatsNarrativeLines(context: context, onSelect: onSelect)
                }
            }
        }
    }
}

struct StatsContributionCard: View {
    let context: StatsContext

    var body: some View {
        StatsCard("Contribution map", subtitle: "Daily activity, last \(StatsAggregates.contributionWeeks) weeks", theme: context.theme) {
            if context.data.contributions.activeDays == 0 {
                StatsEmptyNote(icon: "square.grid.3x3", title: "Nothing to map yet", text: "Each day you use Voqora lights up a square.", theme: context.theme)
            } else {
                StatsContributionHeatmap(contributions: context.data.contributions, theme: context.theme)
                let contributions = context.data.contributions
                VStack(alignment: .leading, spacing: 6) {
                    StatsInsight(icon: "calendar.badge.checkmark", text: "\(contributions.activeDays) active days in the last \(contributions.weeks) weeks.", theme: context.theme)
                    if let best = contributions.cells.max(by: { $0.minutes < $1.minutes }), best.minutes > 0 {
                        StatsInsight(
                            icon: "trophy",
                            text: "Most active day: \(best.date.formatted(.dateTime.month(.abbreviated).day())) with \(StatsFormat.minutes(best.minutes)).",
                            theme: context.theme
                        )
                    }
                }
            }
        }
    }
}

struct StatsOverviewRhythm: View {
    let context: StatsContext
    @State private var filter = Filter.all

    private enum Filter: String, CaseIterable {
        case all = "All"
        case readAloud = "Read Aloud"
        case dictation = "Dictation"
        case audiobooks = "Audiobooks"
    }

    private var matrix: [[Double]] {
        switch filter {
        case .all: context.data.hourWeekday
        case .readAloud: context.data.readAloudHourWeekday
        case .dictation: context.data.dictationHourWeekday
        case .audiobooks: context.data.audiobookHourWeekday
        }
    }

    private var tint: Color {
        switch filter {
        case .all: context.theme.accent
        case .readAloud: StatsProduct.readAloud.tint(in: context.theme)
        case .dictation: StatsProduct.dictation.tint(in: context.theme)
        case .audiobooks: StatsProduct.audiobooks.tint(in: context.theme)
        }
    }

    private var noun: String {
        switch filter {
        case .all: "are active"
        case .readAloud: "have text read aloud"
        case .dictation: "dictate"
        case .audiobooks: "listen"
        }
    }

    var body: some View {
        StatsRhythmLens(matrix: matrix, tint: tint, noun: noun) {
            StatsMetricToggle(selection: $filter, options: Filter.allCases, title: { $0.rawValue }, theme: context.theme)
        }
    }
}
