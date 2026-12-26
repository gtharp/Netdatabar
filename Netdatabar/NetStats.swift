import AppKit
import Foundation
import Observation

/// One point on the graph.
struct RateSample: Identifiable, Sendable {
    let time: Date
    let down: Double
    let up: Double
    var id: Date { time }
}

/// The app's single source of truth: one timer, counter deltas, rates, totals.
@MainActor @Observable
final class NetStats {
    // Menu bar strings. Assigned only when they change, so the label view
    // re-renders only when the visible text actually changes.
    private(set) var upText = Format.rate(0, unit: .bytes)
    private(set) var downText = Format.rate(0, unit: .bytes)

    // Popover values.
    private(set) var down: Double = 0
    private(set) var up: Double = 0
    private(set) var history: [RateSample] = []
    private(set) var sessionDown: UInt64 = 0
    private(set) var sessionUp: UInt64 = 0
    private(set) var todayDown: UInt64 = 0
    private(set) var todayUp: UInt64 = 0
    private(set) var todayHours = [UInt64](repeating: 0, count: 24)
    private(set) var usage = UsageHistory()
    private(set) var interfaceName: String?
    private(set) var interfaceTitle: String?
    private(set) var localIP: String?

    let startedAt = Date.now
    let settings: AppSettings
    let monitor: NetworkMonitor

    @ObservationIgnored private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var previous: ByteCounters?
    @ObservationIgnored private var previousTime: ContinuousClock.Instant?
    @ObservationIgnored private var activeIndex: UInt32 = 0
    @ObservationIgnored private var seenGeneration = -1
    @ObservationIgnored private var nextMidnight = Date.distantPast
    @ObservationIgnored private var lastSave = Date.distantPast
    /// Hour of the previous sample, which is when the next delta starts.
    @ObservationIgnored private var sampleHour = Calendar.current.component(.hour, from: .now)
    @ObservationIgnored private let defaults = UserDefaults.standard

    init(settings: AppSettings, monitor: NetworkMonitor) {
        self.settings = settings
        self.monitor = monitor
        loadToday()
    }

    /// The samples inside the graph window the user picked.
    var visibleHistory: [RateSample] {
        let now = history.last?.time ?? .now
        return history.filter { now.timeIntervalSince($0.time) <= TimeInterval(settings.chartSpan) }
    }

    // MARK: - Timer

