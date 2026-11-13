import Foundation

/// Trailing-silence auto-stop for dictation.
///
/// hushkey removed its silence gate entirely: on a phone, dictation *is*
/// interrupted (a pause to think, a second person talking) and every one of
/// those read as "the user is done". That lesson shapes this monitor's
/// defaults: it arms only after real speech (`minSpeech`), waits out generous
/// pauses (`timeout`), and can be switched off wholesale from settings. The
/// tap-to-talk convenience is worth keeping for the main record screen; the
/// keyboard slice can leave it disabled and keep press-to-start/press-to-stop.
///
/// Pure value type, fed with `MicCapture` level samples (~12/second) on the
/// main actor. All knobs are in `RecorderModel`; slice E can bind them into
/// settings.
struct SilenceMonitor {
    /// Level below which a chunk counts as quiet, in `MicCapture.level` units
    /// (0…1 over -55…0 dBFS). 0.12 is roughly -47 dBFS: above room noise,
    /// below normal speech. NEEDS on-device tuning on the iPhone 15 Pro.
    var threshold: Float = 0.12
    /// Continuous quiet after speech that ends the take.
    var timeout: TimeInterval = 1.5
    /// Speech needed before the gate arms at all, so a hesitant start ("呃…")
    /// does not cut the take before it begins.
    var minSpeech: TimeInterval = 0.4

    private var speechFor: TimeInterval = 0
    private var quietFor: TimeInterval = 0
    private var last: Date?

    mutating func reset() {
        speechFor = 0
        quietFor = 0
        last = nil
    }

    /// Returns true exactly once: when quiet has outlasted `timeout` after at
    /// least `minSpeech` of speech.
    mutating func ingest(level: Float, at now: Date = Date()) -> Bool {
        defer { last = now }
        guard let last else { return false }
        let dt = min(1, now.timeIntervalSince(last))
        if level >= threshold {
            speechFor += dt
            quietFor = 0
        } else {
            quietFor += dt
        }
        return speechFor >= minSpeech && quietFor >= timeout
    }
}
