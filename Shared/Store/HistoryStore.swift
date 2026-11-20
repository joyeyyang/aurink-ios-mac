import Foundation
import Observation

struct HistoryRecord: Identifiable, Codable, Equatable {
    enum Kind: String, Codable { case plain, meeting, todo }
    var id: UUID = UUID()
    var date: Date = Date()
    /// Text straight from speech recognition (may be empty).
    var raw: String = ""
    /// Final text (polished, or the meeting title/summary).
    var text: String
    var kind: Kind = .plain
    var duration: TimeInterval?
    /// True when the take failed after speech was recognised (kept so the raw
    /// words are not lost). Old records decode as false.
    var failed: Bool = false
}

/// One day of history for the list screen.
struct HistoryGroup: Identifiable {
    let id: Date
    var title: String
    var records: [HistoryRecord]
}

/// Persistent history, a single JSON file written atomically.
/// Slices that produce text (recorder, keyboard, meeting) call `add`.
@MainActor @Observable
final class HistoryStore {
    static let shared = HistoryStore()

    private(set) var records: [HistoryRecord] = []
    private let fileURL: URL?

    /// `fileURL` nil means the default location in `AppPaths`.
    init(fileURL: URL? = nil, autoload: Bool = true) {
        self.fileURL = fileURL
        if autoload { load() }
    }

    private var url: URL { fileURL ?? AppPaths.historyFile }

    func load() {
        guard let data = try? Data(contentsOf: url) else { records = []; return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        records = ((try? dec.decode([HistoryRecord].self, from: data)) ?? [])
            .sorted { $0.date > $1.date }
    }

    func save() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(records) else { return }
        try? data.write(to: url, options: .atomic)
    }

    @discardableResult
    func add(text: String, raw: String = "", kind: HistoryRecord.Kind = .plain,
             duration: TimeInterval? = nil, date: Date = Date(), failed: Bool = false) -> HistoryRecord? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let rec = HistoryRecord(date: date, raw: raw, text: trimmed, kind: kind, duration: duration, failed: failed)
        records.append(rec)
        records.sort { $0.date > $1.date }
        save()
        return rec
    }

    /// Rewrites an existing record in place. The provisional entry written from
    /// the raw transcript gets its polished text (and duration) here; an id that
    /// was deleted meanwhile is ignored.
    func update(id: UUID, text: String, raw: String? = nil,
                duration: TimeInterval? = nil, failed: Bool? = nil) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { records[i].text = trimmed }
        if let raw { records[i].raw = raw }
        if let duration { records[i].duration = duration }
        if let failed { records[i].failed = failed }
        save()
    }

    func delete(_ id: UUID) {
        records.removeAll { $0.id == id }
        save()
    }

    func clear() {
        records = []
        save()
    }

    /// Drops records older than `days`. 0 keeps everything.
    func prune(keepDays days: Int, now: Date = Date()) {
        guard days > 0 else { return }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        let before = records.count
        records.removeAll { $0.date < cutoff }
        if records.count != before { save() }
    }

    func search(_ query: String) -> [HistoryRecord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return records }
        return records.filter { $0.text.localizedCaseInsensitiveContains(q) || $0.raw.localizedCaseInsensitiveContains(q) }
    }

    /// Groups records by calendar day, newest first.
    func groups(matching query: String = "", now: Date = Date(), calendar: Calendar = .current) -> [HistoryGroup] {
        var order: [Date] = []
        var buckets: [Date: [HistoryRecord]] = [:]
        for r in search(query) {
            let d = calendar.startOfDay(for: r.date)
            if buckets[d] == nil { order.append(d); buckets[d] = [] }
            buckets[d]?.append(r)
        }
        let today = calendar.startOfDay(for: now)
        return order.map { day in
            let c = calendar.dateComponents([.month, .day], from: day)
            let md = "\(c.month ?? 0)月\(c.day ?? 0)日"
            let diff = calendar.dateComponents([.day], from: day, to: today).day ?? 0
            let title = diff == 0 ? "今天 — \(md)" : diff == 1 ? "昨天 — \(md)" : md
            return HistoryGroup(id: day, title: title, records: buckets[day] ?? [])
        }
    }

    /// Debug only: fills an empty history so simulator screenshots show real rows.
    func seedForScreenshots() {
        guard records.isEmpty else { return }
        let now = Date()
        add(text: "下週三的 review 改成下午兩點。麻煩你把最新版設計稿傳給我。", date: now.addingTimeInterval(-600))
        add(text: "V8 訓練進度同步 — 42:18 · 3 位講者", kind: .meeting, duration: 2538, date: now.addingTimeInterval(-3_600))
        add(text: "The deploy is blocked: the migration script keeps timing out.", date: now.addingTimeInterval(-7_200))
        add(text: "記得把授權標成 CC BY-SA,跟乾淨授權分開。", kind: .todo, date: now.addingTimeInterval(-10_800))
        add(text: "動效不要太花俏,讓它不要那麼生硬就好。", date: now.addingTimeInterval(-90_000))
    }
}
