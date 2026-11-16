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

**Phase 1: shared logic + selftests — done, 11/11 JVM tests pass.**

**Phase 2: inference bridge — done and verified on Linux.**
`native/src/aurink_bridge.cpp` is ONE JNI shim over whisper.cpp + llama.cpp
that serves both the Android NDK build and the desktop JVM (same JNI class
names). Kotlin side: `WhisperBridge` / `LlamaBridge` (asr + polish),
`LlamaPolishEngine` (prompt building, think-block strip, guardrail) in
commonMain, and platform `ModelDownloader`s (java.net.http on desktop,
HttpURLConnection on Android). Verified hands-on with the app's exact models:
jfk.wav transcribed correctly through whisper.cpp `ggml-small-q5_1`, and
Aurink 1 Light 0.8B downloaded via ModelManager (sha256 verified, installed)
then polished real zh-TW dictation correctly (~3 s/clip on CPU).

**Phase 3: Android app — source complete, not yet compile-verified.**
`androidApp/`: the IME (`AurinkIme`: mic button → AudioRecord 16 kHz →
`DictationPipeline` → commit at cursor), the setup screen (model downloads
with progress, master switches, keyword editor, history), and the NDK CMake
that builds the shim + whisper.cpp + llama.cpp per ABI. `DictationPipeline`
itself is verified on the JVM with the real models. The module needs the
Android SDK + NDK to build (`./gradlew :androidApp:assembleDebug`); clone
whisper.cpp and llama.cpp next to this repo or set `aurink.whisperRoot` /
`aurink.llamaRoot`.

**Phase 4: Windows + Linux desktop app — source complete, not yet
compile-verified.** `desktopApp/`: Compose Desktop window (model downloads,
settings, keyword editor, history), 16 kHz mic capture via javax.sound,
global hotkey (Alt+Shift+Space; Windows via RegisterHotKey, X11 via XGrabKey,
both through JNA), and paste-back at the cursor via clipboard + Ctrl+V.
Also the phone-link server: an iPhone running the Swift app pairs over Wi-Fi
and pushes takes (`LinkServer`, same wire format as `LinkProtocol`).
Hotkey caveat: on a native Wayland session there is no X display to grab —
the hotkey is disabled there until the compositor portal is wired; X11 and
XWayland sessions are fine. Pairing-token verification on the link server is
not ported yet (see the TODO in LinkServer.kt).

**Phase 5: CI** — `.github/workflows/jvm-tests.yml` runs the shared JVM tests
on the mirror repo (`joey-yang429/aurink-ios-mac`; the main repo's Actions is
billing-blocked).

Not yet here: the desktop Compose module still needs its first
`./gradlew :desktopApp:run` on a machine with a display to shake out
imports/DSL (everything below it in `shared` is test-verified).

### Building the native shim (desktop)

```sh
cmake -B native/build -S native \
  -DWHISPER_ROOT=/path/to/whisper.cpp \
  -DLLAMA_ROOT=/path/to/llama-b12428 \
  -DLLAMA_INCLUDE_DIR=/path/to/llama.h-dir \
  -DWHISPER_LIB_DIR=/path/to/whisper.cpp/build/bin
cmake --build native/build
# run with: -Daurink.bridge=$PWD/native/build/libaurink_bridge.so
# (the ggml/whisper/llama shared libraries must be next to it or on the loader path)
```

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
