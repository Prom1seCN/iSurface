import Foundation
import CoreGraphics

// Keeps the display topology usable on a headless MacBook whose only visible
// panel is OpenDisplay's virtual iPad display.
//
// Home: physical external display is main at (0,0), the built-in panel mirrors
// it, and the iPad extends it on the right.
// Away: the iPad is main at (0,0), and the built-in panel mirrors the iPad.
// No iPad: make no changes, leaving the built-in/external fallback alone.

struct DisplayInfo {
    let id: CGDirectDisplayID
    let bounds: CGRect
    let vendor: UInt32
    let model: UInt32
    let builtin: Bool
    let active: Bool
    let main: Bool
    let mirrors: CGDirectDisplayID

    var isIPadVirtual: Bool { vendor == 0x5043 /* OpenDisplay CGVirtualDisplay */ }
    var isVDisplayAnchor: Bool { vendor == 0xeeee /* vdisplay's virtual display */ }
    var isPhysicalExternal: Bool { !builtin && !isIPadVirtual && !isVDisplayAnchor }
}

final class GuardLogger {
    private let path: String
    private let formatter: ISO8601DateFormatter

    init() {
        path = ProcessInfo.processInfo.environment["DISPLAY_GUARD_LOG"]
            ?? NSHomeDirectory() + "/Library/Logs/OpenDisplay120/display-guard.log"
        formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent().path
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil)
        }
    }

    func write(_ message: String) {
        let line = "\(formatter.string(from: Date())) \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let handle = FileHandle(forWritingAtPath: path) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.close()
        }
        FileHandle.standardError.write(data)
    }
}

func displayList(_ active: Bool) -> [CGDirectDisplayID] {
    let selector: (UInt32, UnsafeMutablePointer<CGDirectDisplayID>?, UnsafeMutablePointer<UInt32>?) -> CGError =
        active ? CGGetActiveDisplayList : CGGetOnlineDisplayList
    var count: UInt32 = 0
    guard selector(0, nil, &count) == .success else { return [] }
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
    guard selector(count, &ids, &count) == .success else { return [] }
    return Array(ids.prefix(Int(count)))
}

func inspect(_ ids: [CGDirectDisplayID]) -> [DisplayInfo] {
    let active = Set(displayList(true))
    return ids.map { id in
        DisplayInfo(id: id,
                    bounds: CGDisplayBounds(id),
                    vendor: CGDisplayVendorNumber(id),
                    model: CGDisplayModelNumber(id),
                    builtin: CGDisplayIsBuiltin(id) == 1,
                    active: active.contains(id),
                    main: CGDisplayIsMain(id) == 1,
                    mirrors: CGDisplayMirrorsDisplay(id))
    }
}

func describe(_ d: DisplayInfo) -> String {
    let x = Int(d.bounds.origin.x), y = Int(d.bounds.origin.y)
    let w = Int(d.bounds.width), h = Int(d.bounds.height)
    return "id=\(d.id) vendor=0x\(String(d.vendor, radix: 16)) model=0x\(String(d.model, radix: 16)) "
        + "origin=(\(x),\(y)) size=\(w)x\(h) active=\(d.active ? 1 : 0) main=\(d.main ? 1 : 0) mirrors=\(d.mirrors)"
}

enum RunMode { case check, once, loop }

let mode: RunMode = CommandLine.arguments.contains("--check") ? .check
    : CommandLine.arguments.contains("--once") ? .once : .loop
let logger = GuardLogger()

