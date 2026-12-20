# MacMemoryCPUTempWidget

[中文](README.md)

A tiny memory / temperature card that sits on your desktop. Shows memory usage, CPU temperature, progress bars and a 60-second trend line.

![Desktop view](assets/screenshot-en.png)

Click the card and it flips to black-on-white for 3 seconds, then switches back:

![Click demo](assets/demo-en.gif)

(The pictures are real desktop captures; the readings on the card are simulated.)

## Usage

Two ways to install, pick one:

Prebuilt (no Xcode Command Line Tools needed): grab `MacMemoryCPUTempWidget-1.0.1-arm64.zip` from [Releases](https://github.com/RainyLeaf01234/mac-memory-cpu-temp-widget/releases), unzip it and run inside the folder:

    ./install-prebuilt.sh

From source (no full Xcode IDE needed — just Xcode Command Line Tools with the macOS 26 SDK):

    ./install.sh

Both install to ~/Applications/MacMemoryCPUTempWidget.app and register a login item (~/Library/LaunchAgents/local.macmemorycputempwidget.plist).
You don't have to babysit it: it starts at every login and comes back if it crashes or gets killed. After changing the code, just run ./install.sh again.

The card is pinned to the top-right corner of the desktop, underneath desktop icons (an icon in that spot will sit on top of the card). The card itself doesn't receive clicks; a global mouse monitor handles that: click the card to flip it to black text on white, it switches back to glass after 3 seconds; clicking again while it's white switches back immediately.
To get rid of it:

    ./install.sh uninstall    # or ./install-prebuilt.sh uninstall; stops it and removes the app and login item

    launchctl bootout gui/$(id -u)/local.macmemorycputempwidget    # stop it for now, it comes back next login

    ./test.sh    # run tests
    ./build/MacMemoryCPUTempWidget.app/Contents/MacOS/MacMemoryCPUTempWidget --dump    # print current readings (memory and temperature)

## Scope

Tested on exactly one machine: M5 (10 cores) / 16 GB / macOS 26.7.3 / single display. Anything not marked "tested" below has not been tested — don't treat it as supported.

| Platform / case | Status |
| --- | --- |
| M5 (this machine) | tested |
| M1–M4, M-series Pro / Max / Ultra | untested, not guaranteed |
| Intel | unsupported |
| macOS 26.7.3 (this machine) | tested |
| macOS 26.0–26.6, macOS 27 | untested, not guaranteed |
| Multiple displays, Stage Manager, changing resolution / Dock position | untested, not guaranteed |
| Sleep / lock pause & resume | untested (notifications are handled in code) |
| Fast user switching | untested, not guaranteed |
| Virtual machines, SSH / headless | unsupported |

Hard requirements:

- macOS 26.0 or later (binary minos 26.0). The glass uses NSGlassEffectView (Liquid Glass); it is not weak-linked, so the binary fails to load on older systems instead of falling back to a solid color. 26.0–26.6 and macOS 27 are untested.
- Apple Silicon (arm64). build.sh produces a single-arch arm64 binary, so Intel can't run it; even if you rebuild it yourself, Intel temperatures don't come through this HID interface and would just show --°C.
- A graphical login session. The LaunchAgent lives in the user's Aqua session, one per user.

Features:

- Memory: any amount of RAM works (whole GB values without decimals, otherwise one decimal); turns red above 85%. Same accounting as Activity Monitor's "Memory Used"; only compared on macOS 26.7.3.
- Temperature: reads Apple Silicon PMU HID sensors (usage page 0xff00 / usage 5, names containing tdie). On this M5 there are 24: PMU tdie1..14 + PMU2 tdie1..10. Community posts say M1–M4 use the same naming, but that hasn't been tested. It's actually the PMU chip's own die temperature, not the CPU core temperature: roughly 15–20°C below the cores, fine for trends; the 80°C red threshold is basically only reached under long heavy load. Only readings between 10 and 120°C are accepted. Without tdie sensors it falls back to all sensors under that usage; if nothing is readable (VMs, future OS interface changes, etc.) it shows --°C and memory keeps working. More sensors means a longer round; about 24 seconds here.
- Screen: a single card, pinned to the top-right corner of the main display (NSScreen.main, falling back to screens.first — normally the one with the menu bar). It doesn't replicate per display and doesn't follow the mouse. The card sits below desktop icons and all windows, so full-screen / maximized apps cover it. Screen parameter changes are observed and the card should snap back to the top-right corner after Dock position / resolution / display changes (untested); multiple displays and Stage Manager are untested.
- Click: listens globally for the first left-button click; mouse events need no Accessibility permission. Right clicks and the second click of a double-click are ignored. It doesn't check what was clicked — clicking the top-right corner of a window covering the card, or a desktop icon there, also flips the card to white (invisible, reverts after 3 seconds). Ignored while locked / asleep (untested).
- UI: follows the system language — Simplified Chinese if the system language is Simplified Chinese, English for everything else (including Traditional Chinese); no manual language switch. Labels are 内存 / CPU 温度 or Memory / CPU Temp. Temperature only in °C; "GB" is really GiB; fixed dark glass with white text, doesn't follow the system light / dark appearance; "Reduce transparency / Increase contrast" is left to the system glass itself, not tested separately.
- Permissions: no root, no TCC permissions.

## Privacy

- Only listens for global left-button down (`leftMouseDown`); no keyboard input is read.
- A click is only used to check whether the pointer is inside the card's frame; which window or icon was clicked doesn't matter.
- No click history is stored; no network access, no data leaves the machine.

Distribution:

- The prebuilt zip is on Releases (contains the app + install-prebuilt.sh): unzip and run ./install-prebuilt.sh; no command line tools needed. Each user installs to their own ~/Applications and ~/Library/LaunchAgents; ./install-prebuilt.sh uninstall removes it.
- The build is ad-hoc signed and not notarized. A zip downloaded through a browser gets a quarantine attribute; install-prebuilt.sh strips it before installing, and launchd starts the app directly, so Gatekeeper doesn't prompt. If you double-click the .app yourself, Gatekeeper blocks it — go to System Settings → Privacy & Security → Open Anyway, or run `xattr -dr com.apple.quarantine MacMemoryCPUTempWidget.app` manually. Building from source avoids all of this.
- Source install: install Xcode Command Line Tools (with the macOS 26 SDK), clone the repo and run ./install.sh.
- Making a release: bump the version in Resources/Info.plist, run ./package.sh to produce build/MacMemoryCPUTempWidget-<version>-arm64.zip, upload it to the Release.
- GitHub Actions (macos-26 runner): pushes and tags run ./test.sh and ./package.sh automatically; the zip is also downloadable as a workflow artifact.
- A macOS update may break the HID temperature interface (temperature only); macOS 27 is untested.

## Resource usage

Measured on this machine (M5 10 cores / 16 GB / macOS 26.7.3) while idle, over about 2 minutes:

- Memory: `footprint` phys_footprint stays at 14 MB (peak 15 MB), under 0.1% of 16 GB; 5 samples 30 seconds apart, no fluctuation. `ps` RSS shows ~50 MB because it includes shared system libraries — that's not memory the widget itself uses.
- CPU: `top` sampled once per second, 120 samples, mean 0.259% (about 0.26%; top's percentage is per core, so roughly 0.026% of a 10-core machine). Median 0.2%, min 0.1%, max 0.7%, not a single second above 1%. The main cost is one full-card redraw per second (about 2–3 ms).
- 4 threads; no child processes, no network (no sockets, stdin/stdout/stderr all point to /dev/null), writes no data. Flipping the card to white only changes appearance and costs nothing extra.

## Notes

- Pure AppKit, no dependencies, built directly with the system's swiftc — no full Xcode IDE needed, just Xcode Command Line Tools.
- Memory accounting matches Activity Monitor's "Memory Used" (App + wired + compressed).
- Temperature comes from Apple Silicon's private HID sensor interface (PMU tdie), no root needed.
- Sits below desktop icons and normal windows, doesn't steal focus, no Dock icon.
- The glass is macOS 26's native Liquid Glass (NSGlassEffectView, clear style, dark appearance), full strength, no opacity tweaking; white text is layered on top separately and stays white regardless of light / dark mode. Edge refraction, highlights and shadows are all native, no hand-drawn decoration layers.
- Click to flip to white: hides the glass, puts a pure white rounded backdrop underneath, switches appearance to light for black text, rebuilds icons; bar colors stay the same. Switches back to glass after 3 seconds (also immediately on sleep / lock). Global mouse click monitor, no Accessibility permission needed. Only the first click counts (`clickCount == 1`); the rest of a double-click / rapid clicks are ignored so they don't cancel each other out.
- Temperature polls one sensor per second, a full round takes about 24 seconds, and the card shows the highest recent reading.

## License

MIT, see [LICENSE](LICENSE).
