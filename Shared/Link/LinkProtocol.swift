import Foundation

// Phone-as-mic link: the phone records and recognises on the device, then sends TEXT ONLY
// (plus candidate keywords) to the Mac over the same Wi-Fi. No audio crosses the link.
// Pure Swift: compiled and tested without any network.

/// What the QR code carries. The iPhone camera opens it as an aurink:// link.
struct LinkPairing: Equatable, Sendable {
    var host: String
    var port: UInt16
    var token: String   // one-time pre-shared key, 32 hex chars
    var name: String    // Mac name shown on the phone

    var url: URL? {
        var c = URLComponents()
        c.scheme = "aurink"
        c.host = "pair"
        c.queryItems = [
            URLQueryItem(name: "h", value: host),
            URLQueryItem(name: "p", value: String(port)),
            URLQueryItem(name: "t", value: token),
            URLQueryItem(name: "n", value: name),
        ]
        return c.url
    }

    static func parse(_ url: URL) -> LinkPairing? {
        guard url.scheme == "aurink", url.host == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func v(_ k: String) -> String? { items.first { $0.name == k }?.value }
        guard let h = v("h"), !h.isEmpty, let ps = v("p"), let p = UInt16(ps), p > 0,
              let t = v("t"), t.count == 32, t.allSatisfy({ $0.isHexDigit }) else { return nil }
        return LinkPairing(host: h, port: p, token: t, name: v("n") ?? "Mac")
    }

    static func makeToken() -> String {
        var g = SystemRandomNumberGenerator()
        return (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &g)) }.joined()
    }
}

/// A word the phone thinks it heard, with where and how sure. Empty until a real
/// keyword spotter exists (see CTCKeywordSpotting). Candidates only: the polish step decides.
struct LinkCandidate: Codable, Equatable, Sendable {
    var word: String
    var start: Double
    var end: Double
    var score: Double
}

struct LinkText: Codable, Equatable, Sendable {
    var id: String
    var raw: String
    var text: String
    var candidates: [LinkCandidate]
    var duration: Double
}

enum LinkMessage: Codable, Equatable, Sendable {
    case hello(name: String)
    case text(LinkText)
    case ack(id: String)
    case bye
}

/// Length-prefixed JSON frames: 4-byte big-endian length, then the JSON body.
enum LinkFraming {
    static let maxFrame = 1 << 20

    static func encode(_ m: LinkMessage) -> Data? {
        guard let body = try? JSONEncoder().encode(m), body.count <= maxFrame else { return nil }
        var len = UInt32(body.count).bigEndian
        var out = Data(bytes: &len, count: 4)
        out.append(body)
        return out
    }

    struct Decoder {
        private var buffer = Data()
        private(set) var failed = false

        /// Feed received bytes; returns every complete message. After a bad frame `failed` is
        /// true and the connection should be dropped.
        mutating func feed(_ data: Data) -> [LinkMessage] {
            guard !failed else { return [] }
            buffer.append(data)
            var out: [LinkMessage] = []
            while buffer.count >= 4 {
                let b = [UInt8](buffer.prefix(4))
                let len = Int(b[0]) << 24 | Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3])
                if len <= 0 || len > LinkFraming.maxFrame { failed = true; buffer.removeAll(); return out }
                guard buffer.count >= 4 + len else { break }
                let body = buffer.subdata(in: 4..<(4 + len))
                buffer.removeSubrange(0..<(4 + len))
                guard let m = try? JSONDecoder().decode(LinkMessage.self, from: body) else { failed = true; buffer.removeAll(); return out }
                out.append(m)
            }
            return out
        }
    }
}
