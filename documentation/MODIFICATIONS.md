# iSurface modifications

This file summarizes the changes relative to upstream OpenDisplay commit 544e857dca24a3f85387a16e512492f8c8c899db. The complete machine-readable diff is in patches/opendisplay-120hz-isurface.patch.

## Frame pacing and encoding

- Keep the requested stream at 120fps on the local fork instead of letting a receiver's advertised 60fps lower the sender target.
- Request a ScreenCaptureKit minimum frame interval of 1/120 second (or selected FPS * 2) to avoid rate-limiter beat patterns.
- Keep the portable encoder default at two frames in flight; maxPendingEncodes can be overridden through UserDefaults. On the tested M1, set maxPendingEncodes=5: full-screen scrolling encodes a frame in 27–28ms, so three frames in flight (25ms) drop to ~92fps; five frames hold 119–120fps, enc50 13ms, e2e50 14–15ms with zero encoder drops.
- Disable lowLatencyRC by default on Mac: standard real-time VideoToolbox with multiple frames in flight was faster on M1 in testing.
- Keep HEVC as the tested codec at 2388×1668, 36Mbps target, quality=best.

Measured on macOS 14.8.10 with USB-C direct connection:

| maxPendingEncodes | capFps | iPad fps | enc50 | enc drops / 5s | net drops |
|---|---:|---:|---:|---:|---:|
| 2 (default) | 119 | 80–86 | 17–18ms | 145–186 | 0 |
| 3 | 119–120 | 118–120 | 12–15ms | 0–7 | 0–2 |
| 3 (current hybrid sender, 2-minute run) | 116–120 (median 119) | 116–120 (median 119) | 15–16ms | 0 | 0 |
| 3 (full-screen scrolling) | 119 | 92 | 27–28ms | 157–186 | 0 |
| 5 (full-screen scrolling) | 119–120 | 119–120 | 13ms | 0 | 0 |

The current-sender row comes from a clean restart with `com.prom1se.isurface.hybrid.120` actually reading `maxPendingEncodes=3`. During the run, the benchmark emitted 14,400 display-link frames and 13,197 paced pointer moves. Across 23 steady-state receiver samples, active pointer delivery was 113–118 positions/s, e2e50 was 18–19ms, e2e95 was 19–20ms, and stalls, curLost, encoder drops, and network drops were all zero. A separate 60-second run with `maxPendingEncodes=4` produced 117–120fps, enc50=15–16ms, e2e95=20ms, and the same zero-drop result. Four frames therefore showed no measurable improvement over three on this M1 rig.

## Headless display handling

- When OPEN_DISPLAY_GUARD_OWNS_LAYOUT=1, OpenDisplay does not write the virtual display origin itself; display_guard.swift owns layout.
- Ensure the virtual display is not mirrored to another display, while preserving built-in Color LCD mirroring to the iPad virtual display. This prevents the inactive built-in ghost display from becoming main.
- The deployment LaunchAgent runs `display_guard --once` once per second. Each correction uses a fresh process so CoreGraphics cannot retain stale state after the old virtual display ID disappears. The long-running loop remains available for manual diagnostics.
- It recognizes the iPad virtual display by vendor 0x5043 and the built-in display by CGDisplayIsBuiltin, never by hardcoded display IDs.
- When a new iPad virtual display ID appears, it performs a 1pt origin nudge and restores the desired layout to wake a stalled capture stream.

Layout states:

- External physical display active: external is main at (0,0), built-in mirrors external, iPad is extended to the right.
- No external display active: iPad is main at (0,0), built-in mirrors iPad.
- No active iPad display: no layout changes.

## Transport reconnect reliability

- `MacSender.switchTransport` records a migration deadline when moving a live session between USB and Wi-Fi. A temporary Bonjour withdrawal during that window is logged and ignored instead of destroying the session before the normal reconnect grace expires.
- The watchdog still ends a session that never reconnects, so the change does not retain a dead pipeline forever.
- `tools/usbmux_guard.py` is an optional local recovery guard. It compares IOUSB Apple-device presence with usbmuxd's list; after three stale checks it terminates usbmuxd and lets launchd's KeepAlive restart it. This handles macOS missing the attach event after another USB client briefly wins exclusive access.
- Deployment moved to bundle identifier `com.prom1se.isurface.120` so a rebuilt candidate can receive its own TCC approvals while the old headless display keeps running. Unique virtual-display offsets allow both senders to coexist during handoff.

## Local cursor fix

- pollCursorImage reads mouseDriverCursorSize from com.apple.universalaccess, clamps it to 1–4, and scales the local cursor sprite to match the system pointer size.
- BackgroundCursor tracks hide/show counts per display ID. When localCursor is enabled, the system cursor is hidden only on the virtual display so it is not composited into the capture stream.
- ScreenCaptureKit is configured with showsCursor = !localCursor.
- Cursor position is polled every 8ms (~120Hz); shape/scale changes are polled every 33ms. Positions are sent as cursor JSON over an available UDP side channel (network transport) or TCP fallback (USB); shape changes are sent as cursorImg PNG frames.
- If the overlay ever misbehaves, localCursor=false is the fallback; the system pointer is then part of the captured video and pointer size still works.

Real measurements with the final cursor fix (USB, macOS 14.8.10):

- Animation + pointer motion: capFps 119–120, fps 119–120, cur 115–122/s, curLost 0, enc50 12–13ms, e2e50 14–16ms, stalls 0.
- Pointer-only motion on a static screen: pointer positions still ~114–119/s; video capture intentionally drops toward 1fps.
- Static screen: capFps 1, encoder nearly idle.

## Capture recovery while the screen is locked

- Capture recovery no longer requires the console to be unlocked: ScreenCaptureKit keeps capturing while the screen is locked, and gating on `consoleIsInteractive` turned a brief display sleep into a wait-for-unlock that never resumed while the screen stayed locked.
- Only a sleeping display defers a recovery attempt now (`CGDisplayIsAsleep(CGMainDisplayID())`); recovery resumes by itself as soon as the display wakes.

## Compatibility changes

- Remove @available(macOS 14.0, *) annotations and modern Swift syntax that prevented building with Swift 5.8; the binary still runs on macOS 14.8.10.
- Remove Sparkle dependency and incompatible SwiftUI macros from the lightweight command-line build.
- Fix Swift 5.8 ViewBuilder / closure / foreground compatibility issues in shared UI files.

## Operational notes

- Ad-hoc signing ties TCC permissions to the CDHash. Rebuilding the binary changes that CDHash; remove and re-add the app in Screen Recording and Accessibility settings rather than only toggling the existing switch.
- The receiver on the iPad is the upstream OpenDisplay app and is not modified by this fork.
- The pointer UDP side channel is implemented only for TCP/network transports because usbmuxd forwards TCP streams, not UDP. The USB test used TCP fallback and still delivered ~115–122 pointer updates/s.

## Duplicate-session dedupe only trusts a live cable link

- The safety-net dedupe (keep the cable, drop the WiFi twin) counted any non-failed USB-target session. An iPad that went to sleep leaves a USB session that is only dialing (awaiting wake), so when the iPad woke the healthy AWDL session was killed at every hello — connect/reset storm on screen until the cable was replugged.
- MacSender now mirrors `connectionReady` in a lock-protected `linkReady` readable from the controller.
- Dedupe counts only USB sessions whose link is live, and when the WiFi session is itself live it waits 2 s for the cable to keep its link before dropping it (a USB path that flaps `Network is down` right after wake cannot kill the WiFi session).
