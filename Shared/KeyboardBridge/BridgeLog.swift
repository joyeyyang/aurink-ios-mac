import Foundation

/// Append-only diagnostic log in the App Group, written by both the app and the
/// keyboard extension.
///
/// Why this exists: "I pressed the mic and the keyboard just spun forever" has
/// several very different causes (no full access, app suspended, command not
/// delivered, mic refused in the background, decode stuck). A keyboard
/// extension's OSLog output cannot be read from a Mac on a non-jailbroken
/// device, so the breadcrumbs go into the App Group defaults, which the user's
/// device can hand back with one `devicectl` copy.
///
/// Two keys, one per process: UserDefaults has no cross-process append, so a
/// single shared key would let the app's writes clobber the keyboard's.
enum BridgeLog {
    private static let maxLines = 200

    private static let key: String = {
        let name = ProcessInfo.processInfo.processName.lowercased()
        return name.contains("keyboard") ? "aurink.diag.kb" : "aurink.diag.app"
    }()

    private static let queue = DispatchQueue(label: "aurink.bridge.log")

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    /// Both halves of the log, merged in time order (every line begins with
    /// its HH:mm:ss.SSS timestamp, so a string sort is a time sort). Counts
    /// are per process, for the 診斷 header. Read by the app only; the
    /// keyboard's half is the whole point (its OSLog is unreachable off a Mac).
    static func merged() -> (lines: [String], appCount: Int, keyboardCount: Int) {
        let app = AurinkBridge.defaults?.stringArray(forKey: "aurink.diag.app") ?? []
        let kb = AurinkBridge.defaults?.stringArray(forKey: "aurink.diag.kb") ?? []
        return ((app + kb).sorted(), app.count, kb.count)
    }

    static func write(_ tag: String, _ message: String = "") {
        let line = "\(formatter.string(from: Date())) [\(tag)] \(message)"
        queue.async {
            guard let defaults = AurinkBridge.defaults else { return }
            var lines = defaults.stringArray(forKey: key) ?? []
            lines.append(line)
            if lines.count > maxLines { lines.removeFirst(lines.count - maxLines) }
            defaults.set(lines, forKey: key)
        }
    }
}
