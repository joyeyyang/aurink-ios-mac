import Foundation

/// Slice C: shared contract between the app and the keyboard extension.
/// Transport: App Group UserDefaults (state + text) and Darwin notifications (wake-ups).
/// The keyboard extension needs "Allow Full Access" (RequestsOpenAccess) to read the shared container.
enum AurinkBridge {
    static let appGroupID = "group.com.joyeyyang.aurink"
    static let urlScheme = "aurink"

    static let snapshotKey = "aurink.session.snapshot"
    static let commandKey = "aurink.session.command"
    static let heartbeatKey = "aurink.app.heartbeat"

    /// Heartbeat older than this means the app is not alive to record in the background.
    static let heartbeatTTL: TimeInterval = 6
    /// A recording snapshot not refreshed for this long is considered dead (app killed).
    static let staleAfter: TimeInterval = 90

    enum SessionState: String, Codable {
        case idle, launching, recording, processing, ready, failed
    }

    struct Snapshot: Codable, Equatable {
        var state: SessionState = .idle
        var sessionID: String = ""
        var text: String? = nil
        var errorMessage: String? = nil
        /// Machine-readable counterpart of `errorMessage`. "bg-mic" means iOS
        /// refused to open the microphone because the app is in the background.
        var errorCode: String? = nil
        var updatedAt: Date = .distantPast
        var startedAt: Date? = nil
        /// Set by the keyboard once the text was inserted, so it is never inserted twice.
        var consumed: Bool = false
    }

    enum Command: String, Codable {
        case start, stop, cancel
    }

    struct CommandEnvelope: Codable, Equatable {
        var command: Command
        var sessionID: String
        var issuedAt: Date
    }

    enum Note {
        static let snapshotChanged = "com.joyeyyang.aurink.session.changed"
        static let commandIssued = "com.joyeyyang.aurink.session.command"
        /// Posted by the keyboard every time it appears, so a live app can
        /// prewarm ASR before the first mic tap instead of during it.
        static let keyboardActive = "com.joyeyyang.aurink.keyboard.active"
    }

    static var defaults: UserDefaults? { UserDefaults(suiteName: appGroupID) }

    // MARK: Snapshot

    static func readSnapshot() -> Snapshot {
        guard let data = defaults?.data(forKey: snapshotKey),
              let snap = try? JSONDecoder().decode(Snapshot.self, from: data) else { return Snapshot() }
        return snap
    }

    static func writeSnapshot(_ snap: Snapshot, notify: Bool = true) {
        var s = snap
        s.updatedAt = Date()
        if let data = try? JSONEncoder().encode(s) { defaults?.set(data, forKey: snapshotKey) }
        if notify { DarwinNotifier.post(Note.snapshotChanged) }
    }

    static func updateSnapshot(_ change: (inout Snapshot) -> Void) {
        var s = readSnapshot()
        change(&s)
        writeSnapshot(s)
    }

    /// True when a non-terminal session has not been refreshed recently.
    static func isStale(_ s: Snapshot, now: Date = Date()) -> Bool {
        switch s.state {
        case .launching, .recording, .processing: return now.timeIntervalSince(s.updatedAt) > staleAfter
        default: return false
        }
    }

    // MARK: Commands (keyboard -> app)

    static func send(_ command: Command, sessionID: String) {
        let env = CommandEnvelope(command: command, sessionID: sessionID, issuedAt: Date())
        if let data = try? JSONEncoder().encode(env) { defaults?.set(data, forKey: commandKey) }
        DarwinNotifier.post(Note.commandIssued)
    }

    static func readCommand() -> CommandEnvelope? {
        guard let data = defaults?.data(forKey: commandKey) else { return nil }
        return try? JSONDecoder().decode(CommandEnvelope.self, from: data)
    }

    // MARK: Heartbeat (app -> keyboard)

    static func beat() { defaults?.set(Date().timeIntervalSince1970, forKey: heartbeatKey) }

    static func appIsAlive(now: Date = Date()) -> Bool {
        let t = defaults?.double(forKey: heartbeatKey) ?? 0
        return t > 0 && now.timeIntervalSince1970 - t < heartbeatTTL
    }

    // MARK: Diagnostics

    /// Lifecycle breadcrumb for both processes; see `BridgeLog`.
    static func diag(_ tag: String, _ message: String = "") { BridgeLog.write(tag, message) }

    // MARK: URL

    static func dictationURL(sessionID: String) -> URL? {
        URL(string: "\(urlScheme)://dictate?session=\(sessionID)")
    }

    static func sessionID(from url: URL) -> String? {
        guard url.scheme == urlScheme, url.host == "dictate",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        return items.first(where: { $0.name == "session" })?.value
    }
}

/// Thin wrapper over the Darwin notify center (works across processes, carries no payload).
final class DarwinNotifier {
    private let name: String
    private let handler: () -> Void

    init(name: String, handler: @escaping () -> Void) {
        self.name = name
        self.handler = handler
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(
            center,
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                let me = Unmanaged<DarwinNotifier>.fromOpaque(observer).takeUnretainedValue()
                DispatchQueue.main.async { me.handler() }
            },
            name as CFString,
            nil,
            .deliverImmediately
        )
    }

    deinit {
        CFNotificationCenterRemoveObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            CFNotificationName(name as CFString),
            nil
        )
    }

    static func post(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(name as CFString),
            nil, nil, true
        )
    }
}
