import Charts
import SwiftUI

struct StatsActivityAreaCard: View {
    @EnvironmentObject var vm: DashboardViewModel
    let context: StatsContext
    @State private var selection: Date?
    @State private var isolated: String?

    private struct Series: Identifiable {
        let id: String
        let color: Color
        let value: (TimelinePoint) -> Double
    }

    private var series: [Series] {
        [
            Series(id: "Read aloud", color: StatsPalette.readAloud, value: { $0.speechMinutes }),
            Series(id: "Audiobook listening", color: StatsPalette.audiobooks, value: { $0.listeningMinutes }),
            Series(id: "Dictation", color: StatsPalette.dictation, value: { $0.dictationMinutes }),
            Series(id: "Audiobook rendering", color: StatsPalette.audiobookRendering, value: { $0.creatingMinutes }),
        ]
    }

    private var visibleSeries: [Series] {
        guard let isolated else { return series }
        return series.filter { $0.id == isolated }
    }

    private var unit: Calendar.Component {
        context.data.range.bucket
    }

    private var selectedPoint: TimelinePoint? {
        guard let selection else { return nil }
        return context.data.timeline.min { abs($0.date.timeIntervalSince(selection)) < abs($1.date.timeIntervalSince(selection)) }
    }

    private var hasActivity: Bool {
        context.data.timeline.contains { $0.totalMinutes > 0 }
    }

    var body: some View {
        let theme = context.theme
        StatsCard(
            "Minutes by product",
            subtitle: "Minutes per \(unit == .day ? "day" : "month"), \(context.rangeCaption()). Podcasts and AI are counted in items rather than minutes, so they are not plotted.",
            theme: theme
        ) {
            if hasActivity {
                StatsLegend(items: series.map { StatsLegendItem(id: $0.id, label: $0.id, color: $0.color) }, theme: theme, isolated: $isolated)
                chart
                if let busiest = context.data.busiest {
                    StatsInsight(
                        icon: "sparkles",
                        text: busiestText(busiest),
                        theme: theme
                    )
                }
            } else {
                StatsEmptyNote(
                    icon: "chart.xyaxis.line",
                    title: "No activity in this period",
                    text: "Listen, dictate, or create something and your activity charts up here.",
                    theme: theme,
                    minHeight: 220
                )
            }
        }
    }

    private func busiestText(_ busiest: TimelinePoint) -> String {
        let caption = StatsFormat.pointCaption(busiest.date, range: context.data.range)
        return "Busiest \(unit == .day ? "day" : "month"): \(caption) with \(StatsFormat.minutes(busiest.totalMinutes)) active."
    }

    private var chart: some View {
        let theme = context.theme
        return Chart {
            ForEach(visibleSeries) { item in
                ForEach(context.data.timeline) { point in
                    AreaMark(
                        x: .value("Date", point.date, unit: unit),
                        y: .value("Minutes", item.value(point)),
                        stacking: .standard
                    )
                    .foregroundStyle(by: .value("Activity", item.id))
                    .interpolationMethod(.monotone)
                }
            }
            if let point = selectedPoint {
                RuleMark(x: .value("Selected", point.date, unit: unit))
                    .foregroundStyle(theme.separator)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .overlay, alignment: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        StatsCallout(
                            title: StatsFormat.pointCaption(point.date, range: context.data.range),
                            rows: visibleSeries.map { StatsCalloutRow(color: $0.color, label: $0.id, value: StatsFormat.minutes($0.value(point))) }
                                + [StatsCalloutRow(color: theme.secondaryText, label: "Total", value: StatsFormat.minutes(point.totalMinutes))],
                            theme: theme
                        )
                    }
            }
        }
        .chartForegroundStyleScale(domain: series.map(\.id), range: series.map(\.color))
        .chartLegend(.hidden)
        .chartXSelection(value: $selection)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    .foregroundStyle(theme.separator)
                AxisValueLabel {
                    if let minutes = value.as(Double.self) {
                        Text(StatsFormat.minutes(minutes))
                            .font(vm.font(.bodySmall))
                            .foregroundStyle(theme.tertiaryText)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: context.data.range == .week ? 7 : 6)) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(StatsFormat.axisLabel(date, range: context.data.range))
                            .font(vm.font(.bodySmall))
                            .foregroundStyle(theme.tertiaryText)
                    }
                }
            }
        }
        .frame(height: 200)
        .onAppear {
            selection = StatsDebug.selection(in: context.data.timeline)
            isolated = StatsDebug.isolatedSeries
        }
        .accessibilityLabel("Stacked area chart of minutes per \(unit == .day ? "day" : "month") by product")
        .accessibilityValue("Total \(StatsFormat.minutes(context.data.timeline.reduce(0) { $0 + $1.totalMinutes })) active")
    }
}
