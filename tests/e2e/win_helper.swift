import CoreGraphics
import Foundation

// Portable E2E helper for MacHUD GUI tests:
//   win_helper list   -> JSON of MacHUD HUD windows (excluding tiny Menu Bar item)
//   win_helper hotkey -> Posts Ctrl+Option+H global hotkey via CGEvent
let args = CommandLine.arguments
let mode = args.count > 1 ? args[1] : "list"

if mode == "hotkey" {
    let src = CGEventSource(stateID: .hidSystemState)
    let keyCode: CGKeyCode = 4 // kVK_ANSI_H
    let flags: CGEventFlags = [.maskControl, .maskAlternate]
    if let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
       let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false) {
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        usleep(40_000)
        up.post(tap: .cghidEventTap)
        print("OK")
        exit(0)
    }
    exit(1)
}

func dumpWindows(option: CGWindowListOption) -> [[String: Any]] {
    guard let list = CGWindowListCopyWindowInfo(option, kCGNullWindowID) as? [[String: Any]] else { return [] }
    var out: [[String: Any]] = []
    for w in list {
        guard let owner = w[kCGWindowOwnerName as String] as? String, owner == "MacHUD" else { continue }
        guard let bounds = w[kCGWindowBounds as String] as? [String: Any] else { continue }
        let width = (bounds["Width"] as? Double) ?? 0
        if width < 200 { continue }
        out.append([
            "id": w[kCGWindowNumber as String] ?? 0,
            "layer": w[kCGWindowLayer as String] ?? 0,
            "x": bounds["X"] ?? 0,
            "y": bounds["Y"] ?? 0,
            "w": width,
            "h": bounds["Height"] ?? 0,
            "onscreen": w[kCGWindowIsOnscreen as String] ?? false
        ])
    }
    return out
}

let result: [String: Any] = [
    "onscreen": dumpWindows(option: [.optionOnScreenOnly, .excludeDesktopElements]),
    "onscreen_all": dumpWindows(option: [.optionOnScreenOnly]),
    "all": dumpWindows(option: [.optionAll])
]
let data = try JSONSerialization.data(withJSONObject: result, options: [])
print(String(data: data, encoding: .utf8)!)
