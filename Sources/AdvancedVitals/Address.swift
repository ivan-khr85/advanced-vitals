import Foundation
import SystemConfiguration

/// How other devices call this Mac.
struct Address: Equatable {
    /// The name in System Settings, for people.
    let name: String
    /// The name on the local network, without `.local`.
    let host: String

    static var current: Address {
        let host = SCDynamicStoreCopyLocalHostName(nil) as String?
        return Address(name: SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Mac", host: host ?? "localhost")
    }

    func url(for sharing: Sharing, port: UInt16) -> String {
        "http://\(sharing == .network && host != "localhost" ? "\(host).local" : "localhost"):\(port)"
    }

    /// The host as a part of names in other programs: only small letters, digits and underscores.
    var key: String {
        let characters = host.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" }
        return String(characters).split(separator: "_").joined(separator: "_")
    }
}
