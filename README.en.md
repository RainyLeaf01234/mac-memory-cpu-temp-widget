# MacMemoryCPUTempWidget

[中文](README.md)

A lightweight native macOS desktop widget for Apple Silicon, built with AppKit and Liquid Glass. It stays on your desktop and shows Memory Usage, CPU temperature, progress bars, and a 60-second trend line.

![Desktop view](assets/screenshot-en.png)

Click the card and it flips to black-on-white for 3 seconds, then switches back:

![Click demo](assets/demo-en.gif)

(The pictures are real desktop captures; the readings shown are simulated.)

## Features

- Memory Usage: shows used / total and percentage. Works with any amount of RAM (whole GB values without decimals, otherwise one decimal); turns red above 85%.
- CPU temperature: reads the CPU core sensors from SMC (keys starting with `Tp` / `Te`), displays the highest valid sensor reading, and draws a 60-second trend line; turns red above 80°C.
- Desktop card: one card that stays in the top-right corner of the main display, below desktop icons and normal windows; it doesn't steal focus and has no Dock icon.
- Click: click the card to flip to black text on white; it returns to Liquid Glass after 3 seconds. Clicking again while it's white switches back immediately.
- UI language: follows the system language — Simplified Chinese for Simplified Chinese, English for everything else (including Traditional Chinese); no manual switch. Labels are 内存 / CPU 温度 or Memory / CPU Temp.
- Permissions: no root; no Accessibility, Screen Recording, or other TCC permissions are requested (as verified by actual permission checks).

## Installation

There are two ways to install — pick one.

