import Foundation

/// Who else can read the numbers.
enum Sharing: String, CaseIterable {
    /// Nobody: the app doesn't open a port.
    case off
    /// Apps on this Mac.
    case mac
    /// Devices on the same network.
    case network
}

/// How the app behaves. The menu edits these values; `defaults write` works too.
struct Preferences: Equatable {
    enum Key {
        static let sharing = "sharing"
        static let port = "port"
        static let token = "token"
        static let openAtLogin = "openAtLogin"
    }

    static let defaultPort: UInt16 = 48257

    var sharing = Sharing.off
    var port = defaultPort
    /// The fingerprint of the token, never the token itself.
    var token: String?
    var openAtLogin = true
}

extension Preferences {
    init(_ defaults: UserDefaults) {
        sharing = defaults.string(forKey: Key.sharing).flatMap(Sharing.init) ?? sharing
        port = UInt16(exactly: defaults.integer(forKey: Key.port)).flatMap { $0 > 0 ? $0 : nil } ?? port
        token = defaults.string(forKey: Key.token)
        openAtLogin = defaults.object(forKey: Key.openAtLogin) as? Bool ?? openAtLogin
    }
}
