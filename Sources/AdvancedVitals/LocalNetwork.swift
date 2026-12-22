import Foundation
import Network

/// Tells devices at home from the internet. A Mac can have an address that the whole internet reaches, with IPv6 every
/// one has, so a token alone shouldn't be what stands between it and everybody.
enum LocalNetwork {
    /// Also true for addresses of Tailscale and other VPNs.
    static func contains(_ peer: NWEndpoint.Host?, seenFrom mac: NWEndpoint.Host?) -> Bool {
        switch peer {
        case .ipv4(let address): isPrivate(address)
        case .ipv6(let address):
            if let address = address.asIPv4 { isPrivate(address) } else { isPrivate(address) || isNeighbour(address, of: mac) }
        default: false
        }
    }

    private static func isPrivate(_ address: IPv4Address) -> Bool {
        let bytes = [UInt8](address.rawValue)
        return switch (bytes[0], bytes[1]) {
        case (127, _), (10, _), (192, 168), (169, 254): true
        case (172, 16...31), (100, 64...127): true
        default: false
        }
    }

    private static func isPrivate(_ address: IPv6Address) -> Bool {
        let bytes = [UInt8](address.rawValue)
        // Loopback, unique local fc00::/7 and link-local fe80::/10.
        return address.isLoopback || bytes[0] & 0xfe == 0xfc || (bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80)
    }

    /// Two devices on one network share the first half of their public addresses.
    private static func isNeighbour(_ address: IPv6Address, of mac: NWEndpoint.Host?) -> Bool {
        guard case .ipv6(let own) = mac, own.asIPv4 == nil else { return false }
        return address.rawValue.prefix(8) == own.rawValue.prefix(8)
    }
}
