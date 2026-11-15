# Review screenshots — 2026-11-15, `integration`

Captured from a Debug build of both schemes on this machine
(Xcode 26.5, iOS 26.5 simulator, macOS 26). Every iOS shot is a real
`simctl io screenshot` of the running app; every macOS shot is a real
`screencapture -l <window id>` of the app's own window, so nothing else on
the desktop leaks into them.

## iOS — iPhone 17 Pro Max (440 × 956 pt)

| File | What it shows |
| --- | --- |
| `ios-record.png` | 錄音 idle. Nothing clipped; the ink band bleeds to the tab bar as designed. |
| `ios-history.png` | 歷史 with the seeded records, grouped 今天 / 昨天. |
| `ios-meeting.png` | 會議 before a session. |
| `ios-meeting-summary.png` | Meeting summary. **The bottom bar fix**: `說話者 3 位 · 5 段 / 匯出 / 新會議` now has room and is no longer clipped against the tab bar. |
| `ios-settings.png` | 設定 with the new 模型版本 row (Aurink 1 Light / Pro). |
| `ios-models.png` | 模型管理 with the Aurink 1 模型 section, then 其他 GGUF, then 說話人分離. |
| `ios-onboarding.png` | First-run permission screen. |
| `ios-keyboard-preview.png` | The keyboard extension preview. |
| `ios-keyword-editor.png` | **The keyword editor fix**: now the app's own ink-on-paper sheet, not a stock grey `List` with green system toggles. |
| `ios-result-demo.png` | The full demo chain: 原文 with fillers → 潤飾 as three bullets, tagged 示範 · Aurink 1 Pro with an honest caveat. |
| `ios-small-device-*.png` | The same screens on iPhone 17e (390 × 844 pt): layout flexes, nothing clipped. |

## macOS

| File | What it shows |
| --- | --- |
| `mac-record.png` | The resizable window, 錄音 tab. |
| `mac-history.png` | 歷史 — real dictation history from the demo runs, newest first. |
| `mac-meeting.png` | 會議 with the Mac-only 同時錄系統聲音 switch. |
| `mac-settings.png` | 設定. |
| `mac-menubar-popover.png` | The 聽 menu-bar item's popover. |
| `mac-recording.png` | The window mid-take: ink 聽 glyph, 錄音中, 停止並潤飾. |
| `mac-floating-panel.png` | **The new dictation HUD**: 錄音中, live partial text, the ⌥Space 停止 hint, the running clock and a mic-level meter, floating over everything without taking focus. |
