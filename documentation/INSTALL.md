# iSurface installation

This guide describes the single-machine setup: Mac builds and runs the sender, while an iPad runs a compatible receiver.

> **Deployment identifiers on the current reference machine:** the live sender at `/Applications/iSurface.app` uses bundle identifier `com.prom1se.isurface.hybrid.120`, preferences domain `com.prom1se.isurface.hybrid.120`, and LaunchAgent label `com.prom1se.isurface.hybrid120`. The manual steps below using `tools/Info.plist` describe the older side-by-side `com.prom1se.isurface.120` / `com.prom1se.isurface120` identity. If working on the live hybrid installation, substitute its domain and label and expect a brief screen blank if the sender is restarted.

## 0. Prerequisites

- macOS 14 or newer. macOS 14.8.10 was tested; macOS 13.6 was limited to about 60fps.
- Xcode Command Line Tools.
- iPad with the iSurface receiver (`com.prom1se.isurface.receiver`, built from `project.yml` via XcodeGen/Actions and installed via TrollStore) or the upstream OpenDisplay receiver installed, unlocked, awake, and open in the foreground.
- USB-C data cable that supports USB data, connected directly between Mac and iPad.
- Administrator password for System Settings permission changes.
- A second display or SSH access is strongly recommended while changing the binary. If the iPad is your only screen, keep the old OpenDisplay process running during the TCC setup as described below.

## 1. Clone and build

