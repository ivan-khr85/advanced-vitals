import Foundation

/// What the app does when it is started in Terminal with an argument. It works over SSH too.
enum Command: String, CaseIterable {
    case json = "--json"
    case metrics = "--metrics"
    case homeAssistant = "--home-assistant"
    case newToken = "--new-token"
    case help = "--help"

    private var explanation: String {
        switch self {
        case .json: "print the vitals as JSON, the same as /v1/vitals"
        case .metrics: "print them for Prometheus, the same as /metrics"
        case .homeAssistant: "print the configuration for Home Assistant"
        case .newToken: "print a new token for the API; the old one stops working"
        case .help: "print this list"
        }
    }

    static func run(_ argument: String) -> Int32 {
        guard let command = Command(rawValue: argument) else {
            FileHandle.standardError.write(Data("Unknown argument \(argument)\n\n\(usage)".utf8))
            return 64
        }
        print(command.output, terminator: "")
        return 0
    }

    private static var usage: String {
        "Without an argument Advanced Vitals opens in the menu bar.\n\n" + allCases.map { "  \($0.rawValue.padding(toLength: 18, withPad: " ", startingAt: 0))\($0.explanation)\n" }.joined()
    }

    private var output: String {
        switch self {
        case .json:
            return String(decoding: Self.vitals.json, as: UTF8.self) + "\n"
        case .metrics:
            return Metrics.text(counters: .now, drives: .now)
        case .homeAssistant:
            let preferences = Preferences(.standard), address = Address.current
            return HomeAssistant(address: address, url: address.url(for: .network, port: preferences.port)).configuration(for: Self.vitals)
        case .newToken:
            let token = Token.random()
            UserDefaults.standard.set(token.fingerprint, forKey: Preferences.Key.token)
            return token.text + "\n"
        case .help:
            return Self.usage
        }
    }

    private static var vitals: Vitals {
        let start = Counters.now
        Thread.sleep(forTimeInterval: 1)
        return Vitals(from: start, to: .now, drives: .now)
    }
}
