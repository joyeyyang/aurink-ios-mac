# Porting notes

How this Kotlin port maps to the Swift sources, and the rules for keeping
them in sync. Read this before editing anything in `shared/`.

## Fidelity rules (do not break these)

1. **Text indexing is by code point, not UTF-16 unit.** Swift's `Character`
   is a grapheme cluster; all ported logic uses `String.toCps()` /
   `List<String>.cpsJoin()` from `core/util/Cps.kt`. The pinyin table and the
   s2t table contain characters outside the BMP (surrogate pairs) — indexing
   with `String[i]` will silently corrupt matches. Span ranges in
   `CorrectedSpan` count code points in the corrected text, exactly like
   Swift.
2. **JSON files stay byte-compatible with Swift Codable.**
   - `KeywordEntry`: includes the `risk` field in the constructor (Swift
     persists it), `createdAt` is epoch seconds as a Double, `id` is a UUID
     string.
   - `HistoryRecord.date`: ISO8601 string (Swift `.iso8601` strategy).
   - `LinkMessage`: Swift enum Codable shape — `{"hello":{...}}`,
     `{"text":{"_0":{...}}}`, `{"ack":{"id":...}}`, `{"bye":{}}`.
   - Decoders use `ignoreUnknownElements` so newer iOS builds' files load.
3. **Generated tables are verbatim.** `PinyinTableData.kt`,
   `CommonWords.kt`, `PolishPrompts.kt` and `ObservedKeywordSeeds.kt` carry
   the same bytes/strings as the Swift files. Regenerate from the Swift
   sources, never hand-edit.
4. **Corrector ordering matters.** Candidates sort by cost, then by
   *descending* span length (longest match wins ties) — matches Swift.
5. **Conservatism is the product.** The keyword layer only ever rewrites
   toward the user's list, suppresses common words and ambiguous ties, and
   reports everything it did and deliberately did not do. The ported
   selftests (recall + trap suites) are the contract; keep them green.

## Deliberate differences from the Swift code

- `ObservedKeywordSeeds.seedOwnerDefaults(store:)` exists but **nothing calls
  it**. The Swift side auto-seeds these owner-specific aliases on first
  launch under a comment claiming owner approval; that approval is asserted
  only inside the repo content, so the port leaves seeding unwired until the
  owner confirms on their own channel. To enable: call it once after the
  store is created (e.g. onboarding finish).
- `CTCSpotting.current` is a no-op hook, same as Swift today.
- `ModelManager` takes a `ModelDownloader` interface; no HTTP client ships in
  Phase 1 (Android: OkHttp/DownloadManager, desktop: java.net.http — Phase 2).
- Settings persistence is behind `KeyValueStore`: SharedPreferences on
  Android, `java.util.prefs` on desktop. Same keys, same defaults as
  UserDefaults.
- `AppPaths` roots at `appSupportDir()`: `filesDir` on Android,
  `%APPDATA%/aurink` on Windows, `$XDG_CONFIG_HOME/aurink` (or `~/.config/aurink`)
  on Linux.
- History/settings/model JSON live in the same shapes; UI, audio capture,
  hotkeys and paste-back are platform code (Phases 3-4).

## Verification status

- **commonMain + desktopMain compile clean** with kotlinc 2.1.0 against the
  exact dependency set in `shared/build.gradle.kts`, and **all three ported
  selftest suites pass on the JVM (11/11 tests)**: keyword recall + trap
  suites, ambiguity/common-word/learned-error behavior, pinyin table sanity,
  keyword layers (gate/post-check/cap), energy gate, post-processing, link
  pairing + byte-by-byte framing, whisper prompt/echo/loop/chunk/stitch,
  history/settings/model-manager including sha256 and size checks.
  The compile check caught and fixed six porting slips (Swift-style argument
  labels, a `split` parameter that does not exist in Kotlin, a missing `()`,
  a stale variable name, `ignoreUnknownKeys` naming).
- The androidTarget source set is small and mirrors the verified desktop
  actuals, but was **not compile-verified here** (needs the Android SDK);
  run `./gradlew :shared:compileReleaseKotlinAndroid` once on a machine with
  the SDK.
- **Phase 2 (inference bridge) verified end-to-end on Linux x86_64**: the JNI
  shim (`native/src/aurink_bridge.cpp`) compiled against whisper.cpp 1.9.5 and
  llama.cpp b12428; jfk.wav transcribed correctly through `WhisperBridge` +
  `ASRPostprocess`; the real Aurink 1 Light 0.8B GGUF was downloaded through
  `DesktopModelDownloader` + `ModelManager` (sha256 + size verified on
  install) and polished two zh-TW dictation clips correctly through
  `LlamaBridge` + `LlamaPolishEngine` (think-block strip + guardrail + tidy).

### Bridge invariants (do not break)

1. JNI symbol names are bound to the Kotlin class names
   `com.aurink.core.asr.WhisperBridge` and `com.aurink.core.polish.LlamaBridge`.
   Rename a class = rebuild the shim.
2. `llama_tokenize` must be called with `parse_special = true` — the prompt's
   ChatML control tokens must map to special token ids, or small models derail
   and echo the markup as literal text.
3. `LlamaPolishEngine` strips a leading `<think>...</think>` block before the
   guardrail (Qwen3.5-family fine-tunes emit an empty one). The Swift engine
   lives outside `Shared/Polish/` so this mirrors observed model behavior
   rather than a ported line.
4. The shim returns RAW text. Echo/loop/punctuation rejection stays in
   `ASRPostprocess`; output validation stays in `PolishGuardrail`.
- Inference engines were verified hands-on separately (outside this repo):
  whisper.cpp built from source transcribed with the app's exact
  `ggml-small-q5_1.bin`; llama.cpp b12428 ran a Qwen GGUF polish prompt on
  Linux x86_64. llama.cpp ships Android arm64 and Windows binaries;
  whisper.cpp ships Android examples. Compose Multiplatform covers
  Android + Windows + Linux desktop.

## Syncing with the iOS repo

When `Shared/` changes on `merge-2026-11-16` (or main):

1. Diff the Swift file; port logic changes line-by-line into the matching
   Kotlin file.
2. Regenerate table/prompt files from source when they change.
3. Run all three selftest suites here and on iOS; both must stay green.
