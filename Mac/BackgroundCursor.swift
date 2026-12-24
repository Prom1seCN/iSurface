// Compiled into the Mac sender and the Mac receiver.
//
// Hide and show the system cursor from an app that is not frontmost.
// CGDisplayHideCursor is honored only for the active app; the WindowServer
// connection property below lifts that. It is private API (the same switch
// Synergy and Deskflow use on macOS), looked up at run time so a system
// without it costs nothing but the hiding.

import CoreGraphics
import Darwin
import Foundation

enum BackgroundCursor {
    private static let lock = NSLock()
    // CGDisplayHideCursor uses an independent hide count for each display.
    // Keep our own count as well so independent features (the portal and the
    // local-cursor overlay) can both require the cursor hidden without one
    // feature's show() exposing it for the other.
    private static var hiddenCounts: [CGDirectDisplayID: Int] = [:]

    private static let allowed: Bool = {
        typealias ConnectionFn = @convention(c) () -> Int32
        typealias SetPropertyFn = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        guard let conn = dlsym(rtldDefault, "_CGSDefaultConnection"),
              let set = dlsym(rtldDefault, "CGSSetConnectionProperty") else { return false }
        let cid = unsafeBitCast(conn, to: ConnectionFn.self)()
        return unsafeBitCast(set, to: SetPropertyFn.self)(
            cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue) == 0
    }()

    /// Balanced with `show(.displayID:)`. Repeated calls are counted because
    /// callers can own independent reasons to hide the cursor.
    static func hide(displayID: CGDirectDisplayID = CGMainDisplayID()) {
        lock.lock(); defer { lock.unlock() }
        guard allowed else { return }
        let old = hiddenCounts[displayID, default: 0]
        hiddenCounts[displayID] = old + 1
        if old == 0 { CGDisplayHideCursor(displayID) }
    }

    static func show(displayID: CGDirectDisplayID = CGMainDisplayID()) {
        lock.lock(); defer { lock.unlock() }
        guard allowed, let old = hiddenCounts[displayID], old > 0 else { return }
        if old == 1 {
            hiddenCounts.removeValue(forKey: displayID)
            CGDisplayShowCursor(displayID)
        } else {
            hiddenCounts[displayID] = old - 1
        }
    }
}
