# Aurink 聽筆 — UI only

Black-and-white editorial interface for Aurink, as a native SwiftUI Xcode project. Interface only: no ASR, no LLM, no audio. The recorder is a clock and the history is sample data.

Open `Aurink.xcodeproj` in Xcode 16 or newer. Three targets:

| Target | Platform | What it is |
| --- | --- | --- |
| `Aurink-iOS` | iPhone, iOS 17+ | App: 錄音 / 歷史 / 會議 / 設定 tabs, 潤飾結果 sheet, keyboard preview |
| `AurinkKeyboard` | iPhone, iOS 17+ | Keyboard extension: a microphone and a record state only, not a typing keyboard (216 pt, like the system keyboard) |
| `Aurink-macOS` | Mac, macOS 14+ | Resizable window with the five screens, plus a menu-bar popover |

## Layout

```
Shared/            SwiftUI screens, components, theme (used by both platforms)
iOS/               iPhone app shell + asset catalog (app icon)
iOSKeyboard/       keyboard extension host
iOSKeyboardSupport/Info.plist  keyboard extension Info.plist
macOS/             Mac app shell + asset catalog (app icon)
```

Sizing is adaptive: stacks, spacers, safe areas and `GeometryReader`, no fixed device frames. Tuned on iPhone 15 Pro (393 x 852 pt) and a MacBook Air window; it should flex from iPhone SE to Pro Max and from small to large Mac windows.

Fonts are system fonts (serif design for the 聽 glyph and headings, monospaced for labels), so no font files are bundled.

## Run

1. Open `Aurink.xcodeproj`.
2. Pick scheme `Aurink-iOS` (iPhone 15 Pro simulator or your device) or `Aurink-macOS`.
3. On a device, set your own Team under Signing. The bundle IDs are `com.example.aurink.*`; change them if Xcode says they are taken.
4. Keyboard: Settings > General > Keyboard > Keyboards > Add New Keyboard > Aurink.

CI: `build.yml` (run it from the Actions tab) compiles both schemes on a macOS runner without signing. `icons.yml` writes the app icon PNGs from `icons/*.b64` into the asset catalogs.
