import Darwin
import Foundation
import Testing
@testable import Netdatabar

@Suite("Formatters")
struct FormatterTests {
    @Test func zeroAndInvalidRates() {
        #expect(Format.rate(0, unit: .bytes) == "0 B/s")
        #expect(Format.rate(0, unit: .bits) == "0 b/s")
        #expect(Format.rate(-42, unit: .bytes) == "0 B/s")
        #expect(Format.rate(.nan, unit: .bytes) == "0 B/s")
        #expect(Format.rate(.infinity, unit: .bits) == "0 b/s")
        #expect(Format.rate(0.4, unit: .bytes) == "0 B/s")
    }

    @Test func byteScalingBoundaries() {
        #expect(Format.rate(1, unit: .bytes) == "1 B/s")
        #expect(Format.rate(999.4, unit: .bytes) == "999 B/s")
        #expect(Format.rate(999.5, unit: .bytes) == "1.0 KB/s")
        #expect(Format.rate(4_300, unit: .bytes) == "4.3 KB/s")
        #expect(Format.rate(9_940, unit: .bytes) == "9.9 KB/s")
        #expect(Format.rate(9_950, unit: .bytes) == "10 KB/s")
        #expect(Format.rate(87_000, unit: .bytes) == "87 KB/s")
        #expect(Format.rate(1_250_000, unit: .bytes) == "1.3 MB/s")
        #expect(Format.rate(1_500_000_000, unit: .bytes) == "1.5 GB/s")
    }

    @Test func bitScaling() {
        #expect(Format.rate(125, unit: .bits) == "1.0 Kb/s")
        #expect(Format.rate(125_000, unit: .bits) == "1.0 Mb/s")
        #expect(Format.rate(12_500_000, unit: .bits) == "100 Mb/s")
    }
}

@Suite("UsageHistory & Insights")
struct UsageHistoryTests {
    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    private func date(year: Int, month: Int, day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    @Test func addMergesSameDayAndPrunesOldDays() {
        var history = UsageHistory()
        let day1 = date(year: 2026, month: 12, day: 1)
        let day2 = date(year: 2026, month: 12, day: 20)
        var hoursA = [UInt64](repeating: 0, count: 24)
        hoursA[9] = 100
        var hoursB = [UInt64](repeating: 0, count: 24)
        hoursB[9] = 50
        hoursB[21] = 300

        history.add(DayUsage(date: day1, down: 500, up: 100, calendar: calendar), calendar: calendar)
        history.add(DayUsage(date: day2, down: 100, up: 0, hours: hoursA, calendar: calendar), calendar: calendar)
        history.add(DayUsage(date: day2, down: 200, up: 150, hours: hoursB, calendar: calendar), calendar: calendar)

        #expect(history.days.count == 2)
        #expect(history.days[1].down == 300)
        #expect(history.days[1].up == 150)
        #expect(history.days[1].hours?[9] == 150)
        #expect(history.days[1].hours?[21] == 300)

        let now = date(year: 2027, month: 1, day: 5)
        history.prune(now: now, calendar: calendar)
        #expect(history.days.count == 1)
        #expect(calendar.isDate(history.days[0].date, inSameDayAs: day2))
    }

    @Test func hourlyUsageRejectsAllZerosAndFindsPeak() {
        let day = date(year: 2026, month: 12, day: 20)
        let zeros = DayUsage(date: day, down: 100, up: 0, hours: [UInt64](repeating: 0, count: 24), calendar: calendar)
        #expect(zeros.hours == nil)
        #expect(HourlyUsage([zeros]) == nil)

        var hours = [UInt64](repeating: 0, count: 24)
        hours[14] = 900
        hours[20] = 2_400
        let recorded = DayUsage(date: day, down: 2_000, up: 1_300, hours: hours, calendar: calendar)
        let summary = HourlyUsage([recorded])
        #expect(summary?.peak == 20)
        #expect(summary?.recordedDays == 1)
    }

    @Test func weeklyChangeAndTypicalWeekday() {
        let now = date(year: 2026, month: 12, day: 22)
        var history = UsageHistory()
        for offset in 1...7 {
            let d = calendar.date(byAdding: .day, value: -offset, to: now)!
            history.add(DayUsage(date: d, down: 2_000, up: 0, calendar: calendar), calendar: calendar)
        }
        for offset in 8...14 {
            let d = calendar.date(byAdding: .day, value: -offset, to: now)!
            history.add(DayUsage(date: d, down: 1_000, up: 0, calendar: calendar), calendar: calendar)
        }

        let today = DayUsage(date: now, down: 500, up: 0, calendar: calendar)
        let insights = UsageInsights(history: history, today: today, now: now, calendar: calendar)
        #expect(insights.typicalForWeekday == 1_500)
        #expect(insights.weeklyChange == 1.0)
        #expect(insights.busiestDay?.total == 2_000)
    }

    @Test func usageChartBlockSizeHandlesExtremes() {
        let day = date(year: 2026, month: 12, day: 20)
        #expect(UsageChart.blockSize(for: []) == 1)
        #expect(UsageChart.blockSize(for: [DayUsage(date: day, down: 10_000, up: 0, calendar: calendar)]) == 1_000)
        let huge = DayUsage(date: day, down: UInt64.max / 2, up: UInt64.max / 2, calendar: calendar)
        #expect(UsageChart.blockSize(for: [huge]) > 0)
    }
}

@Suite("TopApps & ProcessName")
struct TopAppsTests {
    @Test func parsesNettopCSVIncludingDotsSpacesAndCommas() {
        let sample = """
        ,bytes_in,bytes_out,
        Google Chrome H.812,5120,300,
        T3 Code (Beta) .93469,396689,103550,
        2.1.358.67096,1146019,807404,
        Foo,Bar.42,100,200,
        malformed_line_without_numbers
        """
        let parsed = NettopReader.parse(sample)
        #expect(parsed.count == 4)
        #expect(parsed[0] == ProcessBytes(name: "Google Chrome H", pid: 812, down: 5120, up: 300))
        #expect(parsed[1] == ProcessBytes(name: "T3 Code (Beta) ", pid: 93469, down: 396689, up: 103550))
        #expect(parsed[2] == ProcessBytes(name: "2.1.358", pid: 67096, down: 1146019, up: 807404))
        #expect(parsed[3] == ProcessBytes(name: "Foo,Bar", pid: 42, down: 100, up: 200))
    }

