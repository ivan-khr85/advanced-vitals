import Foundation
import Network
import OSLog

/// Answers questions about this Mac over HTTP. It does nothing until somebody asks.
actor Server {
    enum State: Equatable {
        case off
        case ready(port: UInt16)
        /// There is no network yet. It starts by itself when there is.
        case waiting
        case failed(String)
    }

    private struct Limits {
        static let connections = 16
        static let time = Duration.seconds(10)
    }

    // The network calls back on this queue, and the actor runs on it too.
    private let queue = DispatchSerialQueue(label: "server", qos: .userInitiated, autoreleaseFrequency: .workItem)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    /// The fingerprint of the token that is valid now.
    private let fingerprint: @Sendable () -> String?
    private let onChange: @Sendable (State) -> Void
    private var listener: NWListener?
    private var connections = 0
    /// The ones that haven't asked anything yet, the oldest first.
    private var silent: [NWConnection] = []
    private var meter = Meter()
    private var retry: Task<Void, Never>?
    private let retryDelay: Duration
    private let pause: @Sendable (Vitals.Processor) -> Duration
    /// Without it macOS slows down an app that nobody looks at, and the answers with it.
    private var activity: (any NSObjectProtocol)?

    init(
        retryDelay: Duration = .seconds(30), pause: @escaping @Sendable (Vitals.Processor) -> Duration = { $0.pause },
        fingerprint: @escaping @Sendable () -> String?, onChange: @escaping @Sendable (State) -> Void
    ) {
        self.retryDelay = retryDelay
        self.pause = pause
        self.fingerprint = fingerprint
        self.onChange = onChange
    }

    func start(_ sharing: Sharing, port: UInt16) {
        stop()
        guard sharing != .off else { return onChange(.off) }
        let port = NWEndpoint.Port(rawValue: port) ?? .any
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        if sharing == .mac { parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port) }
        do {
            let listener = try sharing == .mac ? NWListener(using: parameters) : NWListener(using: parameters, on: port)
            listener.stateUpdateHandler = { [weak self] state in self?.assumeIsolated { $0.listenerChanged(to: state, sharing, port.rawValue) } }
            listener.newConnectionHandler = { [weak self] connection in self?.assumeIsolated { $0.accept(connection) } }
            listener.start(queue: queue)
            self.listener = listener
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Answers requests for the vitals")
        } catch {
            onChange(.failed(error.localizedDescription))
        }
    }

    func stop() {
        retry?.cancel()
        retry = nil
        listener?.stateUpdateHandler = nil
        listener?.cancel()
        listener = nil
        activity.map(ProcessInfo.processInfo.endActivity)
        activity = nil
    }

    private func listenerChanged(to state: NWListener.State, _ sharing: Sharing, _ port: UInt16) {
        switch state {
        case .ready:
            onChange(.ready(port: listener?.port?.rawValue ?? 0))
        case .waiting:
            onChange(.waiting)
        case .failed(let error):
            Logger().error("Not listening: \(error.localizedDescription, privacy: .public)")
            stop()
            onChange(.failed(error == .posix(.EADDRINUSE) ? "The port is in use by another app" : error.localizedDescription))
            // Often it is the previous copy of this app, about to quit.
            retry = Task {
                try? await Task.sleep(for: retryDelay)
                if !Task.isCancelled { start(sharing, port: port) }
            }
        default:
            break
        }
    }

    private func accept(_ connection: NWConnection) {
        // Whoever only holds the line makes room for the next one.
        if connections >= Limits.connections {
            guard !silent.isEmpty else { return connection.cancel() }
            silent.removeFirst().cancel()
        }
        connections += 1
        silent.append(connection)
        connection.start(queue: queue)
        Task {
            await serve(connection)
            connection.cancel()
            connections -= 1
            silent.removeAll { $0 === connection }
        }
    }

    private func serve(_ connection: NWConnection) async {
        guard let head = await within(Limits.time, connection, { await self.receiveHead(from: connection) }) ?? nil else { return }
        silent.removeAll { $0 === connection }
        let answer: Response, method: String
        if head.count > Request.maximumSize {
            (answer, method) = (.problem(.tooLarge, "The request is too long"), "GET")
        } else if let request = Request(head: head), case .hostPort(let peer, _) = connection.endpoint {
            (answer, method) = (await response(to: request, from: "\(peer)"), request.method)
        } else {
            (answer, method) = (.problem(.badRequest, "This is not an HTTP request"), "GET")
        }
        await within(Limits.time, connection) { await connection.send(answer.data(for: method)) }
    }

    /// Nil when the other side has gone or isn't on this network. Longer than allowed when the request is.
    private func receiveHead(from connection: NWConnection) async -> Data? {
        var received = Data()
        while true {
            guard let more = await connection.receiveSome(), connection.isLocal else { return nil }
            received += more
            if let end = Request.end(of: received) { return received[..<end] }
            if received.count > Request.maximumSize { return received }
        }
    }

    /// Ends the connection of somebody who sends or reads too slowly.
    @discardableResult
    private func within<Value: Sendable>(_ time: Duration, _ connection: NWConnection, _ work: () async -> Value) async -> Value? {
        let timeout = Task {
            try await Task.sleep(for: time)
            connection.cancel()
        }
        defer { timeout.cancel() }
        return await work()
    }

    func response(to request: Request, from reader: String) async -> Response {
        guard ["GET", "HEAD"].contains(request.method) else { return .problem(.methodNotAllowed, "Only GET works here") }
        switch request.path {
        case "/":
            return .text("Advanced Vitals\n\nGET /v1/vitals   JSON\nGET /metrics     Prometheus\n\nBoth need the header Authorization: Bearer <token>.\n")
        case "/health":
            return .text("ok\n")
        case "/v1/vitals", "/metrics":
            guard let fingerprint = fingerprint() else { return .problem(.unauthorized, "There is no token yet. Copy one in the menu of Advanced Vitals.") }
            guard Token(authorization: request.authorization)?.fingerprint == fingerprint else {
                return .problem(.unauthorized, "The request needs the header Authorization: Bearer <token>")
            }
            if request.path == "/metrics" { return .metrics(Metrics.text(counters: .now, drives: .now)) }
            return .json(await vitals(for: reader).json)
        default:
            return .problem(.notFound, "There are /v1/vitals and /metrics")
        }
    }

    /// The averages since this reader's previous numbers. For a new one they take a second to measure.
    private func vitals(for reader: String) async -> Vitals {
        if var vitals = meter.vitals(for: reader) {
            // The power changes within seconds, and reading it costs next to nothing.
            vitals.power = .now(isPluggedIn: vitals.battery?.isPluggedIn ?? true)
            return vitals
        }
        var start = meter.start(for: reader)
        if start == nil {
            start = .now
            try? await Task.sleep(for: .seconds(1))
        }
        let end = Counters.now
        let vitals = Vitals(from: start ?? end, to: end, drives: .now)
        meter.remember(vitals, end, for: reader, pause: pause(vitals.processor))
        return vitals
    }
}

private extension NWConnection {
    var isLocal: Bool {
        guard case .hostPort(let peer, _) = endpoint else { return false }
        guard case .hostPort(let mac, _) = currentPath?.localEndpoint else { return LocalNetwork.contains(peer, seenFrom: nil) }
        return LocalNetwork.contains(peer, seenFrom: mac)
    }

    /// Nil when the other side has gone.
    func receiveSome() async -> Data? {
        await withCheckedContinuation { continuation in
            receive(minimumIncompleteLength: 1, maximumLength: Request.maximumSize) { data, _, _, _ in
                continuation.resume(returning: data?.isEmpty == false ? data : nil)
            }
        }
    }

    func send(_ data: Data) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in continuation.resume() })
        }
    }
}
