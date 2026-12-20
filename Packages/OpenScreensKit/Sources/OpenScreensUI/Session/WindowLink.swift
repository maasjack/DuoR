#if os(iOS) || DUOR_HELPER
import Foundation
import Network
import Security

nonisolated struct WindowItem: Codable, Identifiable, Sendable, Equatable {
    let id: UUID
    let app: String
    let title: String
    let active: Bool
    let icon: Data?
}

nonisolated struct WindowReply: Codable, Sendable {
    let windows: [WindowItem]
    let message: String?
}

nonisolated enum DeskInput: Codable, Sendable {
    case key(UInt16, Bool)
    case caps(Bool)
    case move(Double, Double)
    case scroll(Double, Double)
    case button(right: Bool, down: Bool)
    case ping
}

nonisolated enum WindowLink {
    static let port: NWEndpoint.Port = 49573
    static func parameters(_ key: Data) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_add_pre_shared_key(options,
            key.withUnsafeBytes { DispatchData(bytes: $0) } as __DispatchData,
            Data("DuoR-Windows-v1".utf8).withUnsafeBytes { DispatchData(bytes: $0) } as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(options, tls_ciphersuite_t(rawValue: 0x00a8)!)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        return NWParameters(tls: tls, tcp: tcp)
    }

    // Each authenticated connection carries one command and one JSON line.
    static func receive(_ connection: NWConnection, limit: Int, data: Data = Data(),
                        done: @escaping @Sendable (Data?) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: min(65536, limit)) { bytes, _, end, error in
            guard let bytes, error == nil, data.count + bytes.count <= limit else { done(nil); return }
            let next = data + bytes
            if next.last == 10 { done(next.dropLast()); return }
            if end { done(nil); return }
            receive(connection, limit: limit, data: next, done: done)
        }
    }
}
#endif
