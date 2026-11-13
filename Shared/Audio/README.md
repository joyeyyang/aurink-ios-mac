# Shared/Audio — slice A: capture + ASR

Real audio for Aurink. `RecorderModel` (in `Shared/`) is the single entry
point; everything else in this folder is machinery behind it.

| File | What it is |
| --- | --- |
| `RecordingProtocol.swift` | The contract slices B, C, D code against (`RecordingControlling`, `RecorderPhase`, `RecordingResult`). Owned by slice A — ask before changing. |
| `MicCapture.swift` | AVAudioEngine → 16 kHz mono float32 + 0…1 level per chunk. Ported from hushkey's iOS `MicCapture` and macOS `MicrophoneCapture`. |
| `AudioSpool.swift` | Every take written through to a 16 kHz mono PCM16 WAV (crash safety + the artifact history/meeting keep). Prunes to the newest 20. |
| `SilenceMonitor.swift` | Trailing-silence auto-stop. Generous defaults on purpose — hushkey removed its gate because phone dictation is full of real pauses. |
| `ASREngine.swift` | Engine protocol + `StubASREngine` (honest empty transcripts) + `SherpaASREngine` skeleton with the exact hushkey C-ABI call sequence. |

## Status

- **Compiled**: this folder builds as part of all three targets (no project
  file changes needed; the Xcode groups are file-system synchronised).
- **Works in the simulator**: recording runs (the simulator has a virtual
  mic), the clock ticks, levels move, the WAV spool lands, auto-stop fires.
  Transcripts are empty — that is the stub being honest, not a bug.
- **Needs an iPhone 15 Pro (real device)**:
  - the microphone permission prompt (needs the plist keys below first!);
  - real-mic capture and the silence threshold (`SilenceMonitor.threshold`,
    0.12 ≈ -47 dBFS — tune with the room he actually dictates in);
  - engine swap once models are downloaded.
- **Not here yet**: the sherpa-onnx bridge (`SherpaASREngine` throws
  `notInstalled`). The hushkey Rust core is a separate port.

## Cross-slice needs (do not edit other slices' files)

**Info.plist / signing (slice E)** — recording crashes without these:
- iOS app target: `INFOPLIST_KEY_NSMicrophoneUsageDescription` (both Debug
  and Release configs in `project.pbxproj`).
- macOS app target: same key, plus the sandbox entitlement
  `com.apple.security.device.microphone = YES` (mac target has
  `ENABLE_APP_SANDBOX = YES`; without the entitlement the mic is dead).
  Put the entitlements file OUTSIDE the synchronised `macOS/` group
  (e.g. a new top-level `Config/`) so it is not picked up as a resource.

**Keyboard (slice C)**:
- `iOSKeyboardSupport/Info.plist` needs `NSMicrophoneUsageDescription`, and
  `RequestsOpenAccess` must be `true` for the extension to record.
- `AudioSpool.directoryOverride` is the seam for the App Group container:
  set it once at app/keyboard start and both processes spool side by side.

**Settings (slice E)**: bind `RecorderModel.silenceStopEnabled`,
`silenceTimeout`, `minSpeech`, `maxDuration`, `spoolToDisk`.

**Polish (slice B)**: consume `RecordingResult.rawText` via
`RecorderModel.onResult`; empty means "no engine installed", never show it as
a transcript.

**Meeting (slice D)**: `RecordingResult.wavURL` is the per-take audio;
`RecordingResult.id/startedAt/duration` chain segments. For long takes raise
`maxDuration` and consider `silenceStopEnabled = false`.