    func start() {
        monitor.start()
        restartTimer()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveToday() }
        }
        // Nobody can see the menu bar while the displays sleep: stop ticking.
        // Kernel counters keep running, so the first delta after wake covers the gap.
        center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pause() }
        }
        center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartTimer() }
        }
    }

    private func pause() {
        timerTask?.cancel()
        saveToday()
        // Still sample at the top of each hour, so traffic lands on the right hour and day.
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                guard self != nil else { return }
                let wait = Calendar.current.dateInterval(of: .hour, for: .now)?.end.timeIntervalSinceNow ?? 3600
                try? await Task.sleep(for: .seconds(max(1, wait + 1)), clock: .continuous)
                guard !Task.isCancelled, let self else { return }
                self.tick(now: ContinuousClock().now)
            }
        }
    }

    /// One lightweight loop. The tolerance lets the system coalesce wakeups.
    func restartTimer() {
        timerTask?.cancel()
        let interval = Duration.milliseconds(Int(settings.interval * 1000))
        timerTask = Task { [weak self] in
            let clock = ContinuousClock()
            var next = clock.now
            while !Task.isCancelled {
                next += interval
                if next < clock.now { next = clock.now + interval } // woke from sleep: don't burst
                try? await clock.sleep(until: next, tolerance: interval / 10)
                guard !Task.isCancelled, let self else { return }
                self.tick(now: clock.now)
            }
        }
    }

    // MARK: - Sampling

    private func tick(now: ContinuousClock.Instant) {
        resolveInterface()

        let current = CounterReader.counters(index: activeIndex)
        var deltaDown: UInt64 = 0, deltaUp: UInt64 = 0
        var seconds = settings.interval

        if let current, let previous, let previousTime {
            seconds = max(0.001, (now - previousTime) / .seconds(1))
            // Drop impossible jumps (counter reset, interface re-created) instead of spiking.
            let ceiling = UInt64(12_500_000_000 * seconds) // 100 Gbit/s
            if current.received >= previous.received { deltaDown = current.received - previous.received }
            if current.sent >= previous.sent { deltaUp = current.sent - previous.sent }
            if deltaDown > ceiling { deltaDown = 0 }
            if deltaUp > ceiling { deltaUp = 0 }
        }
        previous = current
        previousTime = current == nil ? nil : now

        sessionDown &+= deltaDown; sessionUp &+= deltaUp
        todayDown &+= deltaDown; todayUp &+= deltaUp
        if deltaDown + deltaUp > 0 { todayHours[sampleHour] &+= deltaDown + deltaUp }
        // After adding the delta: it was measured since the last tick, so it belongs to the old hour and day.
        sampleHour = Calendar.current.component(.hour, from: .now)
        rollOverIfNeeded()

        down = Double(deltaDown) / seconds
        up = Double(deltaUp) / seconds
        updateLabel()

        let sample = RateSample(time: .now, down: down, up: up)
        history.append(sample)
        let capacity = Int(300 / settings.interval) + 2
        if history.count > capacity + 30 { history.removeFirst(history.count - capacity) }

        if sample.time.timeIntervalSince(lastSave) > 30 { saveToday() }
    }

    func updateLabel() {
        let u = Format.rate(up, unit: settings.unit)
        let d = Format.rate(down, unit: settings.unit)
        if u != upText { upText = u }
        if d != downText { downText = d }
    }

    /// Picks the interface to read: the user's choice, or the primary physical one.
    /// Resets the delta baseline when it changes so a switch never shows a spike.
    private func resolveInterface() {
        let wanted = settings.interfaceName.isEmpty ? monitor.primaryName : settings.interfaceName
        guard wanted != interfaceName || monitor.generation != seenGeneration else { return }
        seenGeneration = monitor.generation
        if wanted != interfaceName {
            interfaceName = wanted
            previous = nil
            previousTime = nil
        }
        activeIndex = wanted.map { if_nametoindex($0) } ?? 0
        refreshDetails()
    }

    /// Interface title and IP. Runs on network changes and when the popover opens.
    func refreshDetails() {
        guard let name = interfaceName else {
            interfaceTitle = nil
            localIP = nil
            return
        }
        interfaceTitle = NetworkMonitor.displayNames()[name]
        localIP = NetworkMonitor.localIP(for: name)
    }

    // MARK: - Today and past days (persisted)

    var insights: UsageInsights {
        UsageInsights(history: usage, today: DayUsage(date: .now, down: todayDown, up: todayUp, hours: todayHours))
    }

    /// At midnight, or on the first launch of a new day: files the finished day and starts at zero.
    private func rollOverIfNeeded() {
        let now = Date.now
        guard now >= nextMidnight else { return }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        if let saved = defaults.object(forKey: "todayDate") as? Date, !calendar.isDate(saved, inSameDayAs: now) {
            usage.add(DayUsage(date: saved, down: todayDown, up: todayUp, hours: todayHours))
            todayDown = 0
            todayUp = 0
            todayHours = [UInt64](repeating: 0, count: 24)
        }
        usage.prune(now: now)
        defaults.set(usage.data, forKey: "usageHistory")
        defaults.set(start, forKey: "todayDate")
        nextMidnight = calendar.date(byAdding: .day, value: 1, to: start) ?? now.addingTimeInterval(86_400)
        saveToday()
    }

    /// The saved totals may be from an earlier day; `rollOverIfNeeded` then files them.
    private func loadToday() {
        usage = UsageHistory(data: defaults.data(forKey: "usageHistory"))
        todayDown = UInt64(defaults.string(forKey: "todayDown") ?? "") ?? 0
        todayUp = UInt64(defaults.string(forKey: "todayUp") ?? "") ?? 0
        if let data = defaults.data(forKey: "todayHours"),
           let hours = try? JSONDecoder().decode([UInt64].self, from: data), hours.count == 24 { todayHours = hours }
        rollOverIfNeeded()
    }

    func saveToday() {
        // Strings, because UserDefaults has no UInt64 type.
        defaults.set(String(todayDown), forKey: "todayDown")
        defaults.set(String(todayUp), forKey: "todayUp")
        defaults.set(try? JSONEncoder().encode(todayHours), forKey: "todayHours")
        lastSave = .now
    }
}
