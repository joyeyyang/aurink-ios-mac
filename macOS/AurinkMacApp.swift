import SwiftUI

@main
struct AurinkMacApp: App {
    @State private var model = RecorderModel(modelsDirectory: ModelManager.shared.asrDirectory)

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