func reconcile() -> [String] {
    let all = inspect(displayList(false))
    let activeIDs = Set(displayList(true))
    guard let builtin = all.first(where: { $0.builtin }) else {
        return ["no built-in display is registered"]
    }
    let ipad = all.first(where: { $0.isIPadVirtual && activeIDs.contains($0.id) })
    let externals = all.filter { $0.isPhysicalExternal && activeIDs.contains($0.id) }

    guard let ipad else {
        // Without the iPad this service deliberately leaves the fallback
        // topology alone. In particular it never hides an external display
        // or promotes an inactive built-in panel by itself.
        return []
    }

    var actions: [(String, (CGDisplayConfigRef) -> Void)] = []

    if let external = externals.first(where: { $0.main }) ?? externals.first {
        let ipadTarget = CGPoint(x: external.bounds.width, y: 0)

        if ipad.mirrors != 0 {
            actions.append(("detach iPad \(ipad.id) from master \(ipad.mirrors)", { config in
                CGConfigureDisplayMirrorOfDisplay(config, ipad.id, kCGNullDirectDisplay)
            }))
        }
        if external.mirrors != 0 {
            actions.append(("detach external \(external.id) from master \(external.mirrors)", { config in
                CGConfigureDisplayMirrorOfDisplay(config, external.id, kCGNullDirectDisplay)
            }))
        }
        if external.bounds.origin != .zero {
            actions.append(("make external \(external.id) main at (0,0)", { config in
                CGConfigureDisplayOrigin(config, external.id, 0, 0)
            }))
        }
        if builtin.mirrors != external.id {
            actions.append(("mirror built-in \(builtin.id) to external \(external.id)", { config in
                CGConfigureDisplayMirrorOfDisplay(config, builtin.id, external.id)
            }))
        }
        if ipad.bounds.origin != ipadTarget {
            actions.append(("place iPad \(ipad.id) at right of external (\(Int(ipadTarget.x)),0)", { config in
                CGConfigureDisplayOrigin(config, ipad.id, Int32(ipadTarget.x), Int32(ipadTarget.y))
            }))
        }
    } else {
        // No physical external display: the iPad becomes the sole visible
        // desktop, with the invisible built-in panel mirroring it.
        if ipad.mirrors != 0 {
            actions.append(("detach iPad \(ipad.id) from master \(ipad.mirrors)", { config in
                CGConfigureDisplayMirrorOfDisplay(config, ipad.id, kCGNullDirectDisplay)
            }))
        }
        if builtin.mirrors != ipad.id {
            actions.append(("mirror built-in \(builtin.id) to iPad \(ipad.id)", { config in
                CGConfigureDisplayMirrorOfDisplay(config, builtin.id, ipad.id)
            }))
        }
        if ipad.bounds.origin != .zero || !ipad.main {
            actions.append(("make iPad \(ipad.id) main at (0,0)", { config in
                CGConfigureDisplayOrigin(config, ipad.id, 0, 0)
            }))
        }
    }
    return actions.map(\.0)
}

func activeIPadID() -> CGDirectDisplayID? {
    let active = Set(displayList(true))
    return inspect(displayList(false)).first {
        $0.isIPadVirtual && active.contains($0.id)
    }?.id
}

/// A reconnect can leave a brand-new virtual display with the right-looking
/// IDs and origins while ScreenCaptureKit waits for a fresh frame. A real
/// WindowServer reconfiguration wakes the stream; Command-F1 proved this.
/// Move the iPad by one point and immediately restore the desired layout.
func wakeReconnectedIPad(_ id: CGDirectDisplayID) -> CGError {
    let origin = CGDisplayBounds(id).origin
    var config: CGDisplayConfigRef?
    let begin = CGBeginDisplayConfiguration(&config)
    guard begin == .success, let config else { return begin }
    CGConfigureDisplayOrigin(config, id, Int32(origin.x + 1), Int32(origin.y))
    return CGCompleteDisplayConfiguration(config, .forSession)
}

