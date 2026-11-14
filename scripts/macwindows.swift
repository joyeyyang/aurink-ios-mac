// Debug helper (not shipped): list on-screen windows as "id<TAB>owner<TAB>name<TAB>bounds",
// so `screencapture -l <id>` can capture one window without anything stacked on top of it.
// Build: swiftc -O scripts/macwindows.swift -o build/macwindows
import CoreGraphics
import Foundation

let options = CGWindowListOption(arrayLiteral: .optionOnScreenOnly, .excludeDesktopElements)
guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
    exit(1)
}
let positional = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("--") }
let includePanels = CommandLine.arguments.contains("--all-layers")
let filter = positional.first?.lowercased()
for info in list {
    let owner = (info[kCGWindowOwnerName as String] as? String) ?? "?"
    let name = (info[kCGWindowName as String] as? String) ?? ""
    if let filter, !owner.lowercased().contains(filter), !name.lowercased().contains(filter) { continue }
    let id = (info[kCGWindowNumber as String] as? Int) ?? 0
    let layer = (info[kCGWindowLayer as String] as? Int) ?? 0
    // Panels (the dictation HUD) sit above layer 0, so show every layer unless
    // asked for the plain window layer only.
    if !includePanels, layer != 0 { continue }
    if includePanels, layer == 0, info[kCGWindowIsOnscreen as String] == nil { continue }
    var bounds = ""
    if let b = info[kCGWindowBounds as String] as? [String: CGFloat] {
        bounds = "\(Int(b["X"] ?? 0)),\(Int(b["Y"] ?? 0)),\(Int(b["Width"] ?? 0)),\(Int(b["Height"] ?? 0))"
    }
    print("\(id)\t\(owner)\t\(name)\t\(bounds)")
}
