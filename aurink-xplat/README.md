# Aurink — Android / Windows / Linux port

Offline voice input (語音輸入) for Android, Windows and Linux, ported from the
iPhone/Mac app in `aurink-ios-mac` (branch `merge-2026-11-16`, head 12be0fd).

Same design, same privacy promise: everything runs on-device. Speech
recognition by whisper.cpp (`ggml-small-q5_1`), text polish by llama.cpp
(Qwen GGUF), keyword correction by the app's own pinyin layer. No account, no
network calls except downloading models from HuggingFace.

## What this repo is

A Kotlin Multiplatform project. `shared/` holds every piece of app logic that
does not depend on Apple frameworks, ported line-by-line from `Shared/` in the
iOS repo:

| Package | Ported from | Contents |
| --- | --- | --- |
| `core/keywords` | `Shared/Keywords` | Pinyin table + Taiwan readings, simplified→traditional, keyword store (JSON), phonetic corrector, common-word guard, observed-seeds data |
| `core/pipeline` | `Shared/Pipeline/KeywordLayers.swift` | Keyword gate, prompt hints, post-check |
| `core/polish` | `Shared/Polish` | Prompts, polish command parsing, rules-only fallback engine |
| `core/store` | `Shared/Store` | History, settings, model catalog, model download/verify bookkeeping |
| `core/link` | `Shared/Link/LinkProtocol.swift` | Phone↔computer pairing + framing (same wire format, so an iPhone pairs with a Windows/Linux box) |
| `core/asr` | `Shared/Audio/ASRCore.swift` | Energy gate, post-processing, Whisper prompt, chunk planner, text stitcher |

File formats are byte-compatible with the iOS app: `keywords.json`,
`history.json`, the settings keys, and the link wire format all match Swift's
Codable output, so files move between an iPhone and this port.

Targets: `androidTarget` (minSdk 26) and `jvm("desktop")` (Windows + Linux).

## Status

**Phase 1 (this branch): shared logic + selftests.** Not yet here:

- Phase 2 — inference bridge: whisper.cpp / llama.cpp bindings per platform
  (JNI on Android, JNI/JNA on desktop; both engines already verified working
  on Linux x86_64 with the app's exact GGUF files, and both ship
  Android/Windows builds).
- Phase 3 — Android app: input method (IME), recording, model downloads UI.
- Phase 4 — Compose Multiplatform desktop app: hotkey (Windows OK; Wayland
  needs the compositor portal, X11 fine), mic capture, paste-back.
- Phase 5 — CI on the mirror repo (`joey-yang429/aurink-ios-mac`; the main
  repo's Actions is billing-blocked).

The selftests are the iOS repo's three test suites, ported as `kotlin.test`
in `shared/src/commonTest`. **All 11 tests pass on the JVM** (verified with a
standalone kotlinc 2.1.0 run during the port). They run via
`./gradlew :shared:desktopTest` and as Android host-side unit tests
(`./gradlew :shared:testDebugUnitTest`).

## Build

Needs JDK 17+ and, for the Android target, the Android SDK (cmdline-tools +
platform 34 are enough; no emulator needed for the library and unit tests).

```sh
./gradlew :shared:desktopTest          # run the ported selftests on the JVM
./gradlew :shared:compileReleaseKotlinAndroid  # compile the Android library
```

See `PORTING.md` for what changed in the port and what to watch when syncing
with the iOS repo.
