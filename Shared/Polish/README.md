# Shared/Polish - slice B: polish / LLM pipeline glue

Everything between ASR text and the result screen. Pure Swift + SwiftUI, no
packages, so all three targets (iOS app, keyboard extension, Mac app) compile it
today. No model weights here and none downloaded by this code.

## Files

| File | What |
| --- | --- |
| `PolishEngine.swift` | `PolishEngine` protocol, `PolishRequest`/`PolishResult`, tones, modes, errors, output tidy + guardrail (ported from hushkey `llm.rs` / `guardrail.rs`). |
| `PolishCommand.swift` | Spoken translation commands: 「翻成英文」「用日文寫」"translate to English" → `.translate(lang)`, phrase stripped. Bare 「翻譯」 defaults to English (hushkey's default). |
| `PolishPrompts.swift` | Prompts + worked pairs ported verbatim from hushkey `llm.rs` (3 tones × zh/en, translate to en/zh; JA prompt is new, no pairs yet). |
| `FallbackPolishEngine.swift` | Rule polish that works with no model: clear fillers, stuttered repeats, punctuation. Conservative - ambiguous words stay. Never fakes translation (throws; the pipeline shows raw text + note). |
| `LlamaPolishEngine.swift` | The GGUF path. `LlamaBridge` protocol is the single plug point; `PolishModelLocator` finds the active `.gguf` (App Group `group.com.example.aurink`, defaults key `aurink.polish.modelFile`). |
| `PolishPipeline.swift` | `@Observable PolishModel`: phase state, command parsing, engine pick, translation cache, `PolishRecord` emission for history. |

## Wiring (one line each)

- Shell (slice E): own one `PolishModel` next to `RecorderModel`; when recording
  stops with transcript `t` and length `d`: `Task { await polishModel.polish(raw: t, audioDuration: d) }`,
  and present `ResultScreen(model: polishModel, onAction: ...)`.
- History (slice E): set `polishModel.onRecord = { store.append($0) }`.
- Settings (slice E): tone picker → `polishModel.setTone(...)`; model manager
  writes the chosen GGUF filename to defaults key `aurink.polish.modelFile`.
- llama.cpp (later, the user's model): `PolishModel(bridge: YourBridge())`.
  Until then `LlamaPolishEngine.isAvailable` is false and rules polish runs —
  the result screen says 規則潤飾, not a fake model tag.

## Boundaries respected

RecorderModel is slice A's; this folder never touches it. Paste/copy actions are
forwarded to the shell unchanged (`onAction` indices 0/1/2 = 貼上/複製/重錄).
