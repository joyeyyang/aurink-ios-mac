import Foundation
import Observation

/// User settings, persisted in UserDefaults (App Group suite when available).
/// Option indexes match the segmented controls in SettingsScreen.
@MainActor @Observable
final class SettingsStore {
    static let shared = SettingsStore()

    @ObservationIgnored private let defaults: UserDefaults

    /// 0 自動, 1 繁中, 2 EN
    var language: Int { didSet { defaults.set(language, forKey: "language") } }
    /// 0 輕, 1 中, 2 重
    var strength: Int { didSet { defaults.set(strength, forKey: "strength") } }
    var offlineOnly: Bool { didSet { defaults.set(offlineOnly, forKey: "offlineOnly") } }
    /// 0 = 7 days, 1 = 30 days, 2 = forever
    var keepIndex: Int { didSet { defaults.set(keepIndex, forKey: "keepIndex") } }
    var autoPaste: Bool { didSet { defaults.set(autoPaste, forKey: "autoPaste") } }
    /// Chosen polish model (ModelSpec.id). Slice B reads this.
    var llmModelID: String { didSet { defaults.set(llmModelID, forKey: "llmModelID") } }
    /// Layer 1: pinyin post-correction of the ASR text with the keyword list.
    var keywordCorrection: Bool { didSet { defaults.set(keywordCorrection, forKey: "keywordCorrection") } }
    /// Layer 2: matching keywords are given to the polish model as hints, then checked.
    /// Kept for migration only - keywords are no longer injected into the prompt.
    var keywordInjection: Bool { didSet { defaults.set(keywordInjection, forKey: "keywordInjection") } }
    /// Near-hit phonetic candidates reach the usage classifier. The classifier
    /// (syntax + POS table + MOE headwords), not the raw score, authorises a
    /// rewrite, so this can safely default to on.
    var keywordAutoPhonetic: Bool { didSet { defaults.set(keywordAutoPhonetic, forKey: "keywordAutoPhonetic") } }
    /// Trailing-silence auto-stop. DEFAULT OFF: a take ends only when the user
    /// presses stop; a pause to think must never cut it.
    var silenceAutoStop: Bool { didSet { defaults.set(silenceAutoStop, forKey: "silenceAutoStop") } }
    /// Seconds of trailing quiet that end a take when `silenceAutoStop` is on.
    var silenceStopSeconds: Int { didSet { defaults.set(silenceStopSeconds, forKey: "silenceStopSeconds") } }
    /// Layer 3: the on-device polish model itself (off = rules only).
    var polishWithModel: Bool { didSet { defaults.set(polishWithModel, forKey: "polishWithModel") } }
    /// Mac only: meetings also capture the system audio (the other side of a call).
    var meetingSystemAudio: Bool { didSet { defaults.set(meetingSystemAudio, forKey: "meetingSystemAudio") } }
    /// In-person meetings: split different speakers apart when the meeting ends.
    var meetingDiarization: Bool { didSet { defaults.set(meetingDiarization, forKey: "meetingDiarization") } }
    /// One keyword per line (or comma separated).
    var keywords: String { didSet { defaults.set(keywords, forKey: "keywords") } }
    var onboardingDone: Bool { didSet { defaults.set(onboardingDone, forKey: "onboardingDone") } }

    /// Keep the app running (silently) after it is backgrounded so the keyboard
    /// can dictate without switching apps. iOS only allows that while the
    /// process is producing audio; a custom keyboard cannot use the microphone
    /// itself, so this is the only way to get a Typeless-style in-keyboard flow.
    var standby: Bool {
        didSet {
            defaults.set(standby, forKey: "standby")
            // The microphone is what keeps the app alive now; RootView reacts to
            // this change and opens/closes the warm input.
            #if os(iOS) && !AURINK_KEYBOARD
            if !standby { StandbyAudio.shared.stop() }
            #endif
        }
    }

    init(defaults: UserDefaults = AppPaths.defaults) {
        self.defaults = defaults
        language = defaults.object(forKey: "language") == nil ? 0 : defaults.integer(forKey: "language")
        strength = defaults.object(forKey: "strength") == nil ? 1 : defaults.integer(forKey: "strength")
        offlineOnly = defaults.object(forKey: "offlineOnly") == nil ? true : defaults.bool(forKey: "offlineOnly")
        keepIndex = defaults.object(forKey: "keepIndex") == nil ? 1 : defaults.integer(forKey: "keepIndex")
        autoPaste = defaults.object(forKey: "autoPaste") == nil ? true : defaults.bool(forKey: "autoPaste")
        llmModelID = defaults.string(forKey: "llmModelID") ?? ModelCatalog.defaultLLMID
        onboardingDone = defaults.bool(forKey: "onboardingDone")
        keywordCorrection = defaults.object(forKey: "keywordCorrection") == nil ? true : defaults.bool(forKey: "keywordCorrection")
        keywordInjection = defaults.object(forKey: "keywordInjection") == nil ? true : defaults.bool(forKey: "keywordInjection")
        keywordAutoPhonetic = defaults.object(forKey: "keywordAutoPhonetic") == nil ? true : defaults.bool(forKey: "keywordAutoPhonetic")
        silenceAutoStop = defaults.bool(forKey: "silenceAutoStop")
        silenceStopSeconds = defaults.object(forKey: "silenceStopSeconds") == nil ? 6 : max(3, min(15, defaults.integer(forKey: "silenceStopSeconds")))
        meetingSystemAudio = defaults.bool(forKey: "meetingSystemAudio")
        meetingDiarization = defaults.object(forKey: "meetingDiarization") as? Bool ?? true
        polishWithModel = defaults.object(forKey: "polishWithModel") == nil ? true : defaults.bool(forKey: "polishWithModel")
        keywords = defaults.string(forKey: "keywords") ?? ""
        standby = defaults.object(forKey: "standby") == nil ? true : defaults.bool(forKey: "standby")
    }

    /// 0 means keep forever.
    var keepDays: Int {
        switch keepIndex { case 0: return 7; case 1: return 30; default: return 0 }
    }

    /// Language hint for recognition: nil = auto-detect.
    var languageCode: String? {
        switch language { case 1: return "zh"; case 2: return "en"; default: return nil }
    }

    var strengthName: String { ["light", "medium", "strong"][max(0, min(2, strength))] }
}