Prebuilt (no Xcode Command Line Tools needed): download `MacMemoryCPUTempWidget-1.1.0-arm64.zip` from [Releases](https://github.com/RainyLeaf01234/mac-memory-cpu-temp-widget/releases), unzip it, then run inside the folder:

    ./install-prebuilt.sh

Note: the prebuilt app is ad-hoc signed and not notarized. The script removes the quarantine flag macOS attaches to downloaded files before installing, so only run it if you trust both the script and the app. If you'd rather not, read [install-prebuilt.sh](install-prebuilt.sh) yourself or build from source below.

From source (needs Xcode Command Line Tools with the macOS 26 SDK; see Requirements):

    ./install.sh

Both methods install to ~/Applications/MacMemoryCPUTempWidget.app and set it up for Launch at Login (~/Library/LaunchAgents/local.macmemorycputempwidget.plist).
You don't have to babysit it: it launches at login and restarts automatically if it crashes or gets killed. After changing the code, just run ./install.sh again.

To remove it:

    ./install.sh uninstall    # or ./install-prebuilt.sh uninstall; stops it and removes the app and Launch at Login entry

    launchctl bootout gui/$(id -u)/local.macmemorycputempwidget    # stop it for now; it comes back next login

Development / debugging:

    ./test.sh    # run tests
    ./build/MacMemoryCPUTempWidget.app/Contents/MacOS/MacMemoryCPUTempWidget --dump    # print current readings (memory and temperature)

## Requirements

- macOS 26.0 or later (binary minos 26.0). It uses NSGlassEffectView (Liquid Glass), which is not weak-linked, so the binary fails to load on older systems rather than falling back to a solid color.
- Apple Silicon (arm64). build.sh produces a single-arch arm64 binary, so it won't run on Intel; even if you rebuild it yourself, Intel uses different SMC keys and has no such HID sensors, so it would just show --°C.
- A graphical login session. The LaunchAgent runs in the user's Aqua session, one per user.
- Building from source needs Xcode Command Line Tools with the macOS 26 SDK (no full Xcode IDE required). The prebuilt version doesn't need them.

## Compatibility

Tested on a single machine only: M5 (10 cores) / 16 GB / macOS 26.7.3 / single display. Anything below not marked "Tested" has not been tested — don't treat it as supported.

| Platform / case | Status |
| --- | --- |
| M5 (this machine) | Tested |
| M1–M4, M-series Pro / Max / Ultra | Not tested, not guaranteed |
| Intel | Unsupported |
| macOS 26.7.3 (this machine) | Tested |
| macOS 26.0–26.6, macOS 27 | Not tested, not guaranteed |
| Multiple displays, Stage Manager, changing resolution / Dock position | Not tested, not guaranteed |
| Sleep / lock pause & resume | Not tested (notifications are handled in code) |
| Fast user switching | Not tested, not guaranteed |
| Virtual machines, SSH / headless | Unsupported |

## Privacy

- Only listens for global left-button down (`leftMouseDown`); it doesn't read keyboard input.
- A click is only used to check whether the pointer is inside the card's frame; which window or icon was clicked doesn't matter.
- No click history is stored; there is no network access and no data leaves the machine.

## Resource Usage

Measured on this machine (M5, 10 cores / 16 GB / macOS 26.7.3) at idle over about 2 minutes:

- Memory: `footprint` phys_footprint stays at 13–14 MB (peak 14 MB), under 0.1% of 16 GB; 5 samples 30 seconds apart: 14, 14, 14, 13, 13 MB. `ps` RSS shows ~50 MB because it includes shared system libraries — that's not memory the widget itself uses.
- CPU: `top` sampled once per second, 120 samples, mean 0.368% (about 0.37%; top reports per-core percentages, so roughly 0.037% of a 10-core machine). Median 0.4%, min 0.0%, max 0.8%, never above 1% in any single second. The main cost is one full-card redraw per second (about 2–3 ms); SMC reads take about 0.25 ms of CPU time per second (measured).
- 5 threads; no child processes, no network (no sockets; stdin/stdout/stderr all point to /dev/null), writes no data. Flipping the card to white only changes the appearance and costs nothing extra.

## Technical Details

- Pure AppKit, no dependencies, compiled directly with the system's swiftc — no full Xcode IDE needed, just Xcode Command Line Tools.
- Memory accounting: matches Activity Monitor's "Used Memory" (App + wired + compressed); only compared on macOS 26.7.3.
- Temperature: reads CPU core sensors from SMC (keys starting with `Tp` / `Te`, excluding M1's `TpD*` power-delivery keys; this M5 has 14 `Tp*` + 4 `Te*`), displaying the highest valid sensor reading between 10 and 120°C. Read-only AppleSMC, no root; it enumerates SMC keys once at startup (~0.45 s) in the background and caches each type and length, then reads all discovered CPU sensors every second (`flt ` little-endian / `sp78` big-endian). If SMC returns nothing it falls back to the old HID PMU `tdie` route (page 0xff00 / usage 5, names containing tdie, one sensor polled per second, ~24 s per round); if neither works (VMs, future OS interface changes, etc.) it shows --°C and memory keeps working.
- Liquid Glass: uses macOS 26's native Liquid Glass (NSGlassEffectView, clear style, dark appearance), full strength, with no opacity tweaking; white text is layered on top separately and stays white regardless of light / dark mode. Edge refraction, highlights, and shadows are all native, with no hand-drawn decoration layers.
- Screen: pinned to the top-right corner of the main display (NSScreen.main, falling back to screens.first — normally the display with the menu bar). It watches for screen parameter changes and should snap back to the top-right corner after Dock position / resolution / display changes (not tested).
- Click: global mouse monitor (`NSEvent.addGlobalMonitorForEvents`, `.leftMouseDown`), no Accessibility permission needed; only the first click counts (`clickCount == 1`), while right-clicks and the remaining clicks of a double-click are ignored so they don't cancel each other out.
- Flip to white: hides the Liquid Glass layer, puts a pure white rounded backdrop underneath, switches the appearance to light for black text, and rebuilds the icons; bar colors stay the same. Returns to Liquid Glass after 3 seconds (also immediately on sleep / lock).
- Display: temperature is shown in °C only; "GB" is actually GiB; the UI is fixed dark Liquid Glass with white text, independent of the system's light / dark appearance.
- Release: bump the version in Resources/Info.plist, run ./package.sh to produce build/MacMemoryCPUTempWidget-<version>-arm64.zip (app + install-prebuilt.sh), and upload it to the Release.
- CI: GitHub Actions (macos-26 runner) runs ./test.sh and ./package.sh automatically on pushes and tags; the zip is also available as a workflow artifact.

## Known Limitations

- Temperature is the highest valid sensor reading among the SMC sensors closest to the CPU cores (`Tp*` / `Te*`); it is not a per-core reading, and it may differ from averages in other tools. Tested only on the base M5 here (14 `Tp*` + 4 `Te*`); M1–M4 and M5 Pro / Max key naming and coverage come from community data and are untested — when no `Tp`/`Te` keys are found it falls back to HID PMU temperature, which reads noticeably lower than core sensors.
- There is only one card, pinned to the main display; it doesn't duplicate across displays and doesn't follow the mouse. Full-screen / maximized apps cover it.
- The global click monitor doesn't check what was clicked — clicking the top-right corner of a window covering the card, or a desktop icon there, also flips the card to white (invisible, recovers on its own).
- Both the SMC and HID temperature interfaces are private Apple Silicon interfaces and may break after a macOS update; if one fails it falls back to the other, and with neither it shows --°C (temperature only).
- "Reduce transparency / Increase contrast" is left to the system's own Liquid Glass handling and hasn't been tested separately.
- The prebuilt app is ad-hoc signed and not notarized. If you double-click an .app that still has the quarantine flag, Gatekeeper blocks it — go to System Settings → Privacy & Security → Open Anyway, or run `xattr -dr com.apple.quarantine MacMemoryCPUTempWidget.app` manually. Building from source avoids this.

## License

MIT, see [LICENSE](LICENSE).
