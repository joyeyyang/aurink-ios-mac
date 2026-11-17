import SwiftUI
import AppKit

@main
struct AurinkMacApp: App {
    @State private var model = RecorderModel(modelsDirectory: ModelManager.shared.asrDirectory)

    init() {
        // Free the speech context before the process tears down: whisper's own
        // ggml aborts in its Metal cleanup if the context is still mapped, which
        // turned "quit" into a crash. (The GGUF side unloads itself via atexit.)
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { _ in
            ASREngineFactory.shutdown()
        }
    }

    var body: some Scene {
        WindowGroup("Aurink 聽筆") {
            MacRootView(model: model)
                .frame(minWidth: 400, idealWidth: 460, minHeight: 560, idealHeight: 680)
                .preferredColorScheme(.light)
        }
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            MacPopover(model: model)
                .frame(width: 380, height: 520)
                .preferredColorScheme(.light)
        } label: {
            Text("聽")
        }
        .menuBarExtraStyle(.window)
    }
}
