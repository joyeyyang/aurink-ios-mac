#if os(iOS)
import Foundation
import Network
import UIKit
import Observation

/// iPhone side: connects to the Mac from the scanned QR link and sends each finished
/// dictation as text. Audio never leaves the phone.
@MainActor @Observable
final class PhoneLinkClient {
    static let shared = PhoneLinkClient()

    private(set) var status = "未連線"
    private(set) var connected = false
    private(set) var macName: String?

    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private var decoder = LinkFraming.Decoder()
    @ObservationIgnored private var pendingAcks = Set<String>()

    func connect(_ p: LinkPairing) {
        disconnect()
        macName = p.name
        status = "連線中…"
        let conn = NWConnection(host: NWEndpoint.Host(p.host), port: NWEndpoint.Port(rawValue: p.port)!,
                                using: LinkTransport.parameters(token: p.token))
        connection = conn
        decoder = LinkFraming.Decoder()
        conn.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, self.connection === conn else { return }
                switch state {
                case .ready:
                    self.connected = true
                    self.status = "已連到 \(p.name)"
                    self.send(.hello(name: UIDevice.current.name))
                    self.receive(on: conn)
                case .failed(let e):
                    self.connected = false
                    self.status = "連線失敗:\(e.localizedDescription)。請確認和電腦在同一個 Wi-Fi"
                case .waiting(let e):
                    self.status = "等待網路:\(e.localizedDescription)"
                case .cancelled:
                    self.connected = false
                default: break
                }
            }
        }
        conn.start(queue: .main)
    }

    func disconnect() {
        if let c = connection { send(.bye); c.cancel() }
        connection = nil; connected = false; status = "未連線"
    }

    /// Called after every finished dictation. No-op when not linked.
    func sendResult(raw: String, text: String, duration: Double, candidates: [LinkCandidate] = []) {
        guard connected, !text.isEmpty else { return }
        let id = UUID().uuidString
        pendingAcks.insert(id)
        send(.text(LinkText(id: id, raw: raw, text: text, candidates: candidates, duration: duration)))
    }

    private func send(_ m: LinkMessage) {
        guard let c = connection, let d = LinkFraming.encode(m) else { return }
        c.send(content: d, completion: .contentProcessed { _ in })
    }

    private func receive(on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            Task { @MainActor in
                guard let self, self.connection === conn else { return }
                if let data, !data.isEmpty {
                    for m in self.decoder.feed(data) {
                        if case .ack(let id) = m { self.pendingAcks.remove(id) }
                    }
                    if self.decoder.failed { conn.cancel(); return }
                }
                if done || error != nil { self.connected = false; self.status = "已斷線"; return }
                self.receive(on: conn)
            }
        }
    }
}
#endif
