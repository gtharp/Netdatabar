import Darwin
import Foundation
import Observation
import SwiftUI

/// Current traffic of one app or service, with its helper processes added in.
struct AppTraffic: Identifiable, Sendable {
    let name: String
    var down: Double
    var up: Double
    var id: String { name }
    var total: Double { down + up }
}

/// The apps and services using the network most right now, from macOS's own `nettop`.
/// Owned by the live view: `nettop` runs only while that view is on screen.
@MainActor @Observable
final class TopApps {
    enum State { case measuring, running, unavailable }

    nonisolated static let limit = 5

    private(set) var state = State.measuring
    private(set) var apps: [AppTraffic] = []

    /// Runs until the calling task is cancelled, which also ends `nettop`.
    func run() async {
        state = .measuring
        apps = []
        var names: [String: String] = [:]
        for await sample in NettopReader.samples() {
            var traffic: [String: AppTraffic] = [:]
            for process in sample.processes where process.down + process.up > 0 {
                let key = "\(process.name).\(process.pid)"
                let name = names[key] ?? ProcessName.resolve(pid: process.pid, fallback: process.name)
                names[key] = name
                traffic[name, default: AppTraffic(name: name, down: 0, up: 0)].down
                    += Double(process.down) / sample.seconds
                traffic[name]?.up += Double(process.up) / sample.seconds
            }
            apps = Array(traffic.values
                .sorted { ($0.total, $1.name) > ($1.total, $0.name) }
                .prefix(Self.limit))
            state = .running
        }
        if !Task.isCancelled {
            apps = []
            state = .unavailable
        }
    }
}

// MARK: - nettop

struct ProcessBytes: Sendable {
    let name: String
    let pid: pid_t
    let down: UInt64
    let up: UInt64
}

enum NettopReader {
    struct Sample: Sendable {
        let processes: [ProcessBytes]
        let seconds: Double
    }

    /// Bytes per process since the previous sample, every two seconds.
    static func samples() -> AsyncStream<Sample> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            // `script` gives nettop a terminal; without one it holds its output back. It also
            // ends nettop when Netdatabar quits or crashes. An orphan would use a full core.
            let nettop = Process()
            nettop.executableURL = URL(filePath: "/usr/bin/script")
            // Per process, deltas, endless CSV, raw numbers, no name lookups, no loopback.
            nettop.arguments = ["-q", "/dev/null", "/usr/bin/nettop", "-P", "-d", "-L", "0", "-s", "2",
                                "-x", "-n", "-t", "external", "-J", "bytes_in,bytes_out"]
            // Never written to, but must stay open: nettop spins once its input ends.
            let input = Pipe(), output = Pipe()
            nettop.standardInput = input
            nettop.standardOutput = output
            nettop.standardError = FileHandle.nullDevice
            do { try nettop.run() } catch { return continuation.finish() }

            continuation.onTermination = { _ in nettop.terminate() }
            Thread.detachNewThread {
                withExtendedLifetime(input) {
                    read(from: output.fileHandleForReading.fileDescriptor) { continuation.yield($0) }
                }
                continuation.finish()
            }
        }
    }

    /// Blocks until nettop exits. A sample arrives as one burst with nothing to mark
    /// its end, so a short silence does.
    private static func read(from descriptor: Int32, emit: (Sample) -> Void) {
        var pending = Data()
        var previous: ContinuousClock.Instant?
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while true {
            var event = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&event, 1, pending.isEmpty ? -1 : 100)
            if ready < 0 {
                if errno == EINTR { continue }
                return
            }
            if ready == 0 {
                let now = ContinuousClock.now
                // The first sample holds totals since each process started, not a rate.
                if let previous {
                    let seconds = max(0.1, (now - previous) / .seconds(1))
                    emit(Sample(processes: parse(String(decoding: pending, as: UTF8.self)), seconds: seconds))
                }
                previous = now
                pending.removeAll(keepingCapacity: true)
                continue
            }
            let count = Darwin.read(descriptor, &chunk, chunk.count)
            guard count > 0 else { return }
            pending.append(contentsOf: chunk[..<count])
        }
    }

    /// Lines look like "Google Chrome H.812,5120,300,". The header has no numbers, so it drops out.
    static func parse(_ text: String) -> [ProcessBytes] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 4,
                  let down = UInt64(fields[fields.count - 3]),
                  let up = UInt64(fields[fields.count - 2]) else { return nil }
            let process = fields.dropLast(3).joined(separator: ",")
            guard let dot = process.lastIndex(of: "."),
                  let pid = pid_t(process[process.index(after: dot)...]) else { return nil }
            return ProcessBytes(name: String(process[..<dot]), pid: pid, down: down, up: up)
        }
    }
}

/// nettop cuts names short and lists helpers separately; the executable's path tells more.
enum ProcessName {
    static func resolve(pid: pid_t, fallback: String) -> String {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return fallback }
        return name(path: String(decoding: buffer[..<Int(length)], as: UTF8.self)) ?? fallback
    }

    /// The outermost app's name, so helpers count toward their app; otherwise the executable's.
    static func name(path: String) -> String? {
        let parts = path.split(separator: "/")
        if let app = parts.first(where: { $0.hasSuffix(".app") }) { return String(app.dropLast(4)) }
        // VPNs often run as system extensions, whose executables have names like bundle IDs.
        if let end = path.range(of: ".systemextension/"),
           let info = Bundle(path: String(path[..<end.upperBound]))?.infoDictionary,
           let title = info["CFBundleDisplayName"] as? String { return title }
        // Some tools name the executable after its version: ".../claude/versions/2.1.0".
        return parts.last { $0 != "versions" && $0.contains(where: \.isLetter) }.map(String.init)
    }
}

// MARK: - Standard theme

struct TopAppsView: View {
    let unit: RateUnit
    @State private var top = TopApps()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Top apps")
                Spacer()
                Image(systemName: "arrow.down").foregroundStyle(Theme.standard.down)
                    .frame(width: 68, alignment: .trailing)
                    .accessibilityLabel("Download")
                Image(systemName: "arrow.up").foregroundStyle(Theme.standard.up)
                    .frame(width: 68, alignment: .trailing)
                    .accessibilityLabel("Upload")
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            // Always the same number of rows, so the popover keeps its height.
            ForEach(0..<TopApps.limit, id: \.self) { index in
                if index < top.apps.count {
                    let app = top.apps[index]
                    HStack {
                        Text(app.name).truncationMode(.middle).help(app.name)
                        Spacer(minLength: 0)
                        Text(Format.rate(app.down, unit: unit)).frame(width: 68, alignment: .trailing)
                        Text(Format.rate(app.up, unit: unit)).frame(width: 68, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    Text(index == 0 ? top.placeholder : " ").foregroundStyle(.secondary)
                }
            }
            .font(.callout.monospacedDigit())
            .lineLimit(1)
        }
        .task { await top.run() }
    }
}

extension TopApps {
    /// Shown in place of the first row while there are no apps to list.
    var placeholder: String {
        switch state {
        case .measuring: "Measuring…"
        case .running: "No traffic right now"
        case .unavailable: "Not available"
        }
    }
}
