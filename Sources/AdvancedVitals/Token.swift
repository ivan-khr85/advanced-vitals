import CryptoKit
import Foundation

/// The password of the API. The app shows it once and keeps only its fingerprint, so nobody can read it on this Mac.
struct Token: Equatable {
    let text: String

    static func random() -> Token {
        let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        return Token(text: key.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: ""))
    }

    /// The token is random and long, so a plain hash is enough: there is nothing to guess.
    var fingerprint: String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }

}

extension Token {
    /// `Bearer <token>`, or `Basic` with the token as the password for tools that know only names and passwords.
    init?(authorization: String?) {
        let parts = (authorization ?? "").split(separator: " ", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2 else { return nil }
        switch parts[0].lowercased() {
        case "bearer":
            self.init(text: parts[1])
        case "basic":
            guard let data = Data(base64Encoded: parts[1]), let colon = data.firstIndex(of: UInt8(ascii: ":")) else { return nil }
            self.init(text: String(decoding: data[data.index(after: colon)...], as: UTF8.self))
        default:
            return nil
        }
    }
}
