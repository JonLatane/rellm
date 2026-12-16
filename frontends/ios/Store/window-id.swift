// Prints the CoreGraphics window number of the largest normal window the process with the given PID has on screen,
// or nothing (exit 1) if it has none yet. `screencapture -l` takes that number. Needs no permissions: the window list
// shows numbers, owners and bounds to anyone (only window *titles* are protected).
//   swiftc -O window-id.swift -o window-id && ./window-id <pid>
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2, let pid = Int32(CommandLine.arguments[1]) else {
    FileHandle.standardError.write(Data("usage: window-id <pid>\n".utf8))
    exit(2)
}
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
var best: (id: Int, area: Double)?
for window in windows {
    guard (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
        (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
        let id = (window[kCGWindowNumber as String] as? NSNumber)?.intValue,
        let bounds = window[kCGWindowBounds as String] as? [String: Any],
        let width = (bounds["Width"] as? NSNumber)?.doubleValue,
        let height = (bounds["Height"] as? NSNumber)?.doubleValue,
        width >= 300, height >= 300
    else { continue }
    if best == nil || width * height > best!.area { best = (id, width * height) }
}
if let best { print(best.id) } else { exit(1) }
