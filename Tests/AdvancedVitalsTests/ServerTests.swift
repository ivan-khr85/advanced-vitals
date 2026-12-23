import Foundation
import Network
import Testing
@testable import AdvancedVitals

struct RequestTests {
    @Test func readsTheFirstLineAndTheToken() {
        let request = Request(head: Data("GET /v1/vitals?pretty HTTP/1.1\r\nHost: mac.local\r\nauthorization:  Bearer abc \r\nX: y".utf8))
        #expect(request?.method == "GET")
        #expect(request?.path == "/v1/vitals")
        #expect(request?.authorization == "Bearer abc")
    }

    @Test(arguments: [
        "", "GET", "GET /", "GET / FTP/1.0", "GET http://other/ HTTP/1.1", "GET / HTTP/1.1 more", "\u{0}\u{1}",
        "GET / HTTP/1.1\r\nAuthorization: Bearer a\r\nAuthorization: Bearer b",
    ])
    func refusesWhatIsNotARequest(head: String) {
        #expect(Request(head: Data(head.utf8)) == nil)
    }

    @Test func refusesBytesThatAreNotText() {
        #expect(Request(head: Data([0x47, 0x45, 0x54, 0x20, 0xff, 0xfe])) == nil)
    }
}

struct TokenTests {
    @Test func isNewEveryTimeAndFitsIntoAHeader() {
        let tokens = (0..<100).map { _ in Token.random().text }
        #expect(Set(tokens).count == 100)
        #expect(tokens.allSatisfy { $0.count == 43 && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) } })
    }

    @Test func readsBothKindsOfAuthorization() {
        #expect(Token(authorization: "Bearer abc") == Token(text: "abc"))
        #expect(Token(authorization: "bearer   abc") == Token(text: "abc"))
        #expect(Token(authorization: "Basic " + Data("anyone:abc".utf8).base64EncodedString()) == Token(text: "abc"))
    }

    @Test(arguments: [nil, "", "Bearer", "abc", "Digest abc", "Basic ???", "Basic YWJj"])
    func findsNoTokenInAnythingElse(authorization: String?) {
        #expect(Token(authorization: authorization) == nil)
    }

    @Test func fingerprintDoesNotContainTheToken() {
        let token = Token(text: "abc")
        #expect(token.fingerprint == ["ba7816bf8f01cfea414140de5dae2223", "b00361a396177a9cb410ff61f20015ad"].joined())
    }
}

struct LocalNetworkTests {
    private static let mac = NWEndpoint.Host("2001:db8:1:2::10")

    @Test(arguments: [
        "127.0.0.1", "10.1.2.3", "172.16.0.1", "172.31.255.1", "192.168.1.7", "169.254.1.1", "100.101.102.103", "::1", "fe80::1", "fd12:3456::1",
        "::ffff:192.168.1.5", "2001:db8:1:2::99",
    ])
    func letsNeighboursIn(address: String) {
        #expect(LocalNetwork.contains(NWEndpoint.Host(address), seenFrom: Self.mac))
    }

    @Test(arguments: ["8.8.8.8", "172.32.0.1", "172.15.0.1", "192.169.0.1", "100.128.0.1", "100.63.0.1", "2001:db8:1:3::99", "::ffff:8.8.8.8", "example.com"])
    func keepsTheInternetOut(address: String) {
        #expect(!LocalNetwork.contains(NWEndpoint.Host(address), seenFrom: Self.mac))
    }

    @Test func knowsNoNeighboursWithoutAnAddressOfItsOwn() {
        #expect(!LocalNetwork.contains(NWEndpoint.Host("2001:db8:1:2::99"), seenFrom: nil))
        #expect(!LocalNetwork.contains(nil, seenFrom: Self.mac))
    }
}

@Suite(.serialized) struct PreferencesTests {
    private func defaults(_ values: [String: Any]) -> UserDefaults {
        let defaults = UserDefaults(suiteName: "AdvancedVitalsTests")!
        defaults.removePersistentDomain(forName: "AdvancedVitalsTests")
        for (key, value) in values { defaults.set(value, forKey: key) }
        return defaults
    }

    @Test func sharesNothingUntilAsked() {
        #expect(Preferences(defaults([:])) == Preferences(sharing: .off, port: 48257, token: nil, openAtLogin: true))
    }

    @Test func ignoresValuesThatMakeNoSense() {
        let preferences = Preferences(defaults(["sharing": "everybody", "port": 70000, "openAtLogin": false]))
        #expect(!preferences.openAtLogin)
        #expect(preferences.sharing == .off)
        #expect(preferences.port == 48257)
    }
}

/// The real server on a free port of this Mac.
@Suite(.serialized) struct ServerTests {
    private let token = Token.random()

    private func withServer(token: Token?, pause: Duration = .zero, _ work: (UInt16) async throws -> Void) async throws {
        let (states, continuation) = AsyncStream.makeStream(of: Server.State.self)
        let server = Server(pause: { _ in pause }, fingerprint: { token?.fingerprint }) { continuation.yield($0) }
        await server.start(.mac, port: UInt16.random(in: 20000..<40000))
        for await state in states {
            guard case .ready(let port) = state else { Issue.record("\(state)"); break }
            try await work(port)
            break
        }
        await server.stop()
    }

    private func ask(_ path: String, _ port: UInt16, authorization: String? = nil, method: String = "GET") async throws -> (Int, Data, HTTPURLResponse) {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.httpMethod = method
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        return (http.statusCode, data, http)
    }

