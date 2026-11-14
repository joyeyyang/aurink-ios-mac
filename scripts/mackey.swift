// Debug helper (not shipped): post a keyboard shortcut with modifiers.
//   mackey <keycode> [option|command|control|shift]...
// Build: swiftc -O scripts/mackey.swift -o build/mackey
import CoreGraphics
import Foundation

let args = Array(CommandLine.arguments.dropFirst())
guard let code = args.first.flatMap(UInt16.init) else {
    FileHandle.standardError.write("usage: mackey <keycode> [modifiers...]\n".data(using: .utf8)!)
    exit(2)
}
var flags: CGEventFlags = []
for name in args.dropFirst() {
    switch name.lowercased() {
    case "option", "alt": flags.insert(.maskAlternate)
    case "command", "cmd": flags.insert(.maskCommand)
    case "control", "ctrl": flags.insert(.maskControl)
    case "shift": flags.insert(.maskShift)
    default: break
    }
}
let source = CGEventSource(stateID: .hidSystemState) ?? CGEventSource(stateID: .combinedSessionState)!
let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true)
let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
down?.flags = flags
up?.flags = flags
down?.post(tap: .cghidEventTap)
usleep(40_000)
up?.post(tap: .cghidEventTap)
