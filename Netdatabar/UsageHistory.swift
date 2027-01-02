import Foundation

/// One finished day's totals.
struct DayUsage: Codable, Identifiable, Sendable, Equatable {
    /// Noon, so the entry keeps its calendar day when the time zone changes by a few hours.
    let date: Date
    var down: UInt64
    var up: UInt64
    /// Bytes (both directions) in each of the day's 24 hours; nil for days recorded before 1.7.
    var hours: [UInt64]?
    var id: Date { date }
    var total: UInt64 { down.saturatingAdd(up) }

    init(date: Date, down: UInt64, up: UInt64, hours: [UInt64]? = nil, calendar: Calendar = .current) {
        self.date = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
        self.down = down
        self.up = up
        self.hours = hours.flatMap { $0.count == 24 && $0.contains { $0 > 0 } ? $0 : nil }
    }
}

/// Finished days, kept only on this Mac. Anything older than 30 days (today included) is dropped.
struct UsageHistory: Sendable {
    static let retentionDays = 30
    private(set) var days: [DayUsage] = []

    init(days: [DayUsage] = []) { self.days = days }

    init(data: Data?) {
        days = data.flatMap { try? JSONDecoder().decode([DayUsage].self, from: $0) } ?? []
    }

    var data: Data? { try? JSONEncoder().encode(days) }

    mutating func add(_ day: DayUsage, calendar: Calendar = .current) {
        guard day.total > 0 else { return }
        if let i = days.firstIndex(where: { calendar.isDate($0.date, inSameDayAs: day.date) }) {
            days[i].down = days[i].down.saturatingAdd(day.down)
            days[i].up = days[i].up.saturatingAdd(day.up)
            days[i].hours = HourlyUsage.sum([days[i], day])
        } else {
            days.append(day)
            days.sort { $0.date < $1.date }
        }
    }

    mutating func prune(now: Date = .now, calendar: Calendar = .current) {
        days.removeAll { !(0..<Self.retentionDays).contains(calendar.daysAgo($0.date, from: now)) }
    }
}

/// When in the day traffic happens, added up over several days.
struct HourlyUsage: Sendable {
    /// 24 totals, midnight first.
    let bytes: [UInt64]
    /// How many of the days have hourly data.
    let recordedDays: Int
    /// The hour (0–23) with the most traffic.
    let peak: Int

    /// Nil until some non-zero hourly data exists.
    init?(_ days: [DayUsage]) {
        guard let bytes = Self.sum(days),
              let top = bytes.max(), top > 0,
              let peak = bytes.firstIndex(of: top) else { return nil }
        self.bytes = bytes
        self.peak = peak
        recordedDays = days.count { $0.hours != nil }
    }

    static func sum(_ days: [DayUsage]) -> [UInt64]? {
        let recorded = days.compactMap(\.hours).filter { $0.count == 24 }
        guard !recorded.isEmpty else { return nil }
        return (0..<24).map { hour in recorded.reduce(UInt64(0)) { $0.saturatingAdd($1[hour]) } }
    }
}

/// What the insights page shows. Values are nil until there is enough history to mean something.
struct UsageInsights: Sendable {
    /// Past days plus today, oldest first.
    let days: [DayUsage]
    private let past: [DayUsage]
    private let now: Date
    private let calendar: Calendar

    init(history: UsageHistory, today: DayUsage, now: Date = .now, calendar: Calendar = .current) {
        past = history.days.filter { calendar.daysAgo($0.date, from: now) > 0 }
        days = past + [today]
        self.now = now
        self.calendar = calendar
    }

    /// The last `count` calendar days, today included.
    func last(_ count: Int) -> [DayUsage] {
        days.filter { (0..<count).contains(calendar.daysAgo($0.date, from: now)) }
    }

    /// Average of earlier days that fall on today's weekday. Needs two of them.
    var typicalForWeekday: UInt64? {
        let weekday = calendar.component(.weekday, from: now)
        let same = past.filter { calendar.component(.weekday, from: $0.date) == weekday }
        return same.count >= 2 ? Self.average(same) : nil
    }

    var busiestDay: DayUsage? {
        past.isEmpty ? nil : days.max { $0.total < $1.total }
    }

    /// Average day in the last 7 finished days relative to the 7 before: 0.25 means 25% more.
    /// Needs at least 5 recorded days in each week.
    var weeklyChange: Double? {
        let recent = past.filter { (1...7).contains(calendar.daysAgo($0.date, from: now)) }
        let before = past.filter { (8...14).contains(calendar.daysAgo($0.date, from: now)) }
        guard recent.count >= 5, before.count >= 5 else { return nil }
        let base = Double(Self.average(before))
        return base > 0 ? Double(Self.average(recent)) / base - 1 : nil
    }

    private static func average(_ days: [DayUsage]) -> UInt64 {
        days.reduce(UInt64(0)) { $0.saturatingAdd($1.total) } / UInt64(days.count)
    }
}

extension Calendar {
    /// Whole calendar days between `date` and `now`; 0 is today.
    func daysAgo(_ date: Date, from now: Date) -> Int {
        dateComponents([.day], from: startOfDay(for: date), to: startOfDay(for: now)).day ?? 0
    }
}

private extension UInt64 {
    func saturatingAdd(_ other: UInt64) -> UInt64 {
        let (sum, overflow) = addingReportingOverflow(other)
        return overflow ? .max : sum
    }
}
