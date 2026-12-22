import Foundation

/// The first lines of an HTTP request. The API needs nothing more: it only answers questions.
struct Request: Equatable {
    /// More is not a request for this API.
    static let maximumSize = 8192

    let method: String
    let path: String
    let authorization: String?

    /// Nil when it isn't HTTP or says who asks in two different ways.
    init?(head: Data) {
        guard let text = String(bytes: head, encoding: .utf8) else { return nil }
        var lines = text.components(separatedBy: "\r\n")
        let start = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: false)
        guard start.count == 3, start[1].hasPrefix("/"), start[2].hasPrefix("HTTP/1.") else { return nil }
        method = String(start[0])
        path = String(start[1].prefix { $0 != "?" })
        let authorizations = lines.compactMap { line -> String? in
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            return parts.count == 2 && parts[0].lowercased() == "authorization" ? parts[1].trimmingCharacters(in: .whitespaces) : nil
        }
        guard authorizations.count < 2 else { return nil }
        authorization = authorizations.first
    }

    /// Where the head of a request ends in what has come so far.
    static func end(of data: Data) -> Data.Index? { data.firstRange(of: Data("\r\n\r\n".utf8))?.lowerBound }
}

struct Response: Equatable {
    enum Status: Int {
        case ok = 200
        case badRequest = 400
        case unauthorized = 401
        case notFound = 404
        case methodNotAllowed = 405
        case tooLarge = 431

        var reason: String {
            switch self {
            case .ok: "OK"
            case .badRequest: "Bad Request"
            case .unauthorized: "Unauthorized"
            case .notFound: "Not Found"
            case .methodNotAllowed: "Method Not Allowed"
            case .tooLarge: "Request Header Fields Too Large"
            }
        }
    }

    var status = Status.ok
    var type = "text/plain; charset=utf-8"
    var body = Data()

    static func json(_ body: Data) -> Response { Response(type: "application/json", body: body) }
    static func text(_ text: String) -> Response { Response(body: Data(text.utf8)) }
    /// The format that Prometheus reads.
    static func metrics(_ text: String) -> Response { Response(type: "text/plain; version=0.0.4; charset=utf-8", body: Data(text.utf8)) }

    static func problem(_ status: Status, _ explanation: String) -> Response {
        let body = try? JSONSerialization.data(withJSONObject: ["error": explanation], options: .withoutEscapingSlashes)
        return Response(status: status, type: "application/json", body: body ?? Data())
    }

    func data(for method: String) -> Data {
        var head = "HTTP/1.1 \(status.rawValue) \(status.reason)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n"
        if status == .unauthorized { head += "WWW-Authenticate: Bearer\r\n" }
        if status == .methodNotAllowed { head += "Allow: GET, HEAD\r\n" }
        head += "Cache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n"
        return Data(head.utf8) + (method == "HEAD" ? Data() : body)
    }
}
