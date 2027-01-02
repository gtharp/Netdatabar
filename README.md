# Netdatabar

A minimal macOS menu bar network monitor: live ↑ upload / ↓ download in a stacked,
fixed-width label, with a popover showing a 1- or 5-minute graph, session and today
totals, the apps using the most data right now, and the active interface and local IP.

- 100% Swift 6 (strict concurrency), SwiftUI popover and settings, Swift Charts
- Apple Silicon only (arm64), macOS 27+
- No private APIs, no third-party dependencies
- Agent app (no Dock icon); launch at login through `SMAppService`

In the menu bar: <img src="docs/menubar.png" width="62" alt="Stacked upload and download speeds in the menu bar">

<p>
  <img src="docs/popover.png" width="372" alt="Popover with current speeds, a one-minute graph, session and today totals, the top apps, and the active interface">
  <img src="docs/settings.png" width="372" alt="Settings for units, theme, refresh rate, interface, launch at login and weekly update checks">
</p>

Prefer a hacker look? Switch to the [Terminal theme](#the-terminal-theme-line-by-line) in settings:

<p>
  <img src="docs/terminal.png" width="326" alt="Terminal theme live view: green and amber monospaced text on black, with speeds, graph, byte counters and top apps">
  <img src="docs/terminal-insights.png" width="326" alt="Terminal theme insights: usage by day and by hour, totals and patterns">
</p>

The screenshots show sample data.

## Download

Netdatabar is free. Get the latest DMG from the
[Releases](https://github.com/gtharp/Netdatabar/releases/latest) page, open it, and drag
Netdatabar to Applications. It is signed and notarized by Apple. You need an Apple Silicon Mac
with macOS 27 or later.

It sends no data anywhere: it only reads the byte counters macOS already keeps, and stores hourly
and daily totals on your Mac for 30 days. Its only internet request is a
weekly check with GitHub for a new version, which you can turn off in settings.

## Requirements to build

- Xcode 27 or later
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`

## Build and run

The Xcode project is generated from `project.yml`, so don't edit `Netdatabar.xcodeproj` by hand.

```bash
xcodegen generate
```

```bash
xcodebuild -project Netdatabar.xcodeproj -scheme Netdatabar -configuration Release -derivedDataPath build build
```

Run the unit test suite:

```bash
xcodebuild -project Netdatabar.xcodeproj -scheme Netdatabar test
```

```bash
open build/Build/Products/Release/Netdatabar.app
```

You can also run `xcodegen generate`, open `Netdatabar.xcodeproj` in Xcode, and press ⌘R.

After changing `project.yml`, or adding or removing source files, run `xcodegen generate` again.

## Install into /Applications

```bash
pkill -x Netdatabar; ditto build/Build/Products/Release/Netdatabar.app /Applications/Netdatabar.app
```

```bash
open /Applications/Netdatabar.app
```

Turn on **Launch at login** in Netdatabar's settings *after* installing to /Applications,
so that the login item points at the installed copy. If macOS asks for approval, use the
**Approve in System Settings…** link (System Settings › General › Login Items).

Local builds are ad-hoc signed. A copy you build yourself isn't quarantined,
so Gatekeeper doesn't block it.

## Make a release

`scripts/release.sh` builds, signs, notarizes and packages a DMG into `dist/`. It needs a
Developer ID Application certificate and saved notary credentials (see the top of the script).

## Using it

- **Click** the menu bar item for the popover. **Settings…** flips the popover to settings; **Quit** (⌘Q) exits.
- **Units:** auto-scaling bytes (KB/s, MB/s) or bits (Kb/s, Mb/s). Totals are always in bytes.
- **Theme:** *Standard* follows the system. *Terminal* lays the live view and Insights out like
  shell output: green (download) and amber (upload) on near-black, in a monospaced font.
  It also turns the menu bar label amber and green. See [The Terminal theme, line by line](#the-terminal-theme-line-by-line).
- **Refresh:** 0.5, 1 (default), 2, 5 or 10 seconds.
- **Ultra-light mode:** optional low-power mode for near-zero 24/7 overhead. Steps refresh to at least 5 seconds
  with wider wakeup coalescing, keeps the menu bar quiet on idle chatter below 1 KB/s (zero AppKit redraws while idle),
  pauses Top Apps, skips background chart recording while the popover is hidden, and stops the blinking Terminal cursor.
  Also engages automatically while macOS Low Power Mode is on. Standard mode remains the default.
- **Show top apps:** individually turn the live Top Apps section on or off.
- **Interface:** *Auto* follows the primary physical interface (Wi-Fi, Ethernet, …) as reported by
  `NWPathMonitor`, and ignores loopback, VPN/tunnel (`utun`, `ipsec`, `wg`, …), AirDrop (`awdl`, `llw`)
  and bridge interfaces. You can still pick any interface explicitly, virtual ones included.
- **Updates:** once a week, Netdatabar checks GitHub for a newer release. If there is one, you get a
  notification that opens the download page, and a link in the popover. Nothing installs by itself.
  Settings shows your version and has a **Check Now** button.
- **Insights:** downloads and uploads per day over the last 7 or 30 days, your typical usage for today's
  weekday, how the past week compares with the one before, your busiest day, and which hours of the day
  you use the most (point at a column for its total). Hourly data starts with version 1.7. Patterns appear once there
  is enough history. Only hourly and daily totals are kept, only on your Mac; days older than 30 days are deleted at
  midnight or at the next launch.
- **Top apps:** the five apps or services using the network most right now, updated every two seconds.
  An app's helper processes count toward the app. macOS does some transfers on behalf of apps, and those
  appear under the service's name, such as `nsurlsessiond`. With a VPN on, traffic can count under both the app
  and the VPN. Nothing is recorded: the list is measured only while the live view is open.
- **Today** resets at local midnight and persists across relaunches. It counts traffic Netdatabar measured
  while it was running. **Session** counts since launch.

## The Terminal theme, line by line

Turn it on in **Settings… › Theme › Terminal**. It shows the same measurements as Standard, plus a few
extra details. Every value is real. The `netdatabar …` command lines are decoration that reflects
your current settings; there is no command-line tool.

In the menu bar: <img src="docs/terminal-menubar.png" width="78" alt="Amber upload and green download speeds in a monospaced font in the menu bar">

<p>
  <img src="docs/terminal.png" width="326" alt="Terminal theme live view: speeds, graph, byte counters, top apps and interface details">
  <img src="docs/terminal-insights.png" width="326" alt="Terminal theme insights: a bar per day, totals and patterns">
</p>

**Colors and terms**

| You see | It means |
|---|---|
| Green, `↓`, `RX` | Download: data your Mac *received*. |
| Amber, `↑`, `TX` | Upload: data your Mac *transmitted*. |
| Muted green | Labels and secondary details. |
| `[ ]` around a choice | The option that is selected now. Click another one to switch. |
| `KB/s`, `MB/s` | Kilobytes and megabytes per second (1 MB = 1,000 KB). With **Units** set to bits: `Kb/s`, `Mb/s`. |

In the menu bar, upload is the top row (amber) and download the bottom row (green). Every character has the
same width. On a light menu bar both colors switch to darker shades so they stay readable.

**Live view (`MONITOR`)**

| You see | It means |
|---|---|
| `NETDATABAR 1.4 / MONITOR` | The app's version and the page you are on. |
| `PID 1842` | Process ID: the number macOS gave the running app, as in Activity Monitor. It changes at each launch. |
| `ONLINE` / `OFFLINE` | Whether macOS reports a usable network connection. |
| `netdatabar watch -i en0 -n 1s` | `-i` is the interface being measured, `-n` how often it is measured (the **Refresh** setting). Appends `--eco` when Ultra-light mode is active. |
| `link=Wi-Fi` | The friendly name of that interface. |
| `session=00:12:30` | Hours, minutes and seconds since Netdatabar was launched. |
| `↓ RX` / `↑ TX`, large | Download and upload speed right now, averaged over the last refresh. |
| `window [60s] 300s` | How much time the graph covers: the last 60 seconds (1 minute) or 300 seconds (5 minutes). |
| `peak.rx=2.2 MB/s` | The fastest download speed inside that window. It drops once the peak scrolls off the graph. |
| Graph | Speed over time, newest at the right. The scale on the right adjusts itself to the traffic. |
| `SESSION` | Total downloaded and uploaded since launch. |
| `TODAY` | Total since local midnight, kept across relaunches. Counts only while Netdatabar runs. |
| `TOP APPS` | The five apps or services using the network most right now, with their download and upload speeds. Measured only while this view is open. |
| `en0 :: inet 192.168.1.20` | The interface's system name and your Mac's address on the local network, not your public address. `inet` is IPv4, `inet6` is IPv6. You can select and copy the address. |
| `rx.bytes=` `tx.bytes=` | The `SESSION` totals as exact byte counts, not rounded. |
| `ifindex=14` | The number macOS uses internally for the interface. |
| `samples=60` | How many measurements are in the graph window. At a 1 s refresh, a full 60 s window has about 60. |
| `! update … available` | A newer version exists. Click it to open the download page. |
| `insights` `settings` `quit` | Click to open that page, or to quit (also ⌘Q). |

**Insights (`HISTORY`)**

| You see | It means |
|---|---|
| `LOCAL` | The history is stored only on this Mac. |
| `netdatabar history --days 7` | The number of days shown. |
| `BYTES BY DAY`, `days [7] 30` | One bar per day for the last 7 or 30 days, today included. Green is download, with amber upload stacked on top. |
| `# 1 block = 1 GB` | What one segment of a bar stands for, download and upload together. It adjusts to your busiest day shown. |
| `rx.total` / `tx.total` | Everything downloaded and uploaded in those days. |
| `BYTES BY HOUR` | When in the day your traffic happens: 24 columns from midnight (`00`) to midnight, download and upload together, added up over the days shown. Point at a column for its total. |
| `peak=21:00` | The hour with the most traffic, here 9 to 10 pm. Its column is the brightest. |
| `# hours recorded on 3 of 7 days` | Hourly data starts with version 1.7, so older days have none. |
| `typical fri` | Your average total (download plus upload) on earlier days with today's weekday. Appears once there are two. |
| `week vs prior` | Average daily total over the last 7 finished days, compared with the 7 before: `-8%` means 8% less. Needs at least 5 recorded days in each week. |
| `max / dec 22` | The busiest day in the whole 30-day history, and its total. |
| `tx/rx ratio` | Uploaded divided by downloaded for the days shown. `0.1` means 1 byte sent for every 10 received; above `1` you uploaded more than you downloaded. |
| `active days` | Days shown with any recorded traffic, such as `5/7`. |
| `# …` | Notes: when more patterns will appear, and how long history is kept. |
| `back` | Return to the live view (or press Return). |

## How it works

| File | Role |
|---|---|
| `InterfaceCounters.swift` | Reads 64-bit `if_data64` byte counters via `sysctl(NET_RT_IFLIST2)` (`if_msghdr2`). `getifaddrs`' 32-bit counters wrap at 4 GB, so they aren't used. |
| `NetworkMonitor.swift` | `NWPathMonitor` (as an `AsyncSequence`) → primary physical interface; local IP and friendly names on demand. |
| `NetStats.swift` | `@Observable` model. One `ContinuousClock` loop with tolerance; rate = Δbytes / real elapsed time. Drops negative deltas (counter reset) and jumps above 100 Gbit/s; resets the baseline when the interface changes, so there are no spikes. Keeps today's totals in UserDefaults. |
| `TopApps.swift` | Runs macOS's `nettop` while the live view is open, turns its per-process byte counts into rates, and adds helper processes to their app. |
| `UsageHistory.swift` | Finished days' totals (UserDefaults, 30 days at most) and the insights computed from them. |
| `UpdateChecker.swift` | Weekly check of the GitHub releases API; notification and popover link when a newer version exists. |
| `MenuBarLabel.swift` | Draws the stacked label as a fixed-width image: a template image under Standard, colored under Terminal. |
| `PopoverView.swift`, `InsightsView.swift`, `SettingsView.swift` | SwiftUI popover, Swift Charts graphs, insights, settings. |
| `TerminalViews.swift` | The Terminal theme's layouts for the live view and insights. |
| `Theme.swift` | Standard and Terminal colors, and the Terminal background. |
| `NetdatabarApp.swift` | `NSStatusItem` + `NSPopover` glue. |
| `AppIcon.icon` | Icon Composer bundle: two original SVG arrow layers on an automatic blue gradient. macOS adds Liquid Glass and the dark and tinted variants. Open it in Icon Composer (Xcode › Open Developer Tool) to adjust it. |

### Why NSStatusItem instead of MenuBarExtra

`MenuBarExtra` turns its label into a single line of status-button text. A two-row ↑/↓ label
isn't possible there without rendering images through SwiftUI on every tick. Netdatabar uses an
`NSStatusItem` for the label and hosts SwiftUI in an `NSPopover`.

### Why the label is an image and not a hosted SwiftUI view

AppKit re-snapshots a status item once per menu bar (once per display). With a hosted SwiftUI view,
each snapshot ran a full SwiftUI layout and render, measured at about 4% CPU at 1 Hz on two displays.
An image needs only a few string draws. Under Standard it is a template image, which the system tints for
light and dark menu bars; under Terminal it is colored, with darker shades for light menu bars.

### Efficiency

- One sampling timer with wakeup tolerance (10% in Standard, 25% in Ultra-light), plus a 6-hour check loop only when weekly update checks are enabled.
- Reuses a single `sysctl` buffer per tick (one syscall, zero heap allocations) and writes `UserDefaults` only when counters have changed.
- The label image is redrawn only when its text or the theme changes, using pre-cached fonts, colors, and text attributes.
- The popover's SwiftUI view is created on open and released on close, so the chart never renders while hidden, and interface metadata (`SystemConfiguration`) is queried only while open.
- `nettop`, which feeds the top apps list, runs over a direct PTY only while the live view is open (and can be disabled independently or via Ultra-light mode), terminating and reaping cleanly on close or quit.
- Ticking stops while the displays sleep (except one sample at the top of each hour) and while offline with the popover closed. Kernel counters keep running, so totals stay correct.
- Optional **Ultra-light mode** (and automatic macOS Low Power Mode integration) drops idle menu bar redraws to zero.
- Nearly all of the cost is AppKit compositing the status item; Netdatabar's own sampling code doesn't
  register in `sample`.

Measured with 1.2 (Release, 10-core M2 Pro, two 5K displays, popover closed, 45 seconds):

| Refresh | CPU (one core) | Share of all 10 cores | Memory |
|---|---|---|---|
| 0.5 s | 2.2% | 0.2% | 20 MB |
| 1 s (default) | 1.4% | 0.14% | 20 MB |
| 2 s | 0.7% | 0.07% | 20 MB |
| 5 s | 0.3% | 0.03% | 20 MB |

## Credits

Approach informed by the Network module of [Stats](https://github.com/exelban/stats) (MIT, © Serhiy
Mytrovtsiy): `NET_RT_IFLIST2` counters, delta ceilings, the virtual-interface list and the fixed-width
two-row label. No code is copied.

## License

[MIT](LICENSE)
