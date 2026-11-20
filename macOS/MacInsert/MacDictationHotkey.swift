import AppKit
import Carbon.HIToolbox
import ApplicationServices

/// Slice C (Mac): global Option+Space hotkey and paste-at-cursor.
/// The hotkey (Carbon RegisterEventHotKey) needs no permission. Pasting by synthesizing Cmd+V
/// needs the Accessibility permission, and does not work inside the App Sandbox.
@MainActor
final class MacDictationHotkey {
    static let shared = MacDictationHotkey()

    var onToggle: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    /// Register Option+Space. Returns false if another app already owns the combination.
    @discardableResult
    func register(onToggle: @escaping () -> Void) -> Bool {
        self.onToggle = onToggle
        unregister()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let me = Unmanaged<MacDictationHotkey>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { me.onToggle?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
        guard status == noErr else { return false }
        let id = EventHotKeyID(signature: OSType(0x41524B31) /* ARK1 */, id: 1)
        let reg = RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), id, GetApplicationEventTarget(), 0, &hotKeyRef)
        return reg == noErr
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef); self.hotKeyRef = nil }
        if let handlerRef { RemoveEventHandler(handlerRef); self.handlerRef = nil }
    }
}

enum MacPasteResult: Equatable {
    case pasted
    /// Accessibility not granted: text was left on the clipboard instead.
    case needsAccessibility
}

@MainActor
enum MacPaster {
    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that sends the user to Privacy & Security > Accessibility.
    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Put `text` on the pasteboard and press Cmd+V in the frontmost app, then restore the old clipboard.
    @discardableResult
    static func paste(_ text: String) async -> MacPasteResult {
        let pb = NSPasteboard.general
        guard hasAccessibility else {
            pb.clearContents(); pb.setString(text, forType: .string)
            requestAccessibility()
            return .needsAccessibility
        }
        let saved = pb.pasteboardItems?.map { item -> [NSPasteboard.PasteboardType: Data] in
            var d: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types { if let data = item.data(forType: t) { d[t] = data } }
            return d
        } ?? []
        pb.clearContents(); pb.setString(text, forType: .string)
        try? await Task.sleep(nanoseconds: 60_000_000)
        postCommandV()
        try? await Task.sleep(nanoseconds: 300_000_000)
        pb.clearContents()
        for entry in saved {
            let item = NSPasteboardItem()
            for (t, data) in entry { item.setData(data, forType: t) }
            pb.writeObjects([item])
        }
        return .pasted
    }

    private static func postCommandV() {
        let src = CGEventSource(stateID: .combinedSessionState)
        let v = CGKeyCode(kVK_ANSI_V)
        let down = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: false)
        down?.flags = .maskCommand; up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap); up?.post(tap: .cghidEventTap)
    }
}

/// The 零跳轉 flow on the Mac: a global hotkey starts and stops dictation from any
/// app, and the finished text is pasted at the cursor when 完成後自動貼上 is on.
/// No window opens and no app switches. Without the Accessibility permission the
/// text stays on the clipboard and the system prompt points at the setting.
@MainActor
final class MacZeroSwitch {
    static let shared = MacZeroSwitch()

    /// True while the take in flight was started from the hotkey.
    private(set) var hotkeyDriven = false
    /// False when another app already owns Option+Space.
    private(set) var hotkeyRegistered = false

    func activate(recorder: RecorderModel) {
        guard !hotkeyRegistered else { return }
        hotkeyRegistered = MacDictationHotkey.shared.register {
            if recorder.isRecording {
                recorder.stop()
            } else {
                MacZeroSwitch.shared.hotkeyDriven = true
                recorder.start()
            }
        }
        AurinkPipeline.shared.onFinal = { text in
            let fromHotkey = MacZeroSwitch.shared.hotkeyDriven
            MacZeroSwitch.shared.hotkeyDriven = false
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            // Never let a rule-fallback look like a polished result: the panel
            // says which engine ran, and why the model did not.
            let caveat = AurinkPipeline.shared.polish.result?.usedFallback == true
                ? (AurinkPipeline.shared.polish.result?.caveat ?? "規則潤飾 · 模型未執行")
                : nil
            AurinkBridge.diag("polish",
                              "mac final engine=\(AurinkPipeline.shared.polish.result?.engineName ?? "-") fallback=\(AurinkPipeline.shared.polish.result?.usedFallback == true) caveat=\(caveat ?? "-")")
            guard fromHotkey else {
                // Recorded from the app itself: the text is already on screen,
                // so the panel only confirms the take finished.
                MacFloatingPanel.shared.showResult(trimmed, note: caveat)
                return
            }
            guard SettingsStore.shared.autoPaste else {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(trimmed, forType: .string)
                MacFloatingPanel.shared.showResult(trimmed, note: caveat ?? "已複製 · 自動貼上已關閉")
                return
            }
            // Say what actually happened: a silent fallback to the clipboard
            // looks exactly like "nothing happened" from the user's side.
            Task {
                switch await MacPaster.paste(trimmed) {
                case .pasted:
                    MacFloatingPanel.shared.showResult(trimmed, note: caveat ?? "已貼到游標處")
                case .needsAccessibility:
                    MacFloatingPanel.shared.showResult(
                        trimmed,
                        note: "已複製 · 需在系統設定 > 隱私權與安全性 > 輔助使用開啟 Aurink"
                    )
                }
            }
        }
    }
}