    @Test func resolvesOutermostAppAndVersionedTools() {
        #expect(ProcessName.name(
            path: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
        ) == "Google Chrome")
        #expect(ProcessName.name(path: "/Users/me/.local/share/claude/versions/2.1.0") == "claude")
        #expect(ProcessName.name(path: "/usr/libexec/nsurlsessiond") == "nsurlsessiond")
    }

    @Test func detectsHeaderLine() {
        #expect(NettopReader.isHeaderLine(",bytes_in,bytes_out,"))
        #expect(!NettopReader.isHeaderLine("apsd.391,100,200,"))
    }

    @Test func nettopTerminatesCleanlyOnCancel() async throws {
        let task = Task {
            for await _ in NettopReader.topApps(limit: 5) {
                break
            }
        }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        _ = await task.value
        // Give the reader thread's defer a moment to finish reaping.
        try await Task.sleep(for: .milliseconds(300))
        #expect(NettopReader.activeProcessCount == 0)
    }
}

@Suite("UpdateChecker & Interfaces")
struct UpdateAndInterfaceTests {
    @Test func versionTagParsing() {
        #expect(UpdateChecker.version(fromTag: "v1.9") == "1.9")
        #expect(UpdateChecker.version(fromTag: "2.0.1") == "2.0.1")
        #expect(UpdateChecker.version(fromTag: "") == nil)
        #expect(UpdateChecker.version(fromTag: "v-1.2") == nil)
        #expect(UpdateChecker.version(fromTag: "v1.2-beta") == nil)
        #expect(UpdateChecker.version(fromTag: "v1..2") == nil)
    }

    @Test func versionComparison() {
        #expect(UpdateChecker.isNewer("1.10", than: "1.9"))
        #expect(UpdateChecker.isNewer("2.0", than: "1.9.9"))
        #expect(!UpdateChecker.isNewer("1.0.0", than: "1.0"))
        #expect(!UpdateChecker.isNewer("1.8", than: "1.9"))
    }

    @Test func virtualAndLoopbackClassification() {
        let wifi = InterfaceInfo(index: 1, name: "en0", flags: IFF_UP)
        #expect(!wifi.isVirtual)
        #expect(!wifi.isLoopback)

        let loopback = InterfaceInfo(index: 2, name: "lo0", flags: IFF_UP | IFF_LOOPBACK)
        #expect(loopback.isLoopback)
        #expect(loopback.isVirtual)

        let vpn = InterfaceInfo(index: 3, name: "utun4", flags: IFF_UP | IFF_POINTOPOINT)
        #expect(vpn.isVirtual)
        #expect(!vpn.isLoopback)
    }

    @Test func counterReaderReadsLoopbackWithoutCrashing() {
        var reader = CounterReader()
        let loIndex = if_nametoindex("lo0")
        #expect(loIndex > 0)
        let first = reader.counters(index: loIndex)
        let second = reader.counters(index: loIndex)
        #expect(first != nil)
        #expect(second != nil)
    }
}
