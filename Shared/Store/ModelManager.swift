import Foundation
import CryptoKit
import Observation

struct ModelSpec: Identifiable, Hashable {
    enum Role: String { case asr, llm, diarization }
    let id: String
    let role: Role
    let title: String
    let summary: String
    let url: URL
    /// Path under the models directory.
    let file: String
    let bytes: Int64
    let sha256: String
    /// Needed for the app to work (not optional).
    let required: Bool
}

/// Models and sizes come from hushkey's models/manifest.json (download = true entries, plus the LLM choices).
enum ModelCatalog {
    /// The tier a fresh install uses for polish. Measured on the same prompt
    /// (252-261 tokens) and three dictations: the Light 0.8B returned the text
    /// in 2.0-2.3 s, the Pro 2B in 4.0-5.0 s, and the 2B dropped a detail
    /// ("記得帶名片") on one of them. The bigger tier stays selectable for
    /// users who want it, but it is not the default for dictation.
    static let defaultLLMID = "llm-qwen3.5-0.8b-q4-k-m"

    /// Folder (under asr/) of the speech model in use. Mirrors ASRModelKind.current (same UserDefaults key).
    static var asrFolder: String {
        UserDefaults.standard.string(forKey: "asrModelKind") == "dolphinBaseInt8" ? "asr/dolphin/" : "asr/whisper-cpp/"
    }
    /// Only the files of the selected speech model; the other models' files never block or download.
    static var activeASR: [ModelSpec] {
        let files = ASRModelKind.current.requiredFiles
        return all.filter { spec in
            spec.role == .asr && files.contains { spec.file.hasSuffix("/" + $0) }
        }
    }

    static let all: [ModelSpec] = [
        ModelSpec(id: "asr-whisper-cpp-small-q5", role: .asr, title: "語音辨識 Whisper small",
                  summary: "whisper.cpp,中英混合與專有名詞較穩,190 MB",
                  url: URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin")!,
                  file: "asr/whisper-cpp/ggml-small-q5_1.bin", bytes: 190_085_487,
                  sha256: "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb", required: true),
        ModelSpec(id: "asr-whisper-cpp-medium-q5", role: .asr, title: "語音辨識 Whisper medium",
                  summary: "whisper.cpp medium q5,比 small 更準但較慢,539 MB",
                  url: URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-medium-q5_0.bin")!,
                  file: "asr/whisper-cpp/ggml-medium-q5_0.bin", bytes: 539_212_467,
                  sha256: "19fea4b380c3a618ec4723c3eef2eb785ffba0d0538cf43f8f235e7b3b34220f", required: false),
        ModelSpec(id: "asr-whisper-cpp-large-v3-turbo-q5", role: .asr, title: "語音辨識 Whisper large-v3-turbo",
                  summary: "whisper.cpp large-v3-turbo q5_0,準確度最高但最慢、最耗電,574 MB",
                  url: URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin")!,
                  file: "asr/whisper-cpp/ggml-large-v3-turbo-q5_0.bin", bytes: 574_041_195,
                  sha256: "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2", required: false),
        ModelSpec(id: "asr-dolphin-base-int8", role: .asr, title: "語音辨識 Dolphin base",
                  summary: "40 種東方語言、22 種中文方言(含閩南語),99 MB",
                  url: URL(string: "https://huggingface.co/csukuangfj/sherpa-onnx-dolphin-base-ctc-multi-lang-int8-2025-04-02/resolve/main/model.int8.onnx")!,
                  file: "asr/dolphin/model.int8.onnx", bytes: 103_729_802,
                  sha256: "a3aa46c97f3f60f135ff949793cb05fabe7a0b3c484dc2e3cc699d354ee11b76", required: true),
        ModelSpec(id: "asr-dolphin-base-tokens", role: .asr, title: "辨識字典檔",
                  summary: "要跟辨識模型放在一起,493 KB",
                  url: URL(string: "https://huggingface.co/csukuangfj/sherpa-onnx-dolphin-base-ctc-multi-lang-int8-2025-04-02/resolve/main/tokens.txt")!,
                  file: "asr/dolphin/tokens.txt", bytes: 504_662,
                  sha256: "c3788261a51df1899ea4b210b552cd42139204de72c0ad60f6cebb199078872e", required: true),
        ModelSpec(id: "llm-qwen3.5-2b-q4-k-m", role: .llm, title: "Aurink 1 Pro · 2B",
                  summary: "預設。Aurink 1 微調版,改寫與整理品質較好,2.0 GB",
                  url: URL(string: "https://huggingface.co/joyyang0429/aurink1-pro-2b-gguf/resolve/main/aurink1-pro-2b-q8_0.gguf")!,
                  file: "llm/aurink1-pro-2b-q8_0.gguf", bytes: 2_012_010_112,
                  sha256: "40c1ec6e63bacaaf6781d3b5513940a00f6cf3c4c271d7486f356cf44264af72", required: true),
        ModelSpec(id: "llm-qwen3.5-0.8b-q4-k-m", role: .llm, title: "Aurink 1 Light · 0.8B",
                  summary: "Aurink 1 微調版。最快、最省記憶體,適合逐句潤飾,510 MB",
                  url: URL(string: "https://huggingface.co/joyyang0429/aurink1-light-08b-gguf/resolve/main/aurink1-light-08b-q4_k_m.gguf")!,
                  file: "llm/aurink1-light-08b-q4_k_m.gguf", bytes: 534_701_824,
                  sha256: "ad3e02ba6936d96bd42f38dc67c42235c0e28c2eaa405d0470ad2ee497f91876", required: false),
        ModelSpec(id: "llm-qwen3.5-2b-q5-k-m", role: .llm, title: "替代 · 2B Q5",
                  summary: "Aurink 1 Pro 的替代量化。檔案較大,品質略好,1.4 GB",
                  url: URL(string: "https://huggingface.co/unsloth/Qwen3.5-2B-GGUF/resolve/main/Qwen3.5-2B-Q5_K_M.gguf")!,
                  file: "llm/Qwen3.5-2B-Q5_K_M.gguf", bytes: 1_435_238_656,
                  sha256: "1885b3a9195f8cc09da9a7a7a75afdc1e8d5cbf9fc4a499c3961dddea37098ac", required: false),
        ModelSpec(id: "llm-qwen3.5-4b-q4-k-m", role: .llm, title: "潤飾 Qwen3.5 4B · Q4",
                  summary: "品質最好,建議在 Mac 使用,2.6 GB",
                  url: URL(string: "https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/main/Qwen3.5-4B-Q4_K_M.gguf")!,
                  file: "llm/Qwen3.5-4B-Q4_K_M.gguf", bytes: 2_740_937_888,
                  sha256: "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4", required: false),
        ModelSpec(id: "diar-segmentation-pyannote3", role: .diarization, title: "說話人切分 pyannote 3.0",
                  summary: "會議結束時分辨說話人的切分模型(sherpa-onnx,int8),1.5 MB",
                  url: URL(string: "https://huggingface.co/csukuangfj/sherpa-onnx-pyannote-segmentation-3-0/resolve/main/model.int8.onnx")!,
                  file: "diarization/seg-pyannote3.int8.onnx", bytes: 1_540_506,
                  sha256: "d582f4b4c6b48205de7e0643c57df0df5615a3c176189be3fc461e9d18827b5d", required: false),
        ModelSpec(id: "diar-embedding-campplus", role: .diarization, title: "聲紋嵌入 CAM++",
                  summary: "3D-Speaker 中文聲紋嵌入,27 MB;要換別的嵌入模型改這一條即可",
                  url: URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/3dspeaker_speech_campplus_sv_zh-cn_16k-common.onnx")!,
                  file: "diarization/campplus.onnx", bytes: 28_281_138,
                  sha256: "f682b514c05d947ee3fa91cd6ec6c5c7543479a128373fa29b1faedccd21fd11", required: false),
    ]

