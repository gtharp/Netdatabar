import Charts
import SwiftUI

/// Usage per day and a few plain-language patterns, from the local 30-day history.
struct InsightsView: View {
    let stats: NetStats
    var done: () -> Void
    static let spanKey = "insightsSpan"
    @AppStorage(spanKey) private var span = 7

    private var theme: Theme { stats.settings.theme }

    var body: some View {
        let insights = stats.insights
        let shown = insights.last(span)

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Insights").font(.headline)
                Spacer()
                Picker("Period", selection: $span) {
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            UsageChart(days: shown, span: span, theme: theme)

            HStack(spacing: 0) {
                total("Downloaded", "arrow.down", shown.reduce(0) { $0 + $1.down }, theme.down)
                total("Uploaded", "arrow.up", shown.reduce(0) { $0 + $1.up }, theme.up)
            }

            Divider()
            patterns(insights)

            Text("Kept only on this Mac. Days older than 30 days are deleted.")
                .font(.caption)
                .foregroundStyle(theme.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func total(_ title: String, _ symbol: String, _ bytes: UInt64, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol)
                .font(.caption)
                .foregroundStyle(color)
            Text(Format.total(bytes))
                .font(.title3.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func patterns(_ insights: UsageInsights) -> some View {
        let weekday = Date.now.formatted(.dateTime.weekday(.wide))
        VStack(spacing: 6) {
            if let typical = insights.typicalForWeekday {
                row("Typical \(weekday)", Format.total(typical))
            }
            if let change = insights.weeklyChange {
                row("Past week vs. week before", Self.describe(change))
            }
            if let busiest = insights.busiestDay {
                row("Busiest day", "\(busiest.date.formatted(.dateTime.month(.abbreviated).day())) · \(Format.total(busiest.total))")
            }
            if insights.typicalForWeekday == nil || insights.weeklyChange == nil {
                Text("More patterns appear after about two weeks.")
                    .font(.caption)
                    .foregroundStyle(theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.callout.monospacedDigit())
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(theme.secondary)
            Spacer(minLength: 6)
            Text(value)
        }
    }

    private static func describe(_ change: Double) -> String {
        let percent = Int((abs(change) * 100).rounded())
        return percent == 0 ? "About the same" : "\(percent)% \(change > 0 ? "more" : "less")"
    }
}

/// Bytes per day, uploads stacked on downloads.
struct UsageChart: View {
    let days: [DayUsage]
    /// Calendar days on the axis, ending today.
    let span: Int
    let theme: Theme

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let start = calendar.date(byAdding: .day, value: 1 - span, to: today) ?? today
        let end = calendar.date(byAdding: .day, value: 1, to: today) ?? today

        return Chart(days) { day in
            BarMark(x: .value("Day", day.date, unit: .day), y: .value("Downloaded", Double(day.down)))
                .foregroundStyle(theme.down)
            BarMark(x: .value("Day", day.date, unit: .day), y: .value("Uploaded", Double(day.up)))
                .foregroundStyle(theme.up)
        }
        .chartXScale(domain: start...end)
        .chartXAxis {
            if span == 7 {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
                        .foregroundStyle(theme.secondary)
                }
            } else {
                AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                        .foregroundStyle(theme.secondary)
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                theme.gridLine
                AxisValueLabel {
                    if let v = value.as(Double.self) { Text(v > 0 ? Format.total(UInt64(v)) : "0") }
                }
                .foregroundStyle(theme.secondary)
            }
        }
        .frame(height: 110)
        .transaction { $0.animation = nil }
    }
}
