import Foundation

/// Where Aurink keeps its files and defaults.
/// The App Group is used when the target is entitled to it (so the app and the keyboard
/// extension see the same data). Otherwise everything stays in the app's own sandbox.
enum AppPaths {
    static let appGroupID = "group.com.joyeyyang.aurink"

    /// Overridable so tests can point the store at a temp folder.
    nonisolated(unsafe) static var overrideRoot: URL?

    static var root: URL {
        if let overrideRoot { return ensure(overrideRoot) }
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return ensure(group.appendingPathComponent("Aurink", isDirectory: true))
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return ensure(base.appendingPathComponent("Aurink", isDirectory: true))
    }

    static var modelsDir: URL { ensure(root.appendingPathComponent("models", isDirectory: true)) }
    static var historyFile: URL { root.appendingPathComponent("history.json") }

    static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    @discardableResult
    private static func ensure(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
