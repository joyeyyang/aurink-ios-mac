import Foundation

/// Character -> pinyin readings lookup, decoded once from `PinyinTableData`.
///
/// The packed table (mozillazg/pinyin-data, MIT) carries every listed reading
/// of each character, so polyphones (重/行/長/樂) match whichever reading the
/// speaker used. `extraReadings` below adds Taiwan-standard pronunciations
/// the mainland-centric Unihan data is missing (垃圾 = lèsè, 和 = hàn, ...).
/// Additive, never replacing: the more readings we accept, the better recall,
/// and the guards in `KeywordCorrector` carry the precision burden.
enum PinyinTable {

    /// Taiwan / extra readings, char -> [(toneless syllable, tone)].
    /// Curated; extend as real dictation errors show up.
    static let extraReadings: [Character: [(String, Int)]] = [
        "垃": [("le", 4)], "圾": [("se", 4)],           // 垃圾 lèsè
        "和": [("han", 4)],                              // 和你 hàn
        "法": [("fa", 4)],                               // 法國 fàguó
        "蝸": [("gua", 1)],                              // 蝸牛 guāniú
        "液": [("yi", 4)],                               // 液體 yìtǐ
        "夕": [("xi", 4)],                               // 夕陽 xìyáng
        "期": [("qi", 2)],                               // 期限 qíxiàn
        "危": [("wei", 2)],                              // 危險 wéixiǎn
        "微": [("wei", 2)],                              // 微笑 wéixiào
        "凸": [("tu", 2)],                               // 凸出 túchū
        "說": [("shui", 4)],                             // 遊說 yóushuì
        "角": [("jiao", 3), ("jue", 2)],                 // 角度 / 角色
        "腳": [("jue", 2)],                              // 腳色
        "給": [("gei", 3), ("ji", 3)],                   // 給你 / 給予
        "色": [("shai", 3)],                             // 色子 shǎizi
        "著": [("zhe", 5), ("zhao", 2)],                 // 看著 / 著火
        "得": [("de", 5), ("dei", 3)],                   // 跑得快 / 得虧
        "沒": [("mo", 2)],                               // 沉沒
        "俱": [("ju", 1)],                               // 俱全 jùquán (TW)
        "癌": [("yan", 2)],                              // 癌症 yánzhèng (TW)
    ]

    private struct Table {
        var syllables: [String] = []
        var packed: [UInt32: [UInt16]] = [:]   // codepoint -> [(syllableIndex << 3) | tone]
        var syllableCache: [PinyinSyllable] = []
    }

    private static let table: Table = {
        var t = Table()
        guard let data = Data(base64Encoded: PinyinTableData.pinyinBlob) else { return t }
        let bytes = [UInt8](data) // byte-wise reads: no alignment requirements
        var pos = 0
        func u8() -> UInt8 { defer { pos += 1 }; return bytes[pos] }
        func u16() -> UInt16 {
            defer { pos += 2 }
            return UInt16(bytes[pos]) | UInt16(bytes[pos + 1]) << 8
        }
        func u32() -> UInt32 {
            defer { pos += 4 }
            return UInt32(bytes[pos]) | UInt32(bytes[pos + 1]) << 8
                | UInt32(bytes[pos + 2]) << 16 | UInt32(bytes[pos + 3]) << 24
        }

        let ns = Int(u16())
        t.syllables.reserveCapacity(ns)
        for _ in 0..<ns {
            let ln = Int(u8())
            t.syllables.append(String(decoding: bytes[pos..<(pos + ln)], as: UTF8.self))
            pos += ln
        }
        t.syllableCache = t.syllables.map { Pinyin.make($0, tone: 5) } // tone patched per reading below
        let ne = Int(u32())
        t.packed.reserveCapacity(ne)
        var prev: UInt32 = 0
        for _ in 0..<ne {
            var delta: UInt32 = 0
            var shift = 0
            while true {
                let b = u8()
                delta |= UInt32(b & 0x7F) << shift
                shift += 7
                if b & 0x80 == 0 { break }
            }
            let cp = prev + delta
            prev = cp
            let count = Int(u8())
            var rs: [UInt16] = []
            rs.reserveCapacity(count)
            for _ in 0..<count { rs.append(u16()) }
            t.packed[cp] = rs
        }
        return t
    }()

    /// All known readings of a character (packed table + curated extras).
    /// Unknown characters (rare, emoji, Latin) return an empty list.
    static func readings(of ch: Character) -> [PinyinSyllable] {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return [] }
        var result: [PinyinSyllable] = []
        if let packed = table.packed[scalar.value] {
            for p in packed {
                let idx = Int(p >> 3)
                let tone = Int(p & 7)
                guard idx < table.syllables.count else { continue }
                var s = table.syllableCache[idx]
                s = PinyinSyllable(raw: s.raw, initial: s.initial, final: s.final, tone: tone)
                result.append(s)
            }
        }
        if let extra = extraReadings[ch] {
            for (raw, tone) in extra {
                let s = Pinyin.make(raw, tone: tone)
                if !result.contains(s) { result.append(s) }
            }
        }
        return result
    }

    /// True when the character has at least one known Mandarin reading.
    static func hasReading(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        return table.packed[scalar.value] != nil || extraReadings[ch] != nil
    }
}
