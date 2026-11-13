import Foundation

/// One Mandarin syllable reading: initial + final + tone.
///
/// `raw` is the toneless normalized form ("zhi", "lve" for lüè, tone marks
/// stripped). `tone` is 1-4, or 5 for neutral. Tones are compared separately
/// from the syllable body so a tone slip costs little while a different
/// syllable costs a lot.
struct PinyinSyllable: Hashable, Sendable {
    let raw: String
    let initial: String
    let final: String
    let tone: Int
}

enum Pinyin {

    /// All initials, longest first where prefix-ambiguous (zh before z).
    private static let initials = [
        "zh", "ch", "sh",
        "b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h",
        "j", "q", "x", "r", "z", "c", "s", "y", "w",
    ]

    /// Split a toneless syllable into initial + final.
    /// - iu / ui / un are normalized to iou / uei / uen so the same final
    ///   compares equal however it is written.
    /// - The apical vowel in zhi/chi/shi/ri/zi/ci/si is marked "i!" so it
    ///   never compares equal to the regular "i" of bi/pi/mi etc.
    static func split(_ raw: String) -> (initial: String, final: String) {
        var initial = ""
        for cand in initials where raw.hasPrefix(cand) {
            initial = cand
            break
        }
        var final = String(raw.dropFirst(initial.count))
        switch final {
        case "iu": final = "iou"
        case "ui": final = "uei"
        case "un": final = "uen"
        default: break
        }
        if final == "i", ["z", "c", "s", "zh", "ch", "sh", "r"].contains(initial) {
            final = "i!"
        }
        return (initial, final)
    }

    static func make(_ raw: String, tone: Int) -> PinyinSyllable {
        let (i, f) = split(raw)
        return PinyinSyllable(raw: raw, initial: i, final: f, tone: tone)
    }

    // MARK: - Taiwan-accent merge groups

    /// Experimental initial-confusion groups (including owner-observed w/h) (z~zh, c~ch, s~sh, n~l).
    static let mergeInitialGroups: [[String]] = [["z", "zh"], ["c", "ch"], ["s", "sh"], ["n", "l"], ["w", "h"]]
    /// Finals a Taiwan Mandarin speaker often merges (in~ing, en~eng, an~ang).
    static let mergeFinalGroups: [[String]] = [["in", "ing"], ["en", "eng"], ["an", "ang"]]

    private static func inSameGroup(_ groups: [[String]], _ a: String, _ b: String) -> Bool {
        groups.contains { $0.contains(a) && $0.contains(b) }
    }

    // MARK: - Cost table

    /// Weighted distance between two readings of one character.
    ///
    ///   identical syllable and tone        0.0
    ///   identical syllable, different tone 0.1   (ASR tone slips are common)
    ///   one side equal, other side merged  0.45  (台灣口音合流對, plus tone slip)
    ///   both sides merged                  0.55
    ///   same initial XOR same final        0.7
    ///   completely different               1.0
    static func cost(_ a: PinyinSyllable, _ b: PinyinSyllable) -> Double {
        if a.raw == b.raw {
            return a.tone == b.tone ? 0.0 : 0.1
        }
        let initEq = a.initial == b.initial
        let finEq = a.final == b.final
        let initMerge = initEq || inSameGroup(mergeInitialGroups, a.initial, b.initial)
        let finMerge = finEq || inSameGroup(mergeFinalGroups, a.final, b.final)
        if initMerge && finMerge {
            let toneSlip = a.tone == b.tone ? 0.0 : 0.1
            return (initEq || finEq ? 0.45 : 0.55) + toneSlip
        }
        if initEq || finEq { return 0.7 }
        return 1.0
    }
}
