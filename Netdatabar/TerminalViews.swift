import SwiftUI

// The Terminal theme's own layouts for the popover. They show the same data and offer the
// same actions as the Standard views; every value comes from NetStats.

/// Live traffic, laid out like the output of a command.
struct TerminalMonitorView: View {
    let stats: NetStats
    let updates: UpdateChecker
    @Binding var page: PopoverPage

    var body: some View {
        @Bindable var settings = stats.settings
        let samples = stats.visibleHistory
        let peak = samples.map(\.down).max() ?? 0

        VStack(alignment: .leading, spacing: 8) {
            TerminalHeader(title: "MONITOR", version: updates.currentVersion,
                           status: stats.monitor.isConnected ? "ONLINE" : "OFFLINE")
            TerminalPrompt(command: command)

            HStack {
                TerminalField("link", stats.interfaceTitle ?? stats.interfaceName ?? "none")
                Spacer(minLength: 8)
                TerminalField("session", elapsed).fixedSize()
            }

            HStack(spacing: 0) {
                rate("↓ RX", "Download", stats.down, Theme.green)
                rate("↑ TX", "Upload", stats.up, Theme.amber)
            }

            HStack(spacing: 0) {
                TerminalOptions(title: "window", options: [("60s", 60), ("300s", 300)],
                                selection: $settings.chartSpan)
                Spacer(minLength: 8)
                TerminalField("peak.rx", Format.rate(peak, unit: settings.unit))
            }
            RatePlot(stats: stats, samples: samples)

            counters
            if stats.shouldShowTopApps {
                TerminalRule()
                TerminalTopApps(unit: settings.unit)
            }
            TerminalRule()
            interface(sampleCount: samples.count)

            if let version = updates.availableVersion {
                Link("! update \(version) available: download", destination: UpdateChecker.downloadPage)
                    .foregroundStyle(Theme.amber)
            }

            TerminalCommandLine(staticCursor: stats.isUltraLightActive) {
                Button("insights") { page = .insights }
                Button("settings") { page = .settings }
                Button("quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
        }
        .terminalText()
    }

    private var command: String {
        let interval = "\(stats.effectiveInterval.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))))s"
        let eco = stats.isUltraLightActive ? " --eco" : ""
        return "netdatabar watch -i \(stats.interfaceName ?? "auto") -n \(interval)\(eco)"
    }

    /// Time since launch, as of the last sample: the period the session totals cover.
    private var elapsed: String {
        let seconds = Int(max(0, (stats.history.last?.time ?? .now).timeIntervalSince(stats.startedAt)))
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    private func rate(_ tag: String, _ name: String, _ value: Double, _ color: Color) -> some View {
        let formatted = Format.rate(value, unit: stats.settings.unit)
        return TerminalFigure(tag: tag, value: formatted, color: color)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityValue(formatted)
    }

    private var counters: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 2) {
            GridRow {
                Text("SCOPE").foregroundStyle(Theme.dimGreen)
                Text("↓ RX").foregroundStyle(Theme.dimGreen)
                Text("↑ TX").foregroundStyle(Theme.amber)
            }
            .font(.system(size: 11))
            counterRow("SESSION", stats.sessionDown, stats.sessionUp)
            counterRow("TODAY", stats.todayDown, stats.todayUp)
        }
        .font(.system(size: 12))
    }

    private func counterRow(_ scope: String, _ down: UInt64, _ up: UInt64) -> some View {
        GridRow {
            Text(scope)
            Text(Format.total(down)).frame(maxWidth: .infinity, alignment: .leading)
            Text(Format.total(up)).foregroundStyle(Theme.amber)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func interface(sampleCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let name = stats.interfaceName {
                let ip = stats.localIP
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("\(name) :: \(ip?.contains(":") == true ? "inet6" : "inet") ")
                        .foregroundStyle(Theme.dimGreen)
                        .fixedSize()
                    Text(ip ?? "no address")
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Group {
                    Text(verbatim: "rx.bytes=\(stats.sessionDown) tx.bytes=\(stats.sessionUp)")
                    Text(verbatim: "ifindex=\(stats.activeIndex) samples=\(sampleCount)")
                }
                .font(.system(size: 11))
                .foregroundStyle(Theme.dimGreen)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            } else {
                Text("no network").foregroundStyle(Theme.amber)
            }
        }
    }
}

/// The busiest apps and services, laid out like `top`.
private struct TerminalTopApps: View {
    let unit: RateUnit
    @State private var top = TopApps()

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            row(Text("TOP APPS").foregroundStyle(Theme.dimGreen),
                Text("↓ RX").foregroundStyle(Theme.dimGreen), Text("↑ TX"))
                .font(.system(size: 11))
            // Always the same number of rows, so the popover keeps its height.
            ForEach(0..<TopApps.limit, id: \.self) { index in
                if index < top.apps.count {
                    let app = top.apps[index]
                    row(Text(app.name), Text(Format.rate(app.down, unit: unit)),
                        Text(Format.rate(app.up, unit: unit)))
                        .help(app.name)
                } else {
                    Text(index == 0 ? "# \(top.placeholder.lowercased())" : " ")
                        .foregroundStyle(Theme.dimGreen)
                }
            }
        }
        .task { await top.run() }
    }