~~~sh
git clone https://github.com/Prom1seCN/iSurface.git
cd iSurface
mkdir -p build/ModuleCache
files=(Mac/*.swift)
files=(${files:#Mac/CheckForUpdatesView.swift})
files+=(Shared/*.swift)
swiftc -O -module-cache-path build/ModuleCache -import-objc-header Mac/OpenSidecarMac-Bridging-Header.h -target arm64-apple-macos13.6 "${files[@]}" -o build/OpenDisplay
~~~

The build was verified with Swift 5.8.1 on macOS 14.8.10. If the command fails on a newer Swift toolchain, check upstream compatibility notes in README.upstream.md; the source was kept compatible with macOS 13.6/Swift 5.8 syntax intentionally.

## 2. Create and sign the app bundle

~~~sh
APP="$HOME/Applications/iSurface.app"
mkdir -p "$APP/Contents/MacOS"
cp build/OpenDisplay "$APP/Contents/MacOS/OpenDisplay"
cp tools/Info.plist "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
~~~

For system-wide installation move it to /Applications/iSurface.app. The templates assume that path. If you install into ~/Applications, update the ProgramArguments in the LaunchAgent plist.

The bundle identifier in tools/Info.plist is com.prom1se.isurface.120. The defaults domain and permission entries follow this identifier.

## 3. Grant TCC permissions

Open System Settings → Privacy & Security:

1. Screen Recording (录屏与系统录音): add iSurface.app and enable it.
2. Accessibility (辅助功能): add iSurface.app and enable it.

Changing an ad-hoc signed binary changes its CDHash, and existing TCC approvals are tied to the CDHash. If an older version of the app is already listed, turning its switch off and on again may keep the old code requirement. Remove the old entry with the minus button, then add the rebuilt app with the plus button. macOS may ask for the administrator password.

### Safe switch when the iPad is the only display

Use a separate bundle during migration. The old app keeps its existing process and TCC grant while the new app obtains its own permission entries.

1. Build the candidate with a distinct bundle identifier, install it at /Applications/iSurface.app, and leave the old sender running.
2. Start the candidate without connecting:

~~~sh
open -na "/Applications/iSurface.app" --args -autostart NO
~~~

3. Grant Screen Recording and Accessibility to iSurface. macOS may relaunch the app after a permission change and discard `-autostart NO`; if both apps connect at once the iPad will flicker. Quit the relaunched candidate immediately and keep only the old sender running while finishing setup.
4. Launch iSurface again with `-autostart NO` and confirm its log no longer prints `auto-requesting Screen Recording permission` or `auto-requesting Accessibility permission`. The new app log is `~/Library/Logs/OpenDisplay/opendisplay.log`.
5. Give the new sender distinct virtual-display identities, freeze the old process so it cannot redial, start the approved candidate through its new LaunchAgent, and wait until its log shows `capture started`. Only then unload the old LaunchAgent and terminate the frozen old process. The new sender keeps sending its own virtual display while the guard promotes it to main.

## 4. Set runtime preferences

~~~sh
defaults write com.prom1se.isurface.120 localCursor -bool true
defaults write com.prom1se.isurface.120 maxPendingEncodes -int 5
~~~

- localCursor=true: local pointer overlay, system pointer-size scaling, hidden captured cursor.
- maxPendingEncodes=5: current setting on the tested M1. Five frames in flight hold 119–120fps during full-screen scrolling; three frames drop to about 92fps. The default two dropped to about 80–86fps in earlier testing.
- Fallback to the older video-cursor mode if overlay troubleshooting is needed:

~~~sh
defaults write com.prom1se.isurface.120 localCursor -bool false
launchctl kickstart -k "gui/$(id -u)/com.prom1se.isurface120"
~~~

## 5. Build and install display_guard

~~~sh
swiftc -O tools/display_guard.swift -o build/display_guard
mkdir -p "$HOME/Library/Application Support/PROM1SE"
install -m 0755 build/display_guard "$HOME/Library/Application Support/PROM1SE/display_guard"
~~~

display_guard identifies the iPad virtual display by vendor 0x5043 and the built-in ghost display by CGDisplayIsBuiltin. It must be the only layout writer; iSurface is started with OPEN_DISPLAY_GUARD_OWNS_LAYOUT=1. The LaunchAgent runs `display_guard --once` once per second. A fresh process avoids stale CoreGraphics display state after a virtual display is destroyed and recreated with a new ID; successful checks stay silent.

## 5a. Optional USB recovery guard

Another USB client can briefly hold exclusive access while an iPad re-enumerates. macOS usbmuxd may then miss the device until it is restarted. `usbmux_guard.py` compares IOUSB inventory with usbmuxd's device list and acts only after a real Apple device stays missing.

~~~sh
install -m 0755 tools/usbmux_guard.py "$HOME/Library/Application Support/PROM1SE/usbmux_guard.py"
~~~

The recovery path invokes `sudo -n /usr/bin/killall usbmuxd`; launchd's KeepAlive restarts usbmuxd. If this optional helper is enabled, scope the sudoers rule to that exact command. Without that rule the guard still logs the stale inventory but cannot restart the service.

## 6. Install LaunchAgents

The templates live in tools/launchagents. They contain /Users/YOUR_USER; replace it with your real home path and copy them into ~/Library/LaunchAgents:

~~~sh
mkdir -p "$HOME/Library/LaunchAgents"
for f in tools/launchagents/*.plist; do
  sed "s|/Users/YOUR_USER|$HOME|g" "$f" > "$HOME/Library/LaunchAgents/$(basename "$f")"
done
~~~

Load and enable:

~~~sh
UID_NUM=$(id -u)
for label in com.prom1se.isurface120 com.prom1se.display-guard com.prom1se.usbmux-guard com.prom1se.display-awake; do
  launchctl bootout "gui/$UID_NUM/$label" 2>/dev/null || true
  launchctl bootstrap "gui/$UID_NUM" "$HOME/Library/LaunchAgents/$label.plist"
  launchctl enable "gui/$UID_NUM/$label"
done
~~~

## 7. Verify

~~~sh
# Layout guard should print nothing when topology is already correct
./build/displist 2>/dev/null || swiftc -O tools/displist.swift -o build/displist
./build/displist | head -6

# Inspect recent receiver statistics
tail -50 "$HOME/Library/Logs/OpenDisplay/opendisplay.log" | grep PHONE-STATS
~~~

Expected signs:

- virtual display created: ... 1194x834pt @2x
- stream selected: HEVC 2388x1668 @120fps
- capture started: ... localCursor=true
- On moving content and pointer: capFps≈119–120, fps≈118–120, cur≈115–122, curLost=0
- On a static desktop: capFps can be 1 and fps 0–1; this is normal adaptive capture.

Also verify display topology with tools/displist:

- Only iPad active: iPad virtual display is main at (0,0), 1194×834pt / 2388×1668px / 120Hz; built-in display is inactive and mirrors the iPad.
- External screen active: external display is main at (0,0), built-in mirrors external, iPad is placed at (external.width,0).

## 8. Optional unattended login

The software virtual display is created in the user GUI session, so it only exists after login. For a headless Mac that should recover after a reboot:

- disable FileVault for automatic login, or arrange automatic login another way;
- enable automatic login for the display user;
- keep the display-awake LaunchAgent (caffeinate -d -i) loaded. After a reboot verify it actually loaded: `launchctl list | grep display-awake` and `pmset -g assertions | grep PreventUserIdleDisplaySleep`. If the plist was missing from `~/Library/LaunchAgents` at boot the agent is simply not loaded; copy it from `tools/launchagents` and bootstrap it.

This trades security for unattended recovery; do not disable FileVault unless you accept that tradeoff.

## Recovery

~~~sh
launchctl kickstart -k "gui/$(id -u)/com.prom1se.isurface120"
launchctl kickstart -k "gui/$(id -u)/com.prom1se.display-guard"
launchctl kickstart -k "gui/$(id -u)/com.prom1se.usbmux-guard"
~~~ 

- No picture: unlock iPad, bring the OpenDisplay receiver to the foreground, confirm the cable supports data, check for auto-requesting permission messages, restart the sender, or press Command-F1 to force a display reconfiguration.
- Duplicate pointer: confirm localCursor is true in defaults and the log shows localCursor=true; if needed fall back to localCursor=false and restart.
- Low fps only while content is moving: check maxPendingEncodes is 5; look for mac enc↓ in PHONE-STATS.
- Pointer updates: cursor UDP is only available on network transports; over USB the sender uses TCP fallback, which delivered 113–118 updates/s during the current two-minute combined-load test with zero lost updates.
- iPad screen blinks black and comes back every 1–2 s while the Mac runs on battery: the display-awake agent is not loaded, so the display sleeps on the idle timeout, capture stops and macOS dark-wakes in a loop. Check `pmset -g assertions | grep PreventUserIdleDisplaySleep`; restore `tools/launchagents/com.prom1se.display-awake.plist` to `~/Library/LaunchAgents` and `launchctl bootstrap gui/$(id -u)` it.
