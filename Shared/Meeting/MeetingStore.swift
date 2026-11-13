import Foundation
import Observation

/// Persists finished and in-progress meetings as one JSON file in Application Support.
/// (Slice E owns app-wide storage and settings; meetings keep their own file so slices do not collide.)
@MainActor @Observable
final class MeetingStore {
    private(set) var sessions: [MeetingSession] = []
    private let url: URL

    init(url: URL? = nil) {
        if let url { self.url = url } else {
            let dir = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
                ?? FileManager.default.temporaryDirectory
            let folder = dir.appendingPathComponent("Aurink", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            self.url = folder.appendingPathComponent("meetings.json")
        }
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: url) else { return }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        sessions = (try? dec.decode([MeetingSession].self, from: data)) ?? []
    }

    func save(_ s: MeetingSession) {
        if let i = sessions.firstIndex(where: { $0.id == s.id }) { sessions[i] = s } else { sessions.insert(s, at: 0) }
        flush()
    }

    func delete(_ id: UUID) {
        sessions.removeAll { $0.id == id }
        flush()
    }

    private func flush() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(sessions) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
