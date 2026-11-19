import Foundation

/// Which matching rule produced (or would have produced) a correction.
enum CorrectionRule: String, Codable, Sendable {
    /// Fuzzy pinyin match against the keyword's own spelling.
    case pinyin
    /// Fuzzy pinyin match against one of the keyword's Chinese aliases.
    case alias
    /// Near-exact pinyin match against an ASR error the user corrected before.
    case learned
    /// Letter-level fuzzy match on the English path.
    case english
}

/// A span the corrector rewrote. `range` counts Characters in the CORRECTED
/// text. The polish layer must not touch these ranges; the result screen can
/// render them as reviewable, undoable corrections using `original`.
struct CorrectedSpan: Equatable, Sendable {
    var range: Range<Int>
    var original: String
    var replacement: String
    var keywordID: UUID
    var averageCost: Double
    var rule: CorrectionRule
}

/// Why a plausible correction was NOT applied. Surfaced so the user can see
/// the safety net working (and so a result screen can offer one-tap apply).
enum SuppressionReason: String, Codable, Sendable {
    /// The text in the window is itself a common, valid word. Never overwrite.
    case needsReview
    case commonWord
    /// Two keywords matched the same span with near-equal scores.
    case ambiguous
}

/// A match that cleared the similarity bar but was blocked by a guard.
/// `range` counts Characters in the ORIGINAL text.
struct SuppressedCandidate: Equatable, Sendable {
    var range: Range<Int>
    var original: String
    var suggested: String
    var keywordID: UUID
    var reason: SuppressionReason
    /// Human-readable why (classifier verdict, score, ...). Diagnostics and
    /// the result screen's suggestion list; empty for legacy suppressions.
    var detail: String = ""
}

/// Result of one correction pass: the new text plus everything the corrector
/// did and deliberately did not do.
struct KeywordCorrection: Sendable {
    var original: String
    var corrected: String
    var spans: [CorrectedSpan]
    var suppressed: [SuppressedCandidate]

    var didChange: Bool { original != corrected }
}

/// Engine boundary. The pipeline calls `correct` on the raw ASR text before
/// polish; the returned spans tell the polish layer which character ranges to
/// protect, and the result screen what to show as reviewable edits.
protocol KeywordCorrecting {
    func correct(_ text: String) -> KeywordCorrection
}
