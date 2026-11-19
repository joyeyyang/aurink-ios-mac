import Foundation
import SQLite3

/// Read-only lookup into the bundled `aurink_pos_zh.sqlite` POS probability
/// table (see Vendor/aurink-pos). One prepared statement, one lock; a lookup
/// is a single indexed query, well under 1 ms, and the process never holds
/// the 60k rows in memory.
///
/// `tags` format: `"VERB:55,NOUN:45"` - UPOS tag to integer percent, decreasing.
struct KeywordPOS: Sendable {

    static let empty = KeywordPOS(db: nil, memory: [:])

    private let db: POSDatabase?
    private let memory: [String: String]

    private init(db: POSDatabase?, memory: [String: String]) {
        self.db = db
        self.memory = memory
    }

    /// In-memory form, used by tests and by any target that does not bundle
    /// the sqlite (the keyboard extension never classifies, so it gets
    /// `.empty`).
    init(memory: [String: String]) {
        self.db = nil
        self.memory = memory
    }

    /// Opens the sqlite read-only. Returns nil when the file is missing or
    /// not a database - callers then fall back to the headword lexicon.
    init?(url: URL) {
        guard let db = POSDatabase(path: url.path) else { return nil }
        self.db = db
        self.memory = [:]
    }

    /// `"VERB:55,NOUN:45"` -> `[("VERB", 55), ("NOUN", 45)]`, empty when unknown.
    func tags(for word: String) -> [(String, Int)] {
        guard !word.isEmpty else { return [] }
        let key = ChineseNormalize.toTraditional(word)
        if let db {
            guard let raw = db.tags(for: key) else { return [] }
            return parse(raw)
        }
        guard let raw = memory[key] else { return [] }
        return parse(raw)
    }

    var isEmpty: Bool { db == nil && memory.isEmpty }

    /// The table lists 60k words; "known" means the word exists with some tag.
    func isKnown(_ word: String) -> Bool {
        !tags(for: word).isEmpty
    }

    /// PROPN at 50% or more: a proper noun (person, place, brand). Two proper
    /// nouns can be exact homophones (中山/鐘山), so this is "do not guess",
    /// not "rewrite".
    func isProperNoun(_ word: String) -> Bool {
        guard let first = tags(for: word).first else { return false }
        return first.0 == "PROPN" && first.1 >= 50
    }

    private func parse(_ raw: String) -> [(String, Int)] {
        raw.split(separator: ",").compactMap { part in
            let f = part.split(separator: ":")
            guard f.count == 2, let pct = Int(f[1]) else { return nil }
            return (String(f[0]), pct)
        }
    }
}

/// The sqlite handle. `sqlite3` is not thread-safe for a shared connection,
/// and the classifier can run off the main actor, so every call takes the lock.
final class POSDatabase: @unchecked Sendable {
    private let handle: OpaquePointer
    private var statement: OpaquePointer?
    private let lock = NSLock()

    init?(path: String) {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let db else { return nil }
        guard sqlite3_prepare_v2(db,
                                 "SELECT tags FROM pos WHERE word = ?",
                                 -1, &statement, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        self.handle = db
    }

    deinit {
        lock.lock()
        if let statement { sqlite3_finalize(statement) }
        sqlite3_close(handle)
        lock.unlock()
    }

    func tags(for word: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let statement else { return nil }
        sqlite3_reset(statement)
        sqlite3_clear_bindings(statement)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = word.withCString { sqlite3_bind_text(statement, 1, $0, -1, transient) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let c = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: c)
    }
}
