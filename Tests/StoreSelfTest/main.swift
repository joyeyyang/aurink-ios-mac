import Foundation

// Runs the Store logic on the CI Mac: swiftc Shared/Store/*.swift Tests/StoreSelfTest/main.swift
var failures = 0
func check(_ ok: Bool, _ name: String) {
    print((ok ? "PASS " : "FAIL ") + name)
    if !ok { failures += 1 }
}

@MainActor func run() {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("aurink-test-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

    // History: add, persist, reload, search, prune, groups
    let file = tmp.appendingPathComponent("history.json")
    let h = HistoryStore(fileURL: file)
    let now = Date()
    check(h.add(text: "   ") == nil, "empty text is rejected")
    h.add(text: "今天的第一句", date: now)
    h.add(text: "Old note", date: now.addingTimeInterval(-40 * 86_400))
    h.add(text: "會議紀錄", kind: .meeting, duration: 60, date: now.addingTimeInterval(-86_400))
    check(h.records.count == 3, "three records added")
    check(h.records.first?.text == "今天的第一句", "newest first")
    let h2 = HistoryStore(fileURL: file)
    check(h2.records.count == 3 && h2.records.last?.text == "Old note", "records survive reload")
    check(h2.records.contains { $0.kind == .meeting && $0.duration == 60 }, "kind and duration survive reload")
    check(h2.search("note").count == 1, "search finds English, case-insensitive")
    check(h2.search("第一").count == 1, "search finds Chinese")
    let g = h2.groups(now: now)
    check(g.count == 3 && g[0].title.hasPrefix("今天") && g[1].title.hasPrefix("昨天"), "groups titled 今天 / 昨天")
    h2.prune(keepDays: 30, now: now)
    check(h2.records.count == 2, "prune 30 days drops the 40-day-old record")
    h2.prune(keepDays: 0, now: now)
    check(h2.records.count == 2, "prune 0 keeps everything")
    let id = h2.records[0].id
    h2.delete(id)
    check(HistoryStore(fileURL: file).records.count == 1, "delete persists")
    h2.clear()
    check(HistoryStore(fileURL: file).records.isEmpty, "clear persists")

    // Settings: defaults, persistence
    let suite = "aurink.selftest.\(UUID().uuidString)"
    let d = UserDefaults(suiteName: suite)!
    let s = SettingsStore(defaults: d)
    check(s.language == 0 && s.strength == 1 && s.offlineOnly && s.keepIndex == 1 && s.autoPaste, "settings defaults")
    check(s.llmModelID == ModelCatalog.defaultLLMID && !s.onboardingDone, "model and onboarding defaults")
    s.language = 1; s.strength = 2; s.keepIndex = 0; s.autoPaste = false; s.onboardingDone = true
    s.llmModelID = "llm-qwen3.5-0.8b-q4-k-m"
    let s2 = SettingsStore(defaults: d)
    check(s2.language == 1 && s2.strength == 2 && s2.keepIndex == 0 && !s2.autoPaste, "settings persist")
    check(s2.onboardingDone && s2.llmModelID == "llm-qwen3.5-0.8b-q4-k-m", "model choice and onboarding persist")
    check(s2.keepDays == 7 && s2.languageCode == "zh" && s2.strengthName == "strong", "derived settings values")
    d.removePersistentDomain(forName: suite)

    // Model manager: status from disk, verify, delete
    let root = tmp.appendingPathComponent("models")
    let m = ModelManager(root: { root })
    let tokens = ModelCatalog.spec("asr-whisper-cpp-small-q5")!
    check(m.status(of: tokens) == .notDownloaded && !m.asrReady, "model starts not downloaded")
    let blob = tmp.appendingPathComponent("blob")
    try? Data("hello".utf8).write(to: blob)
    let helloHash = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
    check(ModelManager.sha256Hex(of: blob) == helloHash, "sha256 matches known value")
    let dest = root.appendingPathComponent("x/y.bin")
    check(ModelManager.verifyAndInstall(tmp: blob, dest: dest, bytes: 5, sha256: "00") != nil, "bad checksum is rejected")
    try? Data("hello".utf8).write(to: blob)
    check(ModelManager.verifyAndInstall(tmp: blob, dest: dest, bytes: 5, sha256: helloHash) == nil
          && FileManager.default.fileExists(atPath: dest.path), "good file is installed")
    // Wrong-size file on disk is not "ready"
    let tokURL = m.fileURL(tokens)
    try? FileManager.default.createDirectory(at: tokURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? Data("short".utf8).write(to: tokURL)
    m.refresh()
    check(m.status(of: tokens) == .notDownloaded, "wrong size is not ready")
    try? Data(count: Int(tokens.bytes)).write(to: tokURL)
    m.refresh()
    check(m.status(of: tokens) == .ready, "right size is ready")
    m.delete(tokens)
    check(m.status(of: tokens) == .notDownloaded && !FileManager.default.fileExists(atPath: tokURL.path), "delete removes the file")
    check(m.asrDirectory.path.hasSuffix("asr/whisper-cpp"), "asr directory points at the whisper.cpp folder")
    check(ModelCatalog.activeASR.count == 1 && !ModelCatalog.activeASR.contains { $0.file.hasPrefix("asr/dolphin/") }, "dolphin files do not block asrReady")
    check(m.llmPath(selectedID: ModelCatalog.defaultLLMID) == nil, "no llm path before download")

    try? FileManager.default.removeItem(at: tmp)
}

MainActor.assumeIsolated { run() }
print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
