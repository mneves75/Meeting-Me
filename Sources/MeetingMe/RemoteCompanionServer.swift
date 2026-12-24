import Foundation
import Network
import Security

/// Authenticated HTTP/1.1 server for the phone or second-screen companion, on Network.framework alone.
///
/// Each browser holds one event stream: first the whole state, then differences from what that browser was last sent.
/// At most one frame per browser is in flight, so a slow phone gets fewer, larger differences instead of a queue.
/// `specs/tla/CompanionStream.tla` models this exchange.
final class RemoteCompanionServer: @unchecked Sendable {
    typealias Handler = @MainActor @Sendable (CompanionCommand) -> CompanionDispatchResult
    static let maxStreams = 8
    static let maxConnections = 64
    /// One device can hold every stream and still send requests, but cannot take the slots of the others.
    static let maxConnectionsPerDevice = 16
    static let requestTimeoutSeconds = 10
    static let cookieName = "mm_session"

    /// Only touched on `queue`.
    private final class Client: @unchecked Sendable {
        let connection: NWConnection
        var deadline: DispatchSourceTimer?
        var stream: Stream?
        init(_ connection: NWConnection) { self.connection = connection }
        var device: NWEndpoint.Host? { if case .hostPort(let host, _) = connection.endpoint { host } else { nil } }
        func cancelDeadline() { deadline?.cancel(); deadline = nil }
    }
    private struct Stream {
        let gzip: GzipStream?
        var sent: CompanionState
        var sending = false
    }

    /// Guards every property below and runs every connection callback.
    private let queue = DispatchQueue(label: "local.meetingme.companion")
    private var listener: NWListener?
    private var clients = [ObjectIdentifier: Client]()
    private var heartbeat: DispatchSourceTimer?
    private var starting: StartGate?
    private var currentToken = ""
    private var currentBindLAN = false
    private var state: CompanionState
    private var handler: Handler
    /// A `start` that is no longer the latest attempt gives up instead of listening.
    private var latestAttempt = 0

    var isRunning: Bool { queue.sync { listener != nil } }
    var authToken: String { queue.sync { currentToken } }

    init(initialState: CompanionState = CompanionState(), handler: @escaping Handler = { _ in .accepted }) {
        state = initialState
        self.handler = handler
    }

    func setHandler(_ handler: @escaping Handler) { queue.sync { self.handler = handler } }

    func broadcast(_ state: CompanionState) {
        queue.async { [self] in
            self.state = state
            clients.values.forEach(sendChanges)
        }
    }

    // MARK: - Lifecycle