    static func spec(_ id: String) -> ModelSpec? { all.first { $0.id == id } }

    /// LLMs offered in the picker. The 4B model needs ~3 GB resident next to
    /// whisper and the app itself, which an 8 GB iPhone cannot spare without
    /// jetsam kills, so it is hidden there (Mac and larger iPads still see it).
    static var visibleLLMs: [ModelSpec] {
        let llms = all.filter { $0.role == .llm }
        #if os(iOS)
        if ProcessInfo.processInfo.physicalMemory < 12_000_000_000 {
            return llms.filter { $0.id != "llm-qwen3.5-4b-q4-k-m" }
        }
        #endif
        return llms
    }
}

enum ModelStatus: Equatable {
    case notDownloaded
    case downloading(Double)
    case verifying
    case ready
    case failed(String)
}

/// Download and delete only. Loading models into memory is slices A and B.
@MainActor @Observable
final class ModelManager {
    static let shared = ModelManager()

    private(set) var status: [String: ModelStatus] = [:]
    @ObservationIgnored private var sessions: [String: URLSession] = [:]
    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
    @ObservationIgnored private let rootProvider: () -> URL

    init(root: @escaping () -> URL = { AppPaths.modelsDir }) {
        self.rootProvider = root
        refresh()
    }

    func fileURL(_ spec: ModelSpec) -> URL { rootProvider().appendingPathComponent(spec.file) }

    func status(of spec: ModelSpec) -> ModelStatus { status[spec.id] ?? .notDownloaded }

    /// Re-reads the disk. A file counts as ready when its size matches the manifest.
    func refresh() {
        for spec in ModelCatalog.all {
            switch status[spec.id] {
            case .downloading?, .verifying?: continue
            default: break
            }
            let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL(spec).path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value
            status[spec.id] = (size == spec.bytes) ? .ready : .notDownloaded
        }
    }

    func isReady(_ id: String) -> Bool {
        guard let s = ModelCatalog.spec(id) else { return false }
        return status(of: s) == .ready
    }

    /// Speech model (weights + tokens) present.
    var asrReady: Bool { ModelCatalog.activeASR.allSatisfy { status(of: $0) == .ready } }

