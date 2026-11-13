#if os(macOS)
import Foundation
import Network
import AppKit
import CoreImage
import Observation

/// Mac side: shows a QR, accepts the paired phone, and types the received text into the
/// frontmost app (clipboard + Cmd+V). Needs Accessibility permission for the paste.
@MainActor @Observable
final class MacLinkServer {
    static let shared = MacLinkServer()

    private(set) var pairing: LinkPairing?
    private(set) var qr: NSImage?
    private(set) var status = "尚未啟動"
    private(set) var phoneName: String?
    private(set) var received: [LinkText] = []
    var autoPaste = true

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private var decoder = LinkFraming.Decoder()

    func start() {
        stop()
        let token = LinkPairing.makeToken()
        do {
            let l = try NWListener(using: LinkTransport.parameters(token: token))
            l.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in self?.listenerState(state, token: token) }
            }
            l.newConnectionHandler = { [weak self] conn in
                Task { @MainActor in self?.accept(conn) }
            }
            l.start(queue: .main)
            listener = l
            status = "啟動中"
        } catch {
            status = "無法啟動:\(error.localizedDescription)"
        }
    }

    func stop() {
        connection?.cancel(); connection = nil
        listener?.cancel(); listener = nil
        pairing = nil; qr = nil; phoneName = nil
    }

    private func listenerState(_ state: NWListener.State, token: String) {
        switch state {
        case .ready:
            guard let port = listener?.port?.rawValue, let ip = LinkTransport.localIPv4() else {
                status = "找不到區域網路位址,請確認已連上 Wi-Fi"; return
            }
            let p = LinkPairing(host: ip, port: port, token: token, name: Host.current().localizedName ?? "Mac")
            pairing = p
            qr = p.url.flatMap { Self.qrImage($0.absoluteString) }
            status = "用 iPhone 相機掃描 QR"
        case .failed(let e):
            status = "失敗:\(e.localizedDescription)"
        default: break
        }
    }

    private func accept(_ conn: NWConnection) {
        connection?.cancel()          // one phone at a time
        connection = conn
        decoder = LinkFraming.Decoder()
        conn.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .failed, .cancelled: if self?.connection === conn { self?.phoneName = nil; self?.status = "手機已離線" }
                default: break
                }
            }
        }
        conn.start(queue: .main)
        receive(on: conn)
    }

    private func receive(on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            Task { @MainActor in
                guard let self, self.connection === conn else { return }
                if let data, !data.isEmpty {
                    for m in self.decoder.feed(data) { self.handle(m, on: conn) }
                    if self.decoder.failed { conn.cancel(); return }
                }
                if done || error != nil { return }
                self.receive(on: conn)
            }
        }
    }

    private func handle(_ m: LinkMessage, on conn: NWConnection) {
        switch m {
        case .hello(let name):
            phoneName = name
            status = "已連線:\(name)"
        case .text(let t):
            received.insert(t, at: 0)
            if received.count > 50 { received.removeLast() }
            if autoPaste { Self.paste(t.text) }
            if let d = LinkFraming.encode(.ack(id: t.id)) {
                conn.send(content: d, completion: .contentProcessed { _ in })
            }
        case .ack: break
        case .bye: conn.cancel(); phoneName = nil; status = "手機已離線"
        }
    }

    static func qrImage(_ s: String) -> NSImage? {
        guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(s.utf8), forKey: "inputMessage")
        f.setValue("M", forKey: "inputCorrectionLevel")
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        let rep = NSCIImageRep(ciImage: out)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }

    /// Clipboard + Cmd+V into the frontmost app. The old clipboard text is put back after.
    static func paste(_ text: String) {
        let pb = NSPasteboard.general
        let old = pb.string(forType: .string)
        pb.clearContents()
        pb.setString(text, forType: .string)
        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true)   // 9 = V
        let up = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false)
        down?.flags = .maskCommand; up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap); up?.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            pb.clearContents()
            if let old { pb.setString(old, forType: .string) }
        }
    }
}
#endif
