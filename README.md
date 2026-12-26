# Netdatabar

A minimal macOS menu bar network monitor: live ↑ upload / ↓ download in a stacked,
fixed-width label, with a popover showing a 1- or 5-minute graph, session and today
totals, and the active interface and local IP.

- 100% Swift 6 (strict concurrency), SwiftUI popover and settings, Swift Charts
- Apple Silicon only (arm64), macOS 27+
- No private APIs, no third-party dependencies
- Agent app (no Dock icon); launch at login through `SMAppService`

In the menu bar: <img src="docs/menubar.png" width="62" alt="Stacked upload and download speeds in the menu bar">

<p>
  <img src="docs/popover.png" width="372" alt="Popover with current speeds, a one-minute graph, session and today totals, and the active interface">
  <img src="docs/settings.png" width="372" alt="Settings for units, refresh rate, interface, launch at login and weekly update checks">
</p>

## Download

Netdatabar is free. Get the latest DMG from the
[Releases](https://github.com/gtharp/Netdatabar/releases/latest) page, open it, and drag
Netdatabar to Applications. It is signed and notarized by Apple. You need an Apple Silicon Mac
with macOS 27 or later.

It sends no data anywhere: it only reads the byte counters macOS already keeps, and stores daily
totals on your Mac for 30 days. Its only internet request is a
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
  shell output: green (download) and amber (upload) on near-black, monospaced, with faint scanlines.
  The menu bar label looks the same in both.
- **Refresh:** 0.5, 1 (default), 2 or 5 seconds.
- **Interface:** *Auto* follows the primary physical interface (Wi-Fi, Ethernet, …) as reported by
  `NWPathMonitor`, and ignores loopback, VPN/tunnel (`utun`, `ipsec`, `wg`, …), AirDrop (`awdl`, `llw`)
  and bridge interfaces. You can still pick any interface explicitly, virtual ones included.
- **Updates:** once a week, Netdatabar checks GitHub for a newer release. If there is one, you get a
  notification that opens the download page, and a link in the popover. Nothing installs by itself.
  Settings shows your version and has a **Check Now** button.
- **Insights:** downloads and uploads per day over the last 7 or 30 days, your typical usage for today's
  weekday, how the past week compares with the one before, and your busiest day. Patterns appear once there
  is enough history. Only daily totals are kept, only on your Mac; days older than 30 days are deleted at
  midnight or at the next launch.
- **Today** resets at local midnight and persists across relaunches. It counts traffic Netdatabar measured
  while it was running. **Session** counts since launch.

## How it works

| File | Role |
|---|---|
| `InterfaceCounters.swift` | Reads 64-bit `if_data64` byte counters via `sysctl(NET_RT_IFLIST2)` (`if_msghdr2`). `getifaddrs`' 32-bit counters wrap at 4 GB, so they aren't used. |
| `NetworkMonitor.swift` | `NWPathMonitor` (as an `AsyncSequence`) → primary physical interface; local IP and friendly names on demand. |
| `NetStats.swift` | `@Observable` model. One `ContinuousClock` loop with tolerance; rate = Δbytes / real elapsed time. Drops negative deltas (counter reset) and jumps above 100 Gbit/s; resets the baseline when the interface changes, so there are no spikes. Keeps today's totals in UserDefaults. |
| `UsageHistory.swift` | Finished days' totals (UserDefaults, 30 days at most) and the insights computed from them. |
| `UpdateChecker.swift` | Weekly check of the GitHub releases API; notification and popover link when a newer version exists. |
| `MenuBarLabel.swift` | Draws the stacked label as a template image with a fixed width. |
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
A template image needs only two string draws, and the system tints it for light and dark menu bars.

### Efficiency

- One sampling timer with 10% tolerance, plus a wakeup every six hours to see if the weekly update check is due.
- The label image is redrawn only when its text changes.
- The popover's SwiftUI view is created on open and released on close, so the chart never renders while hidden.
- Ticking stops while the displays sleep, except for one sample at midnight. Kernel counters keep running, so totals stay correct.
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