    /// Local path of the selected polish model, nil when not downloaded. Slice B reads this.
    func llmPath(selectedID: String) -> URL? {
        guard let s = ModelCatalog.spec(selectedID), s.role == .llm, status(of: s) == .ready else { return nil }
        return fileURL(s)
    }

    /// Local paths of the diarization models, nil until both are downloaded.
    /// Meeting mode (slice D) reads these at the end of a meeting.
    var diarizationFiles: (segmentation: URL, embedding: URL)? {
        guard let seg = ModelCatalog.spec("diar-segmentation-pyannote3"),
              let emb = ModelCatalog.spec("diar-embedding-campplus"),
              status(of: seg) == .ready, status(of: emb) == .ready else { return nil }
        return (fileURL(seg), fileURL(emb))
    }

    /// Folder holding the ASR model and its tokens file (the ASR engine loads from here).
    /// To swap the speech model, change the `.asr` entries in ModelCatalog; nothing else here is model specific.
    var asrDirectory: URL {
        let rel = ModelCatalog.activeASR.first?.file ?? "asr/model.int8.onnx"
        return rootProvider().appendingPathComponent(rel).deletingLastPathComponent()
    }

    func download(_ spec: ModelSpec) {
        switch status(of: spec) {
        case .downloading, .verifying, .ready: return
        default: break
        }
        status[spec.id] = .downloading(0)
        let delegate = DownloadDelegate(
            onProgress: { [weak self] p in Task { @MainActor in self?.progress(spec, p) } },
            onFinish: { [weak self] tmp, err in Task { @MainActor in self?.finish(spec, tmp, err) } })
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        sessions[spec.id] = session
        let task = session.downloadTask(with: spec.url)
        tasks[spec.id] = task
        task.resume()
    }

    /// Downloads everything the app needs (speech + the selected polish model).
    func downloadRequired(llmID: String) {
        for s in ModelCatalog.all where ModelCatalog.activeASR.contains(where: { $0.id == s.id }) || s.id == llmID { download(s) }
    }

    func cancel(_ spec: ModelSpec) {
        tasks[spec.id]?.cancel()
        cleanup(spec.id)
        status[spec.id] = .notDownloaded
    }

    func delete(_ spec: ModelSpec) {
        cancel(spec)
        try? FileManager.default.removeItem(at: fileURL(spec))
        status[spec.id] = .notDownloaded
    }

    private func cleanup(_ id: String) {
        sessions[id]?.invalidateAndCancel()
        sessions[id] = nil
        tasks[id] = nil
    }

    private func progress(_ spec: ModelSpec, _ p: Double) {
        if case .downloading? = status[spec.id] { status[spec.id] = .downloading(p) }
    }

    private func finish(_ spec: ModelSpec, _ tmp: URL?, _ err: Error?) {
        cleanup(spec.id)
        guard case .downloading? = status[spec.id] else {
            if let tmp { try? FileManager.default.removeItem(at: tmp) }
            return
        }
        if let err {
            status[spec.id] = .failed(err.localizedDescription)
            return
        }
        guard let tmp else { status[spec.id] = .failed("下載失敗"); return }
        status[spec.id] = .verifying
        let dest = fileURL(spec)
        let bytes = spec.bytes
        let hash = spec.sha256
        let id = spec.id
        DispatchQueue.global(qos: .utility).async {
            let result = ModelManager.verifyAndInstall(tmp: tmp, dest: dest, bytes: bytes, sha256: hash)
            Task { @MainActor [weak self] in self?.status[id] = result ?? .ready }
        }
    }

    /// Returns nil on success, or the failure status.
    nonisolated static func verifyAndInstall(tmp: URL, dest: URL, bytes: Int64, sha256: String) -> ModelStatus? {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: tmp) }
        let attrs = try? fm.attributesOfItem(atPath: tmp.path)
        guard (attrs?[.size] as? NSNumber)?.int64Value == bytes else { return .failed("檔案大小不符") }
        guard let hash = sha256Hex(of: tmp), hash == sha256 else { return .failed("檢查碼不符,請重新下載") }
        do {
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.moveItem(at: tmp, to: dest)
            return nil
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    nonisolated static func sha256Hex(of url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while true {
            let chunk = (try? h.read(upToCount: 1 << 20)) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let onProgress: @Sendable (Double) -> Void
    let onFinish: @Sendable (URL?, Error?) -> Void
    private var done = false

    init(onProgress: @escaping @Sendable (Double) -> Void, onFinish: @escaping @Sendable (URL?, Error?) -> Void) {
        self.onProgress = onProgress
        self.onFinish = onFinish
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 { onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard !done else { return }
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            done = true
            onFinish(nil, NSError(domain: "Aurink", code: http.statusCode,
                                  userInfo: [NSLocalizedDescriptionKey: "伺服器回應 \(http.statusCode)"]))
            return
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: tmp)
            done = true
            onFinish(tmp, nil)
        } catch {
            done = true
            onFinish(nil, error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !done, let error else { return }
        done = true
        onFinish(nil, error)
    }
}
