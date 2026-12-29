# iSurface

**Turn a headless MacBook into a 120Hz iPad workstation.**

iSurface is a modified fork of [OpenDisplay](https://github.com/peetzweg/opendisplay) focused on using an iPad Pro as the **primary and only display** of a MacBook whose built-in screen is unusable. It keeps the Mac's desktop, windows, keyboard/mouse, touch input, and layouts working through a direct USB-C connection.

> Experimental project. It uses private macOS APIs and is not affiliated with Apple or the upstream OpenDisplay project. Tested on one M1 MacBook Air + iPad Pro 11 M1 setup; other machines and macOS versions need testing.

## What this fork adds

- **Real 120fps on macOS 14+**: 1194×834pt @2x (2388×1668px) virtual display, HEVC 120fps over USB-C. Verified on macOS 14.8.10; macOS 13.6 was capped at roughly 60fps by the virtual-display cadence.
- **Local cursor overlay**: 120Hz pointer positions with system pointer-size scaling (mouseDriverCursorSize), hidden captured cursor, and no duplicate pointer. Optional fallback: localCursor=false renders the system pointer inside the video.
- **Encoder tuning**: maxPendingEncodes=5. Simple animation was fine at three frames in flight, but full-screen scrolling (app list, Telegram) drops to ~92fps with encode at 27–28ms per frame and ~160 encoder drops per 5s; five frames hold 119–120fps, enc50 13ms, e2e50 14–15ms, zero encoder drops.
- **Headless layout guard**: launchd refreshes a short-lived display_guard check every second, keeping the iPad as the (0,0) main display when no external monitor is active, mirroring the built-in ghost display to it, and restoring extension mode when a real external display appears.
- **Replug recovery**: a transport switch no longer lets a transient Bonjour withdrawal destroy the live session. An optional usbmux-guard recovers a stale macOS USB inventory after another client wins the attach race.
- **Auto-start helpers**: user LaunchAgents start iSurface, the layout check, the optional USB recovery guard, and caffeinate -d -i at login.
- **Reproducible build**: single-machine Swift build for the Mac sender; Xcode + XcodeGen (or GitHub Actions) for the iPad receiver.
- **iSurface brand**: stacked two-diamond app icon, in-app logo, and titles on both iPad receiver and Mac menu-bar/Dock resources.

## Verified results

Test rig: MacBook Air M1 (8GB), macOS 14.8.10 (Build 23J643), iPad Pro 11 M1 (iPadOS 16.6, 2388×1668 120Hz), direct USB-C data cable.

| Scenario | Result |
|---|---|
| Sustained 120fps animation + pointer motion, current sender, 2 minutes | capFps=116–120 (median 119), iPad fps=116–120 (median 119), cur=113–118/s, curLost=0, enc50=15–16ms, e2e50=18–19ms, e2e95=19–20ms, stalls=0, encoder/network drops=0 |
| Pointer-only movement on static desktop | pointer positions still ~114–119/s; video capture drops to 1fps by design |
| Static screen | capFps=1, encoder nearly idle |
| Idle overhead | helper processes ~10% of one core, ~105MB RSS; SoC CPU+GPU+ANE power ~59mW |
| Sustained 120fps animation | helper processes ~49% of one core (plus WindowServer ~0.44 core); SoC CPU+GPU+ANE ~1.1W |

The main throughput limit is M1 HEVC hardware encoding: 2388×1668@120 is about 4K60 pixel throughput. USB and iPad decoding are not the bottleneck.

## Requirements

- macOS 14 or newer (14.8.10 tested; 13.6 only ~60fps).
- Xcode Command Line Tools (Swift 5.8.1 tested; target arm64-apple-macos13.6).
- iPad receiver, either:
  - the **iSurface** receiver from this repo (`com.prom1se.isurface.receiver`, display name `iSurface`) — recommended for the P2P/AWDL and 120Hz settings matching this sender; install the unsigned IPA via TrollStore, or
  - the upstream **OpenDisplay** receiver for basic USB-only use.
- iPadOS 16.6 / TrollStore was tested. Keep the receiver unlocked, awake, and in the foreground.
- Direct USB-C **data** cable between Mac and iPad.
- Administrator password for TCC changes (Screen Recording + Accessibility).
- Ideally an external display or working SSH/Tailscale access while setting up, because a changed binary needs new TCC approval.

## Quick start

1. Install Xcode Command Line Tools.
2. Clone this repository and apply nothing: the full modified source is already here.
3. Build the Mac sender:

~~~sh
mkdir -p build/ModuleCache
files=(Mac/*.swift)
files=(${files:#Mac/CheckForUpdatesView.swift})
files+=(Shared/*.swift)
swiftc -O -module-cache-path build/ModuleCache -import-objc-header Mac/OpenSidecarMac-Bridging-Header.h -target arm64-apple-macos13.6 "${files[@]}" -o build/OpenDisplay
~~~

4. Create and sign the app bundle (see [documentation/INSTALL.md](documentation/INSTALL.md)), then authorize Screen Recording + Accessibility in System Settings. The **currently deployed hybrid build** on the reference machine uses bundle identifier `com.prom1se.isurface.hybrid.120` and LaunchAgent label `com.prom1se.isurface.hybrid120`:

~~~sh
defaults write com.prom1se.isurface.hybrid.120 localCursor -bool true
defaults write com.prom1se.isurface.hybrid.120 maxPendingEncodes -int 5
~~~

   The standalone manual template in `tools/Info.plist` uses the older side-by-side identifier `com.prom1se.isurface.120` (LaunchAgent `com.prom1se.isurface120`). Always write preferences to the domain matching the bundle identifier you actually launch. Avoid `launchctl kickstart -k` or killing the sender during wireless tests: recreating the virtual display briefly blanks the iPad.

5. Install tools/display_guard.swift and the LaunchAgent templates, then follow the detailed steps in [documentation/INSTALL.md](documentation/INSTALL.md).

## Repository layout

~~~text
Mac/                         Modified OpenDisplay Mac sender and brand icon assets
iOS/, Shared/                iSurface receiver sources and shared Swift utilities
project.yml                  XcodeGen project definition (OpenSidecarMac / OpenSidecariOS)
branding/                    iSurface stacked-diamond master artwork and notes
tools/display_guard.swift    Headless layout daemon
tools/displist.swift         Read-only display topology helper
tools/usbmux_guard.py        Recover usbmuxd after an exclusive-access race
tools/Info.plist             App bundle template
tools/launchagents/          LaunchAgent templates (replace /Users/YOUR_USER)
patches/                     Reference diff against upstream 544e857
documentation/INSTALL.md     Full build, TCC, install, recovery guide
documentation/MODIFICATIONS.md  Summary of this fork's code changes
README.upstream.md           Original upstream README (preserved)
LICENSE                      GPL-3.0, upstream copyright preserved
~~~

The reference patch in patches/opendisplay-120hz-isurface.patch applies cleanly to upstream commit 544e857dca24a3f85387a16e512492f8c8c899db.

## iPad receiver build and wireless P2P status

The iOS target `OpenSidecariOS` is defined in `project.yml` and defaults to Bundle ID `com.prom1se.isurface.receiver` and display name `iSurface`.

- **GitHub Actions**: run workflow `Build iSurface P2P receiver` (`.github/workflows/p2p-receiver.yml`, `workflow_dispatch`) on a repository with Actions enabled; it produces the `iSurface-P2P-unsigned-ipa` artifact. Install via TrollStore by overwriting the same Bundle ID — do not uninstall first.
- **Local Xcode build** (requires full Xcode, XcodeGen, and an iOS Simulator runtime for asset-catalog compilation):

~~~sh
xcodegen generate
xcodebuild -project OpenSidecar.xcodeproj -scheme OpenSidecariOS   -configuration Release -sdk iphoneos   CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= build
~~~

- **Test receiver identity**: side-by-side experiments use Bundle ID `com.prom1se.isurface.test` and display name `iSurface-test`. Keep only these two iSurface receiver apps (`iSurface` and `iSurface-test`); do not ship `.stale` / `.smooth` Bundle ID variants.
- **USB vs wireless**: USB-C is the verified daily path (~18–20ms median end-to-end). The codebase enables `NWParameters.includePeerToPeer` and pins/negotiates peer-to-peer paths, but raw AWDL on M1 has radio-scheduled 200–500ms transmission gaps. Full measurements, dead ends, and non-destructive failover rules are documented in [research/p2p-investigation.md](research/p2p-investigation.md). Experimental display-scheduling work is kept on branch `awdl-smooth-pts`.

## Branding and icons

Brand master artwork and menu-bar template SVGs live in `branding/`. Launcher icons and `AppLogo` are pre-rendered into `iOS/Assets.xcassets` and `Mac/Assets.xcassets`. The macOS menu-bar asset names remain `OpenDisplaySymbol` / `OpenDisplaySymbolFilled` for compatibility, but contain the iSurface diamond glyphs. Do not run the legacy upstream `tools/icon/export.py`, which redraws the upstream OpenDisplay smiley icon.

## Important limitations

- Uses private APIs (CGVirtualDisplay, CGSSetConnectionProperty); it may break after a macOS update and is not App Store material.
- Rebuilding changes the ad-hoc CDHash, so Screen Recording and Accessibility permissions must be reauthorized. Toggling an existing switch is not enough; remove the old entry and add the rebuilt app.
- Pointer UDP side-channel is available only on WiFi/Cable network transport; USB goes through TCP fallback. The current USB sender measured 113–118 position updates/s under combined motion load with zero lost updates.
- 120fps sustained motion is close to the M1 hardware HEVC limit. Keep maxPendingEncodes=5 on M1.
- No guarantee for other Mac models, Intel Macs, other iPad models, or macOS 15/26/27.

## Credits and license

Based on [peetzweg/opendisplay](https://github.com/peetzweg/opendisplay) at commit 544e857dca24a3f85387a16e512492f8c8c899db. Original work Copyright (c) 2026 Philip Poloczek and contributors.

Licensed under **GPL-3.0**. Modified versions must remain open source under the same license with original attribution intact. See [LICENSE](LICENSE) and [README.upstream.md](README.upstream.md).
