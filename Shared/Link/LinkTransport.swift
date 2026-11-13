import Foundation
import Network

// TCP over the local network with TLS-PSK (the QR token is the key), so only a phone that
// scanned the QR can talk to the Mac and the text is encrypted on the Wi-Fi.
enum LinkTransport {
    static let identity = "aurink-link"

    static func parameters(token: String) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let key = Data(token.utf8)
        let ident = Data(identity.utf8)
        let keyData = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identData = ident.withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(
            tls.securityProtocolOptions, keyData as __DispatchData, identData as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(
            tls.securityProtocolOptions, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        return NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
    }

    /// First private IPv4 address of this machine (Wi-Fi first), for the QR code.
    static func localIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var best: String?
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let f = ptr.pointee
            guard let sa = f.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: f.ifa_name)
            guard name.hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            let ip = String(cString: host)
            if ip.hasPrefix("192.168.") || ip.hasPrefix("10.") || ip.hasPrefix("172.") {
                if name == "en0" { return ip }
                best = best ?? ip
            }
        }
        return best
    }
}