func apply() -> CGError {
    let all = inspect(displayList(false))
    let activeIDs = Set(displayList(true))
    guard let builtin = all.first(where: { $0.builtin }),
          let ipad = all.first(where: { $0.isIPadVirtual && activeIDs.contains($0.id) }) else {
        return .success
    }
    let externals = all.filter { $0.isPhysicalExternal && activeIDs.contains($0.id) }
    var config: CGDisplayConfigRef?
    let begin = CGBeginDisplayConfiguration(&config)
    guard begin == .success, let config else { return begin }

    if let external = externals.first(where: { $0.main }) ?? externals.first {
        if ipad.mirrors != 0 { CGConfigureDisplayMirrorOfDisplay(config, ipad.id, kCGNullDirectDisplay) }
        if external.mirrors != 0 { CGConfigureDisplayMirrorOfDisplay(config, external.id, kCGNullDirectDisplay) }
        if external.bounds.origin != .zero { CGConfigureDisplayOrigin(config, external.id, 0, 0) }
        if builtin.mirrors != external.id { CGConfigureDisplayMirrorOfDisplay(config, builtin.id, external.id) }
        let target = CGPoint(x: external.bounds.width, y: 0)
        if ipad.bounds.origin != target {
            CGConfigureDisplayOrigin(config, ipad.id, Int32(target.x), Int32(target.y))
        }
    } else {
        if ipad.mirrors != 0 { CGConfigureDisplayMirrorOfDisplay(config, ipad.id, kCGNullDirectDisplay) }
        if builtin.mirrors != ipad.id { CGConfigureDisplayMirrorOfDisplay(config, builtin.id, ipad.id) }
        if ipad.bounds.origin != .zero || !ipad.main {
            CGConfigureDisplayOrigin(config, ipad.id, 0, 0)
        }
    }
    return CGCompleteDisplayConfiguration(config, .forSession)
}

switch mode {
case .check:
    for line in reconcile() { print(line) }
case .once:
    let actions = reconcile()
    let result = actions.isEmpty ? .success : apply()
    // launchd runs --once every second. Stay silent while the layout is
    // already correct; log only real corrections or failures.
    if !actions.isEmpty || result != .success {
        logger.write("actions=\(actions.count) result=\(result.rawValue) [\(actions.joined(separator: " | "))]")
    }
    exit(result == .success ? 0 : 1)
case .loop:
    logger.write("display_guard started")
    var lastLoggedSignature = ""
    var lastLogTime = Date.distantPast
    var nextAttempt = Date.distantPast
    var lastIPadID: CGDirectDisplayID?
    while true {
        let ipadID = activeIPadID()
        let ipadIsNew = ipadID != nil && ipadID != lastIPadID
        lastIPadID = ipadID

        let signature = reconcile().joined(separator: " | ")
        let attemptAllowed = Date() >= nextAttempt
        var layoutReady = true
        if !signature.isEmpty && attemptAllowed {
            let result = apply()
            layoutReady = result == .success
            nextAttempt = Date().addingTimeInterval(result == .success ? 1.0 : 3.0)
            let now = Date()
            // Log state changes immediately, but rate-limit repeated failures
            // or a topology macOS refuses to settle.
            if signature != lastLoggedSignature || now.timeIntervalSince(lastLogTime) >= 30 {
                logger.write("correcting [\(signature)] result=\(result.rawValue)")
                lastLoggedSignature = signature
                lastLogTime = now
            }
        } else if signature.isEmpty {
            lastLoggedSignature = ""
            nextAttempt = .distantPast
        }

        // Reassert the desired layout and force one real reconfiguration on
        // every newly-created iPad virtual display. This handles the case
        // where macOS already reports the right topology after USB reconnect,
        // but the receiver remains on a stale frame until a display change.
        if ipadIsNew, let ipadID, layoutReady {
            let nudge = wakeReconnectedIPad(ipadID)
            if nudge == .success {
                Thread.sleep(forTimeInterval: 0.12)
                let restored = apply()
                logger.write("new iPad virtual display \(ipadID) — capture wake nudge result=\(nudge.rawValue) restore result=\(restored.rawValue)")
                nextAttempt = Date().addingTimeInterval(restored == .success ? 1.0 : 3.0)
            } else {
                logger.write("new iPad virtual display \(ipadID) — capture wake nudge failed result=\(nudge.rawValue)")
                nextAttempt = Date().addingTimeInterval(3.0)
            }
        }

        // Polling CoreGraphics four times a second is a few in-process C calls
        // and measures at 0.0% CPU. A direct poll is deliberately used here
        // because the reconfiguration callback missed the built-in display
        // becoming active during an external-cable unplug on macOS 13.6.
        // 250 ms also catches the short [built-in + iPad] transition before a
        // user can judge the layout and plug the cable back in.
        Thread.sleep(forTimeInterval: 0.25)
    }
}
