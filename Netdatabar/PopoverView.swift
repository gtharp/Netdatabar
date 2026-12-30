import Charts
import SwiftUI

enum PopoverPage: String {
    case main, insights, settings
}

struct PopoverView: View {
    let stats: NetStats
    let updates: UpdateChecker
    @State private var page: PopoverPage

    init(stats: NetStats, updates: UpdateChecker, page: PopoverPage = .main) {
        self.stats = stats
        self.updates = updates
        _page = State(initialValue: page)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch page {
            case .settings:
                SettingsView(stats: stats, updates: updates, settings: stats.settings) { page = .main }
            case .insights where theme == .terminal:
                TerminalInsightsView(stats: stats, updates: updates) { page = .main }
            case .insights:
                InsightsView(stats: stats) { page = .main }
            case .main where theme == .terminal:
                TerminalMonitorView(stats: stats, updates: updates, page: $page)
            case .main:
                header
                RateChart(stats: stats)
                totals
                Divider()
                TopAppsView(unit: unit)
                Divider()
                interfaceInfo
                Divider()
                if let version = updates.availableVersion {
                    Link(destination: UpdateChecker.downloadPage) {
                        Label("Download version \(version)", systemImage: "arrow.down.circle")
                    }
                    .font(.callout)
                }
                footer
            }
        }
        .padding(14)
        .frame(width: 300)
        .themed(theme)
    }

    private var unit: RateUnit { stats.settings.unit }
    private var theme: Theme { stats.settings.theme }

    private var header: some View {
        HStack(spacing: 0) {
            rate("Download", "arrow.down", stats.down, theme.down)
            rate("Upload", "arrow.up", stats.up, theme.up)
        }
    }

    private func rate(_ title: String, _ symbol: String, _ value: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol)
                .font(.caption)
                .foregroundStyle(color)
            Text(Format.rate(value, unit: unit))
                .font(.title3.weight(.semibold).monospacedDigit())
                .contentTransition(.identity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var totals: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            GridRow {
                Text("Totals").foregroundStyle(theme.secondary)
                Image(systemName: "arrow.down").foregroundStyle(theme.down)
                Image(systemName: "arrow.up").foregroundStyle(theme.up)
            }
            .font(.caption)
            GridRow {
                Text("Session")
                Text(Format.total(stats.sessionDown))
                Text(Format.total(stats.sessionUp))
            }
            GridRow {
                Text("Today")
                Text(Format.total(stats.todayDown))
                Text(Format.total(stats.todayUp))
            }
        }
        .font(.callout.monospacedDigit())
    }

    private var interfaceInfo: some View {
        HStack {
            Image(systemName: stats.monitor.isConnected ? "network" : "network.slash")
                .foregroundStyle(theme.secondary)
            VStack(alignment: .leading, spacing: 1) {
                if let name = stats.interfaceName {
                    Text([stats.interfaceTitle, name].compactMap(\.self).joined(separator: " · "))
                    Text(stats.localIP ?? "No IP address")
                        .foregroundStyle(theme.secondary)
                        .textSelection(.enabled)
                } else {
                    Text("No network")
                }
            }
            .font(.callout)
        }
    }

    private var footer: some View {
        HStack {
            Button("Insights", systemImage: "chart.bar") { page = .insights }
            Spacer()
            Button("Settings…", systemImage: "gearshape") { page = .settings }
            Spacer()
            Button("Quit", systemImage: "power") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .buttonStyle(.borderless)
        .labelStyle(.titleAndIcon)
        .font(.callout)
    }
}

/// The graph with its window picker.
private struct RateChart: View {
    let stats: NetStats

    var body: some View {
        @Bindable var settings = stats.settings

        VStack(alignment: .trailing, spacing: 6) {
            Picker("Window", selection: $settings.chartSpan) {
                Text("1 min").tag(60)
                Text("5 min").tag(300)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            RatePlot(stats: stats)
        }
    }
}

/// Download/upload over the last 60 s or 5 min.
struct RatePlot: View {
    let stats: NetStats

    var body: some View {
        let span = TimeInterval(stats.settings.chartSpan)
        let now = stats.history.last?.time ?? .now
        let unit = stats.settings.unit
        let theme = stats.settings.theme

        Chart(stats.visibleHistory) { sample in
            AreaMark(x: .value("Time", sample.time), y: .value("Rate", sample.down),
                     series: .value("Direction", "Download"))
                .foregroundStyle(theme.down.opacity(theme == .terminal ? 0.08 : 0.18))
            LineMark(x: .value("Time", sample.time), y: .value("Rate", sample.down),
                     series: .value("Direction", "Download"))
                .foregroundStyle(theme.down)
                .lineStyle(StrokeStyle(lineWidth: 1.5))
            LineMark(x: .value("Time", sample.time), y: .value("Rate", sample.up),
                     series: .value("Direction", "Upload"))
                .foregroundStyle(theme.up)
                .lineStyle(StrokeStyle(lineWidth: 1.5))
        }
        .chartXScale(domain: now.addingTimeInterval(-span)...now)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                theme.gridLine
                AxisValueLabel {
                    if let v = value.as(Double.self) { Text(Format.rate(v, unit: unit)) }
                }
                .foregroundStyle(theme.secondary)
            }
        }
        .frame(height: 110)
        .transaction { $0.animation = nil }
    }
}

extension Theme {
    /// The system's grid line, or a dotted green one under Terminal.
    @AxisMarkBuilder var gridLine: some AxisMark {
        if self == .terminal {
            AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [1, 3])).foregroundStyle(Theme.faintGreen)
        } else {
            AxisGridLine()
        }
    }
}