    /// Resumes its continuation once, whichever of ready, failed and torn down comes first.
    private final class StartGate: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<UInt16, Error>?
        private var cancelled = false
        func wait(_ continuation: CheckedContinuation<UInt16, Error>) { lock.withLock { self.continuation = continuation } }
        func cancel() { lock.withLock { cancelled = true } }
        var isCancelled: Bool { lock.withLock { cancelled } }
        func finish(_ result: Result<UInt16, Error>) {
            let waiting = lock.withLock {
                defer { continuation = nil }
                return continuation
            }
            // Outside the lock: resuming takes the task's lock, and cancelling the task holds that one while it calls
            // `cancel()`.
            waiting?.resume(with: result)
        }
    }

    /// Replaces any running listener and its token. Returns the bound port.
    func start(bindLAN: Bool, port: UInt16) async throws -> UInt16 {
        let attempt = queue.sync { latestAttempt += 1; return latestAttempt }
        // The listener being replaced holds the port for a moment after it is cancelled.
        for _ in 0..<20 {
            do {
                return try await listen(bindLAN: bindLAN, port: port, attempt: attempt)
            } catch NWError.posix(.EADDRINUSE) {
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        return try await listen(bindLAN: bindLAN, port: port, attempt: attempt)
    }

    private func listen(bindLAN: Bool, port: UInt16, attempt: Int) async throws -> UInt16 {
        try Task.checkCancellation()
        let token = try Self.generateToken()
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        // Frees the stream slot of a phone that left the network without closing its connection.
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        tcp.keepaliveInterval = 10
        tcp.keepaliveCount = 3
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(
            host: .ipv4(bindLAN ? .any : .loopback), port: NWEndpoint.Port(rawValue: port) ?? .any)
        let new = try NWListener(using: parameters)
        let gate = StartGate()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                gate.wait(continuation)
                new.stateUpdateHandler = { [weak self, weak new] state in
                    guard let self, let new else { return }
                    switch state {
                    case .ready:
                        guard !gate.isCancelled, listener === new, let port = new.port?.rawValue else {
                            abandon(new)
                            return gate.finish(.failure(CancellationError()))
                        }
                        startHeartbeat()
                        gate.finish(.success(port))
                    case .failed(let error):
                        gate.finish(.failure(error))
                        abandon(new)
                    default: break
                    }
                }
                new.newConnectionHandler = { [weak self] in self?.accept($0) }
                queue.async { [self] in
                    guard !gate.isCancelled, attempt == latestAttempt else {
                        return gate.finish(.failure(CancellationError()))
                    }
                    teardown()
                    starting = gate
                    currentToken = token
                    currentBindLAN = bindLAN
                    listener = new
                    new.start(queue: queue)
                }
            }
        } onCancel: {
            gate.cancel()
            queue.async { [weak self, weak new] in new.map { self?.abandon($0) } }
        }
    }

    func stop() {
        queue.sync {
            latestAttempt += 1
            teardown()
        }
    }

    private func abandon(_ stale: NWListener) {
        if listener === stale { teardown() } else { stale.cancel() }
    }

    private func teardown() {
        heartbeat?.cancel(); heartbeat = nil
        listener?.cancel(); listener = nil
        // The listener is released here and may never report `.cancelled` to the caller of `start`.
        starting?.finish(.failure(CancellationError())); starting = nil
        currentToken = ""
        clients.values.forEach(drop)
    }

    private func startHeartbeat() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 15, repeating: 15)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            for client in clients.values where client.stream?.sending == false { send(":\n\n", to: client) }
        }
        heartbeat = timer
        timer.resume()
    }

    // MARK: - Connections

    private func accept(_ connection: NWConnection) {
        let client = Client(connection)
        guard clients.count < Self.maxConnections,
            clients.values.count(where: { $0.device == client.device }) < Self.maxConnectionsPerDevice
        else { return connection.cancel() }
        clients[ObjectIdentifier(connection)] = client
        let deadline = DispatchSource.makeTimerSource(queue: queue)
        deadline.schedule(deadline: .now() + .seconds(Self.requestTimeoutSeconds))
        deadline.setEventHandler { [weak self, weak client] in client.map { self?.drop($0) } }
        client.deadline = deadline
        deadline.resume()
        connection.stateUpdateHandler = { [weak self, weak client] state in
            switch state {
            case .failed, .cancelled: client.map { self?.drop($0) }
            default: break
            }
        }
        connection.start(queue: queue)
        receive(from: client, after: Data())
    }

    private func drop(_ client: Client) {
        client.cancelDeadline()
        client.stream = nil
        clients.removeValue(forKey: ObjectIdentifier(client.connection))
        client.connection.cancel()
    }

    private func receive(from client: Client, after received: Data) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) {
            [weak self] chunk, _, isComplete, error in
            guard let self else { return }
            guard error == nil else { return drop(client) }
            let data = received + (chunk ?? Data())
            switch HTTPRequest.parse(data) {
            case .incomplete:
                if isComplete { drop(client) } else { receive(from: client, after: data) }
            case .error(let status, let reason):
                respond(client, status, ["error": reason])
            case .complete(let request):
                client.cancelDeadline()
                route(request, client)
            }
        }
    }

    // MARK: - Event stream

    private func openStream(_ request: HTTPRequest, _ client: Client) {
        guard clients.values.count(where: { $0.stream != nil }) < Self.maxStreams else {
            return respond(client, 503, ["error": "too_many_streams"])
        }
        let gzip = request.acceptsGzip ? GzipStream() : nil
        var headers = ["Content-Type": "text/event-stream; charset=utf-8", "Cache-Control": "no-store"]
        if gzip != nil { headers["Content-Encoding"] = "gzip" }
        client.stream = Stream(gzip: gzip, sent: state)
        client.connection.send(content: Self.head(200, headers), completion: .idempotent)
        send(Self.event("state", state), to: client)
        watchForDisconnect(client)
    }

    private func sendChanges(to client: Client) {
        guard let stream = client.stream, !stream.sending, stream.sent != state else { return }
        client.stream?.sent = state
        send(Self.event("delta", CompanionState.Delta(old: stream.sent, new: state)), to: client)
    }

    private func send(_ text: String, to client: Client) {
        client.stream?.sending = true
        let bytes = Data(text.utf8)
        client.connection.send(
            content: client.stream?.gzip?.compress(bytes) ?? bytes,
            completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                guard error == nil else { return drop(client) }
                client.stream?.sending = false
                sendChanges(to: client)
            })
    }

    static func event(_ name: String, _ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let json = (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return "event: \(name)\ndata: \(json)\n\n"
    }

    private func watchForDisconnect(_ client: Client) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) {
            [weak self] _, _, isComplete, error in
            guard let self, client.stream != nil else { return }
            if isComplete || error != nil { drop(client) } else { watchForDisconnect(client) }
        }
    }

    // MARK: - Routes

    private struct Route {
        let method: String
        var needsAuth = true
        let run: (RemoteCompanionServer) -> (HTTPRequest, Client) -> Void
    }
    private static let routes: [String: Route] = [
        "/": Route(method: "GET", needsAuth: false, run: serveShell),
        "/health": Route(method: "GET", needsAuth: false) { server in { server.respond($1, 200, ["ok": true]) } },
        "/api/auth": Route(method: "POST", needsAuth: false, run: signIn),
        "/api/logout": Route(method: "POST", needsAuth: false, run: signOut),
        "/api/state": Route(method: "GET", run: serveState),
        "/api/events": Route(method: "GET", run: openStream),
        "/api/ask": Route(method: "POST", run: ask),
        "/api/research": Route(method: "POST", run: research),
        "/api/action": Route(method: "POST", run: act),
        "/api/concepts/dismiss": Route(method: "POST", run: dismissConcept),
        "/api/screen/dismiss": Route(method: "POST") { server in { server.perform(.dismissScreenInsight, for: $1) } },
    ]

    private func route(_ request: HTTPRequest, _ client: Client) {
        guard isHostAllowed(request) else { return respond(client, 403, ["error": "forbidden_host"]) }
        guard request.method != "POST" || request.hasAllowedOrigin else {
            return respond(client, 403, ["error": "forbidden_origin"])
        }
        guard let route = Self.routes[request.path] else { return respond(client, 404, ["error": "not_found"]) }
        guard request.method == route.method else { return respond(client, 405, ["error": "method_not_allowed"]) }
        guard !route.needsAuth || isAuthorized(request) else { return respond(client, 401, ["error": "unauthorized"]) }
        route.run(self)(request, client)
    }

    /// Blocks DNS rebinding: a page on another name cannot reach this server under that name.
    private func isHostAllowed(_ request: HTTPRequest) -> Bool {
        let host = request.hostName
        return host == "127.0.0.1" || host == "localhost"
            || (currentBindLAN && host == LocalNetworkAddress.bestIPv4())
    }

    private func isAuthorized(_ request: HTTPRequest) -> Bool {
        !currentToken.isEmpty
            && request.credentials(cookie: Self.cookieName).contains { Self.timingSafeEqual($0, currentToken) }
    }

    private struct Shell {
        let body: Data
        let headers: [String: String]
        init(_ body: Data, encoding: String? = nil) {
            self.body = body
            var headers = [
                "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-cache", "Vary": "Accept-Encoding",
                "ETag": HTTPCompression.strongETag(for: body), "Content-Security-Policy": contentSecurityPolicy,
            ]
            headers["Content-Encoding"] = encoding
            self.headers = headers
        }
    }
    private static let contentSecurityPolicy =
        "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; "
        + "img-src data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
    private static let plainShell = Shell(Data(RemoteCompanionUI.html.utf8))
    private static let gzipShell = HTTPCompression.gzip(plainShell.body).map { Shell($0, encoding: "gzip") }

    private func serveShell(_ request: HTTPRequest, _ client: Client) {
        let shell = request.acceptsGzip ? Self.gzipShell ?? Self.plainShell : Self.plainShell
        let isCurrent = HTTPRequest.matchesETag(request.headers["if-none-match"], current: shell.headers["ETag"] ?? "")
        respond(client, isCurrent ? 304 : 200, body: isCurrent ? nil : shell.body, headers: shell.headers)
    }

    private func signIn(_ request: HTTPRequest, _ client: Client) {
        struct Body: Decodable { let token: String }
        guard let token = request.json(Body.self)?.token.clean, !currentToken.isEmpty,
            Self.timingSafeEqual(token, currentToken)
        else { return respond(client, 401, ["error": "unauthorized"]) }
        respond(client, 200, ["ok": true], cookie: currentToken)
    }

    private func signOut(_ request: HTTPRequest, _ client: Client) {
        respond(client, 200, ["ok": true], cookie: "; Max-Age=0")
    }

    private func serveState(_ request: HTTPRequest, _ client: Client) {
        var headers = ["Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store"]
        var body = (try? JSONEncoder().encode(state)) ?? Data("{}".utf8)
        if request.acceptsGzip, let compressed = HTTPCompression.gzip(body) {
            body = compressed
            headers["Content-Encoding"] = "gzip"
        }
        respond(client, 200, body: body, headers: headers)
    }

    private func ask(_ request: HTTPRequest, _ client: Client) {
        guard var payload = request.json(CompanionAskPayload.self) else {
            return respond(client, 400, ["error": "invalid_json"])
        }
        payload.question = payload.question.clean
        guard (1...4000).contains(payload.question.count) else {
            return respond(client, 400, ["error": "invalid_question"])
        }
        perform(.ask(payload), for: client)
    }

    private func research(_ request: HTTPRequest, _ client: Client) {
        struct Body: Decodable {
            let query: String
            let target: CompanionState.ResearchTarget
        }
        guard let body = request.json(Body.self), ResearchQueryPolicy.canSend(body.query) else {
            return respond(client, 400, ["error": "invalid_query"])
        }
        perform(.research(body.query.clean, body.target), for: client)
    }

    private func act(_ request: HTTPRequest, _ client: Client) {
        struct Body: Decodable { let action: CompanionAction }
        guard let body = request.json(Body.self) else { return respond(client, 400, ["error": "unknown_action"]) }
        perform(.action(body.action), for: client)
    }

    private func dismissConcept(_ request: HTTPRequest, _ client: Client) {
        struct Body: Decodable { let id: UUID }
        guard let body = request.json(Body.self) else { return respond(client, 400, ["error": "invalid_id"]) }
        perform(.dismissConcept(body.id), for: client)
    }

    private func perform(_ command: CompanionCommand, for client: Client) {
        let handler = handler
        Task { [weak self] in
            let result = await handler(command)
            self?.queue.async {
                switch result {
                case .accepted: self?.respond(client, 202, ["ok": true])
                case .conflict(let reason): self?.respond(client, 409, ["error": reason])
                }
            }
        }
    }

    // MARK: - Tokens

    static func generateToken() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func timingSafeEqual(_ a: String, _ b: String) -> Bool {
        let a = Array(a.utf8), b = Array(b.utf8)
        var difference: UInt8 = a.count == b.count ? 0 : 1
        for i in 0..<max(a.count, b.count) {
            difference |= (i < a.count ? a[i] : 0) ^ (i < b.count ? b[i] : 0)
        }
        return difference == 0
    }

    // MARK: - Responses

    private func respond(_ client: Client, _ status: Int, _ json: JSON, cookie: String? = nil) {
        var headers = ["Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store"]
        headers["Set-Cookie"] = cookie.map { "\(Self.cookieName)=\($0); HttpOnly; SameSite=Strict; Path=/" }
        respond(client, status, body: try? JSONSerialization.data(withJSONObject: json), headers: headers)
    }

    /// Every answer except the event stream closes its connection.
    private func respond(_ client: Client, _ status: Int, body: Data?, headers: [String: String]) {
        client.cancelDeadline()
        var headers = headers
        headers["Connection"] = "close"
        headers["Content-Length"] = body.map { String($0.count) }
        client.connection.send(
            content: Self.head(status, headers) + (body ?? Data()),
            completion: .contentProcessed { [weak self] _ in self?.drop(client) })
    }

    private static func head(_ status: Int, _ headers: [String: String]) -> Data {
        let security = ["X-Content-Type-Options": "nosniff", "X-Frame-Options": "DENY", "Referrer-Policy": "no-referrer"]
        let fields = headers.merging(security) { own, _ in own }.sorted { $0.key < $1.key }
        let lines = ["HTTP/1.1 \(status) \(reasonPhrases[status] ?? "Error")"] + fields.map { "\($0.key): \($0.value)" }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    private static let reasonPhrases = [
        200: "OK", 202: "Accepted", 304: "Not Modified", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden",
        404: "Not Found", 405: "Method Not Allowed", 409: "Conflict", 413: "Payload Too Large",
        431: "Request Header Fields Too Large", 501: "Not Implemented", 503: "Service Unavailable",
    ]
}
