// Debug helper (not shipped): post real mouse events at global screen points.
// System Events' "click at" is ignored by the Simulator; a CGEvent tap is not.
//
//   mactap <x> <y>                     click
//   mactap <x1> <y1> <x2> <y2> [ms]    drag (default 350 ms)
//
// Build: swiftc -O scripts/mactap.swift -o build/mactap
import CoreGraphics
import Foundation

func post(_ type: CGEventType, _ point: CGPoint, _ source: CGEventSource) {
    CGEvent(mouseEventSource: source, mouseType: type,
            mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
}

let args = CommandLine.arguments.dropFirst().compactMap(Double.init)
let source = CGEventSource(stateID: .hidSystemState) ?? CGEventSource(stateID: .combinedSessionState)!
guard let firstX = args.first, let firstY = args.dropFirst().first else {
    FileHandle.standardError.write("usage: mactap <x> <y> | mactap <x1> <y1> <x2> <y2> [ms]\n".data(using: .utf8)!)
    exit(2)
}
let start = CGPoint(x: firstX, y: firstY)

if args.count >= 4 {
    let end = CGPoint(x: args[2], y: args[3])
    let durationMs = args.count >= 5 ? args[4] : 350
    post(.mouseMoved, start, source)
    usleep(120_000)
    post(.leftMouseDown, start, source)
    let steps = 24
    for i in 1...steps {
        let t = Double(i) / Double(steps)
        let p = CGPoint(x: start.x + (end.x - start.x) * t,
                        y: start.y + (end.y - start.y) * t)
        post(.leftMouseDragged, p, source)
        usleep(UInt32(durationMs * 1000 / Double(steps)))
    }
    post(.leftMouseUp, end, source)
} else {
    post(.mouseMoved, start, source)
    usleep(150_000)
    post(.leftMouseDown, start, source)
    usleep(80_000)
    post(.leftMouseUp, start, source)
}
