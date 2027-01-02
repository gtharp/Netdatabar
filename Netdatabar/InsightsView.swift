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

            if let hourly = HourlyUsage(shown) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("By hour").foregroundStyle(theme.secondary)
                        Spacer(minLength: 6)
                        Text("Busiest: \(HourStrip.label(hourly.peak))")
                    }
                    .font(.callout)
                    HourStrip(hourly: hourly, theme: theme)
                    if hourly.recordedDays < span {
                        Text("Hourly data from \(hourly.recordedDays) of \(span) days")
                            .font(.caption)
                            .foregroundStyle(theme.secondary)
                    }
                }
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
        let formatted = Format.total(bytes)
        return VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol)
                .font(.caption)
                .foregroundStyle(color)
            Text(formatted)
                .font(.title3.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(formatted)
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
        .accessibilityElement(children: .combine)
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

    /// The bytes one block of a Terminal bar stands for: a round number that cuts the
    /// tallest bar into 12 blocks at most.
    static func blockSize(for days: [DayUsage]) -> UInt64 {
        let tallest = days.map(\.total).max() ?? 0
        var power: UInt64 = 1
        for _ in 0..<19 {
            for factor: UInt64 in [1, 2, 5] {
                let (step, overflow) = power.multipliedReportingOverflow(by: factor)
                if !overflow, tallest / step <= 12 { return step }
            }
            let (next, overflow) = power.multipliedReportingOverflow(by: 10)
            if overflow { break }
            power = next
        }
        return max(1, tallest / 12)
    }

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let start = calendar.date(byAdding: .day, value: 1 - span, to: today) ?? today
        let end = calendar.date(byAdding: .day, value: 1, to: today) ?? today

        let block = Self.blockSize(for: days)

        return Chart(days) { day in
            BarMark(x: .value("Day", day.date, unit: .day), y: .value("Downloaded", Double(day.down)))
                .foregroundStyle(theme.down)
            BarMark(x: .value("Day", day.date, unit: .day), y: .value("Uploaded", Double(day.up)))
                .foregroundStyle(theme.up)
            if theme == .terminal {
                // Cuts in the background color, just wider than the bar. None right under the top,
                // where one would hide a thin upload cap.
                let cuts = Int((day.total - min(day.total, block / 5)) / block)
                let midnight = calendar.startOfDay(for: day.date)
                ForEach(0..<cuts, id: \.self) { n in
                    RuleMark(xStart: .value("Day", midnight.addingTimeInterval(0.13 * 86_400)),
                             xEnd: .value("Day", midnight.addingTimeInterval(0.87 * 86_400)),
                             y: .value("Block", Double(UInt64(n + 1) * block)))
                        .foregroundStyle(Theme.nearBlack)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .accessibilityHidden(true)
                }
            }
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
                    if let v = value.as(Double.self) {
                        Text(v.isFinite && v > 0 ? Format.total(UInt64(min(v, Double(UInt64.max - 1)))) : "0")
                    }
                }
                .foregroundStyle(theme.secondary)
            }
        }
        .frame(height: 110)
        .transaction { $0.animation = nil }
    }
}

/// 24 columns, midnight to midnight: when in the day the traffic happened.
struct HourStrip: View {
    let hourly: HourlyUsage
    let theme: Theme
    private let height: CGFloat = 28

    /// Precomputed standard labels for hours 0–23 so `body` doesn't allocate 29 formatters per render.
    private static let standardLabels: [String] = {
        let calendar = Calendar.current
        return (0..<24).map { hour in
            // A fixed date without a clock change, so every hour exists.
            let date = calendar.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: hour))
            return date?.formatted(.dateTime.hour()) ?? "\(hour)"
        }
    }()

    private static let terminalLabels: [String] = (0..<24).map { String(format: "%02d:00", $0) }

    var body: some View {
        let top = Double(max(1, hourly.bytes[hourly.peak]))
        VStack(spacing: 3) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<24, id: \.self) { hour in
                    let bytes = hourly.bytes[hour]
                    Rectangle()
                        .fill(bytes == 0 ? theme.secondary.opacity(0.35)
                              : theme.down.opacity(hour == hourly.peak ? 1 : 0.6))
                        .frame(height: bytes == 0 ? 1 : max(2, height * Double(bytes) / top))
                        .frame(maxWidth: .infinity, minHeight: height, alignment: .bottom)
                        .contentShape(.rect)
                        .help("\(Self.label(hour, theme)): \(Format.total(bytes))")
                }
            }
            HStack(spacing: 0) {
                ForEach([0, 6, 12, 18], id: \.self) { hour in
                    Text(theme == .terminal ? String(format: "%02d", hour) : Self.label(hour))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.caption)
            .foregroundStyle(theme.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Usage by hour")
        .accessibilityValue("Busiest at \(Self.label(hourly.peak))")
    }

    /// "9 PM" in the user's format, or "21:00" under Terminal.
    static func label(_ hour: Int, _ theme: Theme = .standard) -> String {
        guard (0..<24).contains(hour) else { return "\(hour)" }
        return theme == .terminal ? terminalLabels[hour] : standardLabels[hour]
    }
}
