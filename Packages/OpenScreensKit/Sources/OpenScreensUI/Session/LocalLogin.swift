import Foundation
import Network

enum LocalLogin {
    static func isLocalHost(_ address: String) -> Bool {
        let host = address.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.hasSuffix(".local") || host.hasSuffix(".local.") { return true }
        if let ip = IPv4Address(host) {
            let b = ip.rawValue
            return b[0] == 10 || (b[0] == 172 && (16...31).contains(b[1]))
                || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254)
        }
        guard let ip = IPv6Address(host) else { return false }
        let b = ip.rawValue
        return b[0] & 0xfe == 0xfc || (b[0] == 0xfe && b[1] & 0xc0 == 0x80)
    }
}
