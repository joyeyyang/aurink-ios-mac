# Keywords (slice-f): pinyin/phonetic keyword post-correction

Dolphin (base int8, CTC, sherpa-onnx) has no hotword support - sherpa-onnx
hotwords are transducer-only (k2-fsa/sherpa-onnx#3373). This package is the
text-side safety net: after Dolphin emits its string and before the LLM polish
pass, fuzzy-match the text against the user's keyword list in pinyin space and
return reviewable suggestions by default. Exact user-approved aliases and learned errors may replace text, unless blocked as common words.

## Pipeline position

```
Dolphin text ──> KeywordCorrector.correct() ──> KeywordCorrection
                                                    ├─ corrected text
                                                    ├─ spans (protect these in polish; show + undo in ResultScreen)
                                                    └─ suppressed near-misses (show as suggestions)
                                                         │
LLM polish: keywords are hints only; prompt must say they never override what
was said; after polish, verify each protected span still reads as its
replacement - revert the polish edit if not.
```

## Pieces

- `PinyinTableData.swift` - generated. Packed char→readings table
  (mozillazg/pinyin-data, MIT: U+3007 + U+4E00–U+9FFF, all polyphone readings)
  plus OpenCC STCharacters (Apache-2.0) simplified→traditional pairs.
- `PinyinTable.swift` - decoder + lookup + curated Taiwan readings
  (垃圾 lèsè, 和 hàn, 法 fà, 蝸 guā, 癌 yán, ...). Additive.
- `Pinyin.swift` - syllable model + weighted cost: identical 0 / tone slip 0.1
  / one Taiwan merge pair (z~zh, c~ch, s~sh, n~l, in~ing, en~eng, an~ang) 0.45
  / both merged 0.55 / same initial or final 0.7 / different 1.0.
- `ChineseNormalize.swift` - s2t + character classes. Matching is done in
  pinyin space; untouched text is returned exactly as the ASR wrote it, so a
  wrong-variant s2t conversion can never leak into the user's text.
- `KeywordEntry.swift` - keyword model: canonical spelling, aliases,
  learnedErrors, risk class (`normal` / `highRisk` = sounds exactly like a
  common word / `singleCharacter`).
- `KeywordStore.swift` - JSON persistence + `learnFromEdit` (Typeless-style:
  when the user fixes the output, the mishearing becomes a learned error).
- `CommonWords.swift` - guard lexicon (common zh words + common English words).
- `KeywordCorrection.swift` - `KeywordCorrecting` protocol + result types.
- `KeywordCorrector.swift` - the engine.
- `KeywordUsageClassifier.swift` - decides whether a candidate is a name or an
  ordinary word in this sentence (`properName` / `commonWord` / `abstain`) from
  syntax plus the dictionary headword whitelist, and turns that into
  `replace` / `keep` / `suggest`. See below.

## Usage classifier (the only thing allowed to authorise a rewrite)

Pinyin score cannot decide on its own: 質疑/知頤, 中山/鐘山, 小蜜/小米 and
里奧/李奧 all score ~1.00 in `PinyinTable` (知 carries a spurious zhi4 reading).
The corrector's cost thresholds are only a filter; `KeywordUsageClassifier`
makes the decision. Order, first match wins:

1. Predicate context (很/有點/受到[很多]/提出[一些]/建立/已經/不要[再]…) → `commonWord`.
   Triggers may be followed by up to three filler characters (很多/一些/了/過/要/再).
2. 3+ characters starting with a common surname → `abstain` (陳志遠 vs 陳致遠).
3. Strong noun suffix (窗口/那邊/團隊/合約/群組/手機/站/路/區…) → `properName`.
   Strong enough to beat the dictionary: 「質疑窗口」 is person+窗口 even though
   質疑 is VERB in the POS table.
4. Strong verb/preposition (寄給/交給/問/找/通知/叫/讓/請) → `properName`.
5. POS `PROPN` ≥ 50% (中山 PROPN:100) → `abstain`: both readings are names.
6. POS knows it as an ordinary word (質疑 VERB:55,NOUN:45) → `commonWord`.
7. Weak markers (給/跟/和/與/對/向/用 before; 說, 的 after) → `properName`, but only
   when POS did not know the token (「對質疑的看法」 must not rewrite).
8. MOE headword with no POS entry → `abstain`.
9. Unknown with no syntax → `abstain`.

`decide()` adds the 0.85 score gate and idempotency (already the canonical
spelling → keep). `abstain` maps to `suggest` (one-tap apply + `learnFromEdit`).

## Data (app targets only, never the keyboard extension)

| File | Where | Role |
|---|---|---|
| `aurink_pos_zh.sqlite` | `iOS/Resources/`, `macOS/Resources/` (identical) | POS probabilities, 60k words, read-only sqlite (`KeywordPOS`) |
| `moe_headwords.txt` | same | 教育部《國語辭典簡編本》 headwords only, 44,446 lines (`KeywordLexicon`) |

Both land in the app bundle automatically via the file-system-synchronized
root groups; `Shared/` would also compile into `AurinkKeyboard.appex`, so the
data deliberately lives under `iOS/` and `macOS/` (appex stays ~944 KB).
Licenses: `Vendor/aurink-pos/` (CC BY-SA 4.0) and `Vendor/moe-concised/`
(CC BY-ND 3.0 TW); both notices are bundled in `THIRD_PARTY_LICENSES.txt`.

## Pipeline wiring

- `KeywordLayer.correct` runs the corrector with `usageGate` = the bundled data
  and `automaticPhonetic` = the (now default-on) 音近自動替換 switch. Pinyin
  candidates are decided by the classifier; learned errors and explicit aliases
  still bypass it (user-curated).
- Keywords are **no longer injected into the polish prompt** (`PolishPrompts`
  ignores `keywordsHint`): the 2B model only copied worked pairs, it never
  judged meaning. `KeywordPostCheck.verify` still runs after the model and
  reverts any keyword the model invented.
- `-aurinkPolishProbe` prints `keywords=`, `kwchanges=` and `kwexplain=`
  (heard → keyword | cost | verdict | action) for every candidate.

Known limits (measured on the 52-case corpus in `Tests/KeywordSelfTest`):

- 嘉宏跟家宏都要來: two legitimate names coordinated by 跟 still rewrites. The
  weak-prefix rule cannot tell them apart; the suggestion/undo path is the mitigation.
- 威信那個群組, 平果電腦, 南港展覽館: no strong evidence → suggestion only, no rewrite.
- 完成說明天要交 (ASR for 萬成說): POS knows 完成 as VERB, so it is a miss, not a rewrite.

## Guards (precision first - a false rewrite is worse than a miss)

1. Only rewrite TOWARD the keyword list; general homophone fixes never happen
   (的/得/地, 在/再 are left as spoken).
2. Equal-length pinyin windows only. Literal aliases/learned errors may differ in length and script, and must match the exact observed text.
   Replacements return final Character offsets, including after multiple length changes.
3. Thresholds tighten with risk: 3+ syllables 0.26, 2 syllables 0.12,
   high-risk keywords 0.11, single-char keywords off by default and tone-exact
   even when on.
4. A window that is itself a common valid word is never overwritten - it is
   reported as a suppressed candidate instead (之一 stays 之一 even though it
   sounds exactly like 知頤).
5. Ambiguous matches (two keywords near-tied, margin 0.10) are suppressed.
6. Replacements never overlap; applied best-first, back to front.
7. Review-only phonetic default: `Options.automaticPhonetic = false`.
8. Master toggle: `KeywordCorrector.Options.isEnabled`.

## Honest limits

- The earlier Python prototype scored 15/15 recall and 0/18 trap violations on a hand-built development corpus. That is not a real-world precision estimate, and is not a claim about the Swift CI run.
- Default phonetic mode is review-only. The self-test also exercises an explicitly experimental automaticPhonetic option, which must not be enabled silently.
- A fixed common-word guard lexicon is not a contextual semantic classifier. Unlisted valid words and alternate names can still collide. No guarantee of meaning preservation is possible from pinyin alone.
- 2-char keywords with a Taiwan merge-pair error (金→靜) are rejected by the
  strict 2-syllable threshold. Deliberate: short-keyword false positives are
  the most embarrassing kind.
- Mixed Chinese+ASCII keywords ("V8引擎") do not match either path yet.
- ASR syllable insert/delete (音節併拆) is not rescued: windows are
  equal-length. Watch real errors before adding ins/del tolerance.

## Self-test

`Tests/KeywordsSelfTest/main.swift`, run by the `keywords-selftest` job in
`.github/workflows/build.yml`:

```
swiftc -swift-version 5 -o keywordstest Shared/Keywords/*.swift Tests/KeywordsSelfTest/main.swift
./keywordstest
```

Usage-classifier corpus (52 cases) lives in `Tests/KeywordSelfTest/main.swift` and
runs against a small hand-written whitelist so CI needs no data file. To run the
same corpus against the generated dictionary:

```
swiftc -swift-version 5 -O -o kwtest Shared/Keywords/*.swift \
  Shared/Pipeline/KeywordLayers.swift Shared/Pipeline/CTCKeywordSpotting.swift \
  Shared/Audio/ASRCore.swift Shared/Link/LinkProtocol.swift \
  Shared/Store/ModelManager.swift Shared/Store/AppPaths.swift \
  Tests/KeywordSelfTest/main.swift
AURINK_MOE_TSV=build/moe/moe_concised.tsv ./kwtest
```

Trap sentences (homophone false-positive checks) and a keyword recall set;
exits non-zero on any failure and prints recall/trap tallies.

## Integration contract and scope

This branch adds engine/data/test code, not the settings/result UI or polish wiring.
The integrator must use `KeywordCorrection.suppressed` for review, show applied
spans with undo, persist the master switch, and protect spans across polish.
`ObservedKeywordSeeds.seedOwnerDefaults(into:)` is only for this owner's profile;
it must never seed unrelated users. Common/uncertain sources stay inactive.

The two stages are Han/ASCII boundary and length screening followed by weighted
aligned-syllable substitution cost (or Latin Levenshtein). No insertion/deletion
DP is used for Chinese, no inverted keyword index is built yet, and phone-scale
latency has not been measured. Performance claims await real device testing.