    @Test func answersWithTheToken() async throws {
        try await withServer(token: token) { port in
            let (status, data, response) = try await ask("/v1/vitals", port, authorization: "Bearer \(token.text)")
            #expect(status == 200)
            #expect(response.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect((json["volumes"] as? [Any])?.isEmpty == false)
            let (metricsStatus, metrics, _) = try await ask("/metrics", port, authorization: "Bearer \(token.text)")
            #expect(metricsStatus == 200)
            #expect(String(decoding: metrics, as: UTF8.self).hasPrefix("# HELP mac_info"))
        }
    }

    @Test func givesNothingWithoutIt() async throws {
        try await withServer(token: token) { port in
            for path in ["/v1/vitals", "/metrics"] {
                for authorization in [nil, "Bearer wrong", "Bearer \(token.fingerprint)", "Basic \(Data("a:b".utf8).base64EncodedString())"] {
                    let (status, data, response) = try await ask(path, port, authorization: authorization)
                    #expect(status == 401)
                    #expect(response.value(forHTTPHeaderField: "WWW-Authenticate") == "Bearer")
                    #expect(data.count < 200)
                }
            }
        }
    }

    @Test func givesNothingBeforeThereIsAToken() async throws {
        try await withServer(token: nil) { port in
            let status1 = try await ask("/v1/vitals", port, authorization: "Bearer ").0
            #expect(status1 == 401)
            let status2 = try await ask("/metrics", port).0
            #expect(status2 == 401)
        }
    }

    @Test func answersOnlyQuestions() async throws {
        try await withServer(token: token) { port in
            let status3 = try await ask("/health", port).0
            #expect(status3 == 200)
            let status4 = try await ask("/", port).0
            #expect(status4 == 200)
            let status5 = try await ask("/nothing", port).0
            #expect(status5 == 404)
            let status6 = try await ask("/v1/vitals", port, authorization: "Bearer \(token.text)", method: "POST").0
            #expect(status6 == 405)
            let (status, data, _) = try await ask("/health", port, method: "HEAD")
            #expect(status == 200 && data.isEmpty)
            let long = String(repeating: "a", count: 20000)
            let status7 = try await ask("/v1/vitals", port, authorization: "Bearer \(long)").0
            #expect(status7 == 431)
        }
    }

    @Test func averagesOverTheTimeSinceTheLastRequest() async throws {
        try await withServer(token: token) { port in
            func period() async throws -> Double {
                let (_, data, _) = try await ask("/v1/vitals", port, authorization: "Bearer \(token.text)")
                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                return try #require((json?["processor"] as? [String: Any])?["period"] as? Double)
            }
            let first = try await period()
            #expect(first < 2)
            try await Task.sleep(for: .seconds(2.5))
            let second = try await period()
            #expect(second >= 2.4)
        }
    }

    @Test func repeatsTheLastAnswerWhileTheMacIsBusy() async throws {
        try await withServer(token: token, pause: .seconds(3)) { port in
            /// Everything but the power, which is new every time.
            func answer() async throws -> NSDictionary {
                let json = try JSONSerialization.jsonObject(with: try await ask("/v1/vitals", port, authorization: "Bearer \(token.text)").1)
                var fields = try #require(json as? [String: Any])
                fields["power"] = nil
                return fields as NSDictionary
            }
            let first = try await answer()
            try await Task.sleep(for: .seconds(1.5))
            let second = try await answer()
            #expect(second == first)
            let stranger = try await ask("/v1/vitals", port, authorization: "Bearer wrong").0
            #expect(stranger == 401)
            try await Task.sleep(for: .seconds(2))
            let third = try await answer()
            #expect(third != first)
        }
    }

    @Test func silentConnectionsDoNotKeepOthersOut() async throws {
        try await withServer(token: token) { port in
            let silent = (0..<40).map { _ in NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp) }
            silent.forEach { $0.start(queue: .global()) }
            defer { silent.forEach { $0.cancel() } }
            try await Task.sleep(for: .milliseconds(300))
            let status = try await ask("/health", port).0
            #expect(status == 200)
        }
    }

    /// Home Assistant restarts or loses its network in the middle of a request.
    @Test func doesNotMindReadersWhoLeave() async throws {
        try await withServer(token: token) { port in
            let question = Data("GET /v1/vitals HTTP/1.1\r\nAuthorization: Bearer \(token.text)\r\n\r\n".utf8)
            for _ in 0..<10 {
                let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
                connection.start(queue: .global())
                connection.send(content: question, completion: .contentProcessed { _ in connection.forceCancel() })
            }
            try await Task.sleep(for: .milliseconds(300))
            let (status, data, _) = try await ask("/v1/vitals", port, authorization: "Bearer \(token.text)")
            #expect(status == 200 && !data.isEmpty)
        }
    }

    @Test func waitsForAPortThatIsTaken() async throws {
        let port = UInt16.random(in: 20000..<40000)
        func server() -> (Server, AsyncStream<Server.State>.Iterator) {
            let (states, continuation) = AsyncStream.makeStream(of: Server.State.self)
            return (Server(retryDelay: .milliseconds(100), fingerprint: { nil }) { continuation.yield($0) }, states.makeAsyncIterator())
        }
        var (first, firstStates) = server(), (second, secondStates) = server()
        await first.start(.mac, port: port)
        #expect(await firstStates.next() == .ready(port: port))
        await second.start(.mac, port: port)
        #expect(await secondStates.next() == .failed("The port is in use by another app"))
        await first.stop()
        var state = await secondStates.next()
        while case .failed = state { state = await secondStates.next() }
        #expect(state == .ready(port: port))
        await second.stop()
    }
}
