import SwiftUI
import AppKit

// Renders the keyboard UI in each session state to PNGs (macOS, ImageRenderer). Visual check only.
@MainActor func render(_ name: String, state: AurinkBridge.SessionState, message: String? = nil, elapsed: TimeInterval = 0) {
    let s = KeyboardSession()
    s.state = state; s.message = message; s.elapsed = elapsed; s.hasFullAccess = true
    let view = KeyboardSessionView(session: s, showsGlobe: true)
        .frame(width: 393, height: 216)
        .environment(\.colorScheme, .light)
    let r = ImageRenderer(content: view)
    r.scale = 3
    guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { print("render failed \(name)"); return }
    try? png.write(to: URL(fileURLWithPath: "out/\(name).png"))
    print("wrote \(name)")
}

MainActor.assumeIsolated {
    try? FileManager.default.createDirectory(atPath: "out", withIntermediateDirectories: true)
    render("kb-idle", state: .idle)
    render("kb-launching", state: .launching, message: "正在開啟 Aurink,錄音開始後請回到原本的 App")
    render("kb-recording", state: .recording, elapsed: 7.4)
    render("kb-processing", state: .processing)
    render("kb-failed", state: .failed, message: "請在 設定 > 鍵盤 > Aurink 開啟「允許完整取用」")
}