    private func row(_ name: Text, _ down: Text, _ up: Text) -> some View {
        HStack(spacing: 6) {
            name.truncationMode(.middle)
            Spacer(minLength: 0)
            down.frame(width: 66, alignment: .trailing)
            up.foregroundStyle(Theme.amber).frame(width: 66, alignment: .trailing)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// Usage history, laid out like the output of a query.
struct TerminalInsightsView: View {
    let stats: NetStats
    let updates: UpdateChecker
    var done: () -> Void
    @AppStorage(InsightsView.spanKey) private var span = 7

    var body: some View {
        let insights = stats.insights
        let shown = insights.last(span)
        let down = shown.reduce(0) { $0 + $1.down }
        let up = shown.reduce(0) { $0 + $1.up }

        VStack(alignment: .leading, spacing: 8) {
            TerminalHeader(title: "HISTORY", version: updates.currentVersion, status: "LOCAL")
            TerminalPrompt(command: "netdatabar history --days \(span)")

            HStack(spacing: 0) {
                Text("BYTES BY DAY").fontWeight(.semibold)
                Spacer(minLength: 8)
                TerminalOptions(title: "days", options: [("7", 7), ("30", 30)], selection: $span)
            }
            UsageChart(days: shown, span: span, theme: .terminal)

            HStack(spacing: 0) {
                TerminalFigure(tag: "↓ rx.total", value: Format.total(down), color: Theme.green)
                TerminalFigure(tag: "↑ tx.total", value: Format.total(up), color: Theme.amber)
            }

            let hourly = HourlyUsage(shown)
            if let hourly {
                TerminalRule()
                HStack {
                    Text("BYTES BY HOUR").fontWeight(.semibold)
                    Spacer(minLength: 8)
                    TerminalField("peak", HourStrip.label(hourly.peak, .terminal))
                }
                HourStrip(hourly: hourly, theme: .terminal)
            }

            TerminalRule()
            VStack(spacing: 3) {
                patterns(insights)
                if down > 0 {
                    row("tx/rx ratio", String(format: "%.4f", Double(up) / Double(down)))
                }
                row("active days", "\(shown.count { $0.total > 0 })/\(span)")
            }

            VStack(alignment: .leading, spacing: 2) {
                if down + up > 0 {
                    Text("# 1 block = \(Format.total(UsageChart.blockSize(for: shown)))")
                }
                if let hourly, hourly.recordedDays < span {
                    Text("# hours recorded on \(hourly.recordedDays) of \(span) days")
                }
                if insights.typicalForWeekday == nil || insights.weeklyChange == nil {
                    Text("# more patterns after about two weeks")
                }
                Text("# stored on this mac only, kept \(UsageHistory.retentionDays) days")
            }
            .font(.system(size: 11))
            .foregroundStyle(Theme.dimGreen)

            TerminalCommandLine(staticCursor: stats.isUltraLightActive) {
                Button("back", action: done).keyboardShortcut(.defaultAction)
            }
        }
        .terminalText()
    }

    @ViewBuilder private func patterns(_ insights: UsageInsights) -> some View {
        if let typical = insights.typicalForWeekday {
            row("typical \(Date.now.formatted(.dateTime.weekday(.abbreviated)).lowercased())",
                Format.total(typical))
        }
        if let change = insights.weeklyChange {
            row("week vs prior", String(format: "%+.0f%%", change * 100))
        }
        if let busiest = insights.busiestDay {
            row("max / \(busiest.date.formatted(.dateTime.month(.abbreviated).day()).lowercased())",
                Format.total(busiest.total))
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.dimGreen)
            Spacer(minLength: 6)
            Text(value)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Pieces

private extension View {
    func terminalText() -> some View {
        font(.system(size: 12)).buttonStyle(TerminalButtonStyle())
    }
}

/// "NETDATABAR 1.9 / MONITOR          PID 1842 · ONLINE"
private struct TerminalHeader: View {
    let title: String
    let version: String
    let status: String

    var body: some View {
        VStack(spacing: 5) {
            HStack {
                Text("NETDATABAR \(version) / \(title)")
                Spacer(minLength: 8)
                Text(verbatim: "PID \(ProcessInfo.processInfo.processIdentifier) · \(status)")
            }
            .font(.system(size: 10))
            .foregroundStyle(Theme.dimGreen)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            TerminalRule()
        }
    }
}

private struct TerminalPrompt: View {
    let command: String

    var body: some View {
        Text("\(Text(verbatim: "~ ").foregroundStyle(Theme.amber))\(Text(verbatim: "% ").foregroundStyle(Theme.dimGreen))\(command)")
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .truncationMode(.middle)
    }
}

/// The closing prompt. Its "commands" are the popover's actions.
private struct TerminalCommandLine<Commands: View>: View {
    var staticCursor = false
    @ViewBuilder let commands: Commands

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TerminalRule()
            HStack(spacing: 0) {
                Text("~ ").foregroundStyle(Theme.amber)
                Text("% ").foregroundStyle(Theme.dimGreen)
                HStack(spacing: 14) { commands }
                TerminalCursor(staticOnly: staticCursor).padding(.leading, 10)
            }
        }
    }
}

private struct TerminalCursor: View {
    var staticOnly = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if staticOnly || reduceMotion {
                Rectangle().frame(width: 6, height: 12)
            } else {
                TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: 0), by: 0.6)) { context in
                    let on = Int((context.date.timeIntervalSinceReferenceDate / 0.6).rounded()).isMultiple(of: 2)
                    Rectangle()
                        .frame(width: 6, height: 12)
                        .opacity(on ? 1 : 0)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// "key=value"
private struct TerminalField: View {
    let key: String
    let value: String

    init(_ key: String, _ value: String) {
        self.key = key
        self.value = value
    }

    var body: some View {
        Text("\(Text(verbatim: "\(key)=").foregroundStyle(Theme.dimGreen))\(value)")
            .lineLimit(1)
    }
}

/// A large number with a small unit under a tag.
private struct TerminalFigure: View {
    let tag: String
    let value: String
    let color: Color

    var body: some View {
        let parts = value.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        VStack(alignment: .leading, spacing: 0) {
            Text(tag)
                .font(.system(size: 11))
                .foregroundStyle(color == Theme.amber ? color : Theme.dimGreen)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(parts.first ?? "").font(.system(size: 22, weight: .bold))
                Text(parts.count > 1 ? parts[1] : "").foregroundStyle(Theme.dimGreen)
            }
            .foregroundStyle(color)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// "window [60s] 300s": a text-only stand-in for a segmented control.
private struct TerminalOptions: View {
    let title: String
    let options: [(label: String, value: Int)]
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 0) {
            Text(title).foregroundStyle(Theme.dimGreen).padding(.trailing, 4)
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button(selected ? "[\(option.label)]" : " \(option.label) ") { selection = option.value }
                    .buttonStyle(TerminalButtonStyle(color: selected ? Theme.green : Theme.dimGreen))
                    .accessibilityLabel("\(title) \(option.label)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .fixedSize()
    }
}

private struct TerminalRule: View {
    var body: some View {
        Theme.faintGreen.frame(height: 1).accessibilityHidden(true)
    }
}

/// Plain text that inverts under the pointer or keyboard focus, like a terminal selection.
private struct TerminalButtonStyle: ButtonStyle {
    var color = Theme.green

    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration, color: color)
    }

    private struct Label: View {
        let configuration: Configuration
        let color: Color
        @State private var hovering = false
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            let highlighted = hovering || isFocused
            configuration.label
                .foregroundStyle(highlighted ? .black : color)
                .padding(.vertical, 2)
                .background(highlighted ? Theme.green : .clear)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(.rect)
                .onHover { hovering = $0 }
        }
    }
}
