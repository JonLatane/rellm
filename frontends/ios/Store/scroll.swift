// scroll <pid> <fx> <fy> <dx> <dy> <steps> <repeat> : trackpad gestures (with phases) over a window's fraction point; negative repeat alternates.
import CoreGraphics
import Foundation
import AppKit
let a = CommandLine.arguments
let pid = Int32(a[1])!, fx = Double(a[2])!, fy = Double(a[3])!, dx = Double(a[4])!, dy = Double(a[5])!, steps = Int(a[6])!, rep = Int(a[7])!
NSRunningApplication(processIdentifier: pid)?.activate(options: [.activateAllWindows])
let ws = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
let b = ws.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == pid }.compactMap { CGRect(dictionaryRepresentation: $0[kCGWindowBounds as String] as! CFDictionary) }.max { $0.width * $0.height < $1.width * $1.height }!
let p = CGPoint(x: b.minX + b.width * fx, y: b.minY + b.height * fy)
print("window", b, "point", p, "trusted", AXIsProcessTrusted())
CGWarpMouseCursorPosition(p)
CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
usleep(300_000)
func post(_ x: Double, _ y: Double, _ phase: Int64) {
    let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(y), wheel2: Int32(x), wheel3: 0)!
    e.location = p
    e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    e.setIntegerValueField(CGEventField(rawValue: 99)!, value: phase)
    e.post(tap: .cghidEventTap)
}
for r in 0..<rep {
    let s = r % 2 == 0 ? 1.0 : -1.0
    post(0, 0, 1)
    for _ in 0..<steps { post(dx * s, dy * s, 2); usleep(8_000) }
    post(0, 0, 4)
    usleep(20_000)
}
if a.count > 8 {
    for t in [CGEventType.leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap); usleep(80_000) }
}
