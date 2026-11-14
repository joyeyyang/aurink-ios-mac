import Foundation

/// Demo mode: the whole chain (錄音 → 辨識 → 改寫 → 貼上) with a fake recogniser
/// and a fake model, so the wiring can be walked end to end before the real
/// weights are on the device.
///
/// Why this exists: the real path needs a 190 MB whisper ggml and a 0.5-1.2 GB
/// GGUF. That is the right thing to ship and the wrong thing to require while
/// the glue is still being built.
///
/// It is never on by default, and it never pretends: every box it produces is
/// labelled 示範 in the UI, and the polish result carries a caveat. The app's
/// standing rule is that a transcript is never invented silently - the demo engine
/// only runs when the user (or the CI screenshot run) asked for it.
enum AurinkDemoMode {
    /// Stored in the app's settings (App Group when available).
    static let defaultsKey = "aurinkDemo"

    /// Also settable per launch as `-aurinkDemo YES`, for screenshots and CI.
    static var isOn: Bool {
        if UserDefaults.standard.bool(forKey: defaultsKey) { return true }
        return AppPaths.defaults.bool(forKey: defaultsKey)
    }

    static func set(_ on: Bool) {
        AppPaths.defaults.set(on, forKey: defaultsKey)
    }

    /// Shown wherever demo output surfaces, so it can never be mistaken for a
    /// real transcription.
    static let marker = "示範"
    static let explanation = "示範模式:內容由假引擎產生,不是真的辨識或推論"
}
