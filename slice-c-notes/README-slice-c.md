# Slice C: keyboard + insert

Files owned: Shared/KeyboardBridge/*, iOSKeyboard/*, iOSKeyboardSupport/*, macOS/MacInsert/*.

## Flow (iOS)
1. Keyboard mic tap -> new session id.
2. App alive (heartbeat < 6 s): Darwin notification + App Group command. App not alive: keyboard opens `aurink://dictate?session=ID` through the responder chain; the app records, user swipes back.
3. App (KeyboardSessionHost) drives a DictationSessionDriver and writes state (launching/recording/processing/ready/failed) and text to App Group UserDefaults, then posts a Darwin notification.
4. Keyboard shows state, and on `ready` calls textDocumentProxy.insertText once (consumed flag).

## Integration steps for whoever owns the app shell / project file (not done on slice-c, outside its folders)
- App target: add CODE_SIGN_ENTITLEMENTS = iOSKeyboardSupport/AurinkApp.entitlements; keyboard target: iOSKeyboardSupport/AurinkKeyboard.entitlements. Register App Group `group.com.example.aurink` for both bundle IDs (change together with the bundle IDs).
- App target: register URL scheme `aurink` (INFOPLIST_KEY_CFBundleURLTypes cannot be generated; needs an Info.plist or `CFBundleURLTypes` in a custom plist). Call `host.handle(url:)` from `.onOpenURL`.
- App root: `let host = KeyboardSessionHost(driver: RecordingDriverAdapter(recorder: recorder, polish: ...)); host.activate()`.
- Background recording after the keyboard launches the app needs UIBackgroundModes = audio on the app, and the recorder's AVAudioSession active (slice A).
- Keyboard needs Allow Full Access: Info.plist already sets RequestsOpenAccess = true.
- Mac: in AurinkMacApp call `MacDictationHotkey.shared.register { recorder.toggle() }`; on result call `await MacPaster.paste(text)`. Paste (synthesized Cmd+V) needs Accessibility permission and does not work with ENABLE_APP_SANDBOX = YES; set it to NO in the Mac target (or ship outside the Mac App Store).
