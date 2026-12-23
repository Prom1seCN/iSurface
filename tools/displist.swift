import Foundation
import CoreGraphics

func list(_ label: String, _ selector: (UInt32, UnsafeMutablePointer<CGDirectDisplayID>?, UnsafeMutablePointer<UInt32>?) -> CGError) {
    var count: UInt32 = 0
    guard selector(0, nil, &count) == .success else { return }
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
    guard selector(count, &ids, &count) == .success else { return }
    print("\(label)=\(ids.prefix(Int(count)))")
}

list("active") { CGGetActiveDisplayList($0, $1, $2) }
list("online") { CGGetOnlineDisplayList($0, $1, $2) }

var count: UInt32 = 0
CGGetOnlineDisplayList(0, nil, &count)
var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
CGGetOnlineDisplayList(count, &ids, &count)

for id in ids.prefix(Int(count)) {
    let mode = CGDisplayCopyDisplayMode(id)
    let bounds = CGDisplayBounds(id)
    let pw = mode?.pixelWidth ?? 0
    let ph = mode?.pixelHeight ?? 0
    let lw = mode?.width ?? 0
    let lh = mode?.height ?? 0
    let hz = mode?.refreshRate ?? 0
    print(String(format: "id=%u active=%d online=%d main=%d mirrored=%d inMirror=%d mirrors=%u vendor=0x%x model=0x%x serial=%u origin=(%.0f,%.0f) bounds=%.0fx%.0f pixels=%dx%d points=%dx%d hz=%.2f flags=0x%x",
                 id, CGDisplayIsActive(id), CGDisplayIsOnline(id), CGDisplayIsMain(id),
                 CGDisplayIsAsleep(id), CGDisplayIsInMirrorSet(id), CGDisplayMirrorsDisplay(id),
                 CGDisplayVendorNumber(id), CGDisplayModelNumber(id), CGDisplaySerialNumber(id),
                 bounds.origin.x, bounds.origin.y, bounds.width, bounds.height,
                 pw, ph, lw, lh, hz, mode?.ioFlags ?? 0))
    if let modes = CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode] {
        let summary = modes.map { m in "\(m.width)x\(m.height)px=\(m.pixelWidth)x\(m.pixelHeight)@\(Int(m.refreshRate.rounded()))" }
        print("  modes=\(summary.joined(separator: ", "))")
    }
}
