import AppKit
import CoreImage.CIFilterBuiltins
import Darwin
import Foundation
import Network
import Security

enum CompanionAction: String, CaseIterable, Codable, Sendable {
    case explainConcept
    case webResearch
    case explainSlide
    case recap
    case summary
    case toggleHidden
    case toggleWeb
    case toggleRAG
    case toggleConceptWatch
    case toggleZeroFocus
    case toggleScreenWatch
    case cycleScreenProfile
    case cancelAsk
    case analyzeScreenNow
}

struct CompanionLineDTO: Codable, Equatable, Sendable {
    let id: String
    let time: Double
    let speaker: String
    let text: String
    let partial: Bool
}

struct CompanionConceptDTO: Codable, Equatable, Sendable {
    let id: String
    let term: String
    let summary: String
    let whyItMatters: String
    let searchQuery: String
    let model: String
}

struct CompanionReplyDTO: Codable, Equatable, Sendable {
    let id: String
    let question: String
    let answer: String
    let model: String
}

struct CompanionScreenInsightDTO: Codable, Equatable, Sendable {
    let id: String
    let headline: String
    let bullets: [String]
    let suggestedQuestion: String
    let searchQuery: String
    let profile: String
    let lod: String
    let model: String
}

struct CompanionSlideDTO: Codable, Equatable, Sendable {
    let id: String
    let timestamp: Double
    let title: String
    let ocrSummary: String
    let insightHeadline: String
}

struct CompanionState: Codable, Equatable, Sendable {
    var recording: Bool = false
    var stealth: Bool = false
    var zeroFocus: Bool = true
    var overlayHidden: Bool = false
    var webSearch: Bool = false
    var ragSearch: Bool = false
    var conceptWatch: Bool = false
    var busy: Bool = false
    var progress: String = ""
    var streamingQuestion: String = ""
    var streamingAnswer: String = ""
    var streamingModel: String = ""
    var screenWatchActive: Bool = false
    var screenWatchPhase: String = "off"
    var screenWatchProfile: String = "presentation"
    var screenInsight: CompanionScreenInsightDTO? = nil
    var slideTimeline: [CompanionSlideDTO] = []
    var lang: String = "pt-BR"
    var transcript: [CompanionLineDTO] = []
    var translations: [CompanionLineDTO] = []
    var concepts: [CompanionConceptDTO] = []
    var replies: [CompanionReplyDTO] = []
}

struct CompanionAskPayload: Decodable, Sendable {
    let question: String
    let webSearch: Bool?
    let ragSearch: Bool?
}

struct CompanionActionPayload: Decodable, Sendable {
    let action: String
}

struct CompanionDismissPayload: Decodable, Sendable {
    let id: String
}

enum CompanionDispatchResult: Equatable, Sendable {
    case accepted
    case conflict(String)
}

struct CompanionHandlers: Sendable {
    var onAsk: @Sendable (CompanionAskPayload) async -> CompanionDispatchResult
    var onAction: @Sendable (CompanionAction) async -> CompanionDispatchResult
    var onDismissConcept: @Sendable (UUID) async -> Void
    var onDismissScreenInsight: @Sendable () async -> Void = {}
}

enum LocalNetworkAddress {
    static func bestIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(first) }

        var fallback: String?
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
                let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET)
            else { continue }

            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(
                addr,
                socklen_t(addr.pointee.sa_len),
                &hostBuffer,
                socklen_t(hostBuffer.count),
                nil,
                0,
                NI_NUMERICHOST
            ) == 0 else { continue }

            let ip = String(cString: hostBuffer)
            let name = String(cString: current.pointee.ifa_name)
            if name == "en0" || name == "en1" {
                return ip
            }
            if fallback == nil && !ip.hasPrefix("169.254.") {
                fallback = ip
            }
        }
        return fallback
    }
}

enum QRCodeRenderer {
    static func image(for text: String, size: CGFloat = 180) -> NSImage? {
        guard let data = text.data(using: .utf8) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scale = max(1, size / max(1, output.extent.width))
        let transformed = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rep = NSCIImageRep(ciImage: transformed)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

private struct ParsedHTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data
}

private enum ParseResult {
    case incomplete
    case complete(ParsedHTTPRequest)
    case error(status: Int, reason: String)
}

/// Authenticated, zero-dependency HTTP/1.1 + SSE companion server powered by Network.framework.
/// Auth tokens are ephemeral (in-memory only), never persisted, and never logged.
final class RemoteCompanionServer: @unchecked Sendable {
    static let maxHeaderBytes = 8192
    static let maxBodyBytes = 65536
    static let maxSSEConnections = 8
    static let maxActiveConnections = 64
    static let requestTimeoutSeconds = 10
    static let cookieName = "mm_session"

    private let queue = DispatchQueue(label: "local.meetingme.companion")
    private var listener: NWListener?
    private var activeConnections = [ObjectIdentifier: NWConnection]()
    private var readDeadlines = [ObjectIdentifier: DispatchSourceTimer]()
    private var sseConnections = [ObjectIdentifier: NWConnection]()
    private var heartbeatTimer: DispatchSourceTimer?
    private var currentToken: String = ""
    private var currentPort: UInt16?
    private var currentBindLAN = false
    private var latestStateData: Data
    private var handlers: CompanionHandlers
    private static let securityHeaders: [(String, String)] = [
        ("Cache-Control", "no-store"),
        ("X-Content-Type-Options", "nosniff"),
        ("X-Frame-Options", "DENY"),
        ("Referrer-Policy", "no-referrer"),
    ]

    var actualPort: UInt16? { queue.sync { currentPort } }
    var isRunning: Bool { queue.sync { listener != nil } }
    var isBindingLAN: Bool { queue.sync { currentBindLAN } }
    var authToken: String { queue.sync { currentToken } }

    init(
        initialState: CompanionState = CompanionState(),
        handlers: CompanionHandlers = CompanionHandlers(
            onAsk: { _ in .accepted },
            onAction: { _ in .accepted },
            onDismissConcept: { _ in }
        )
    ) {
        self.handlers = handlers
        self.latestStateData = (try? JSONEncoder().encode(initialState)) ?? Data("{}".utf8)
    }

    func setHandlers(_ handlers: CompanionHandlers) {
        queue.sync { self.handlers = handlers }
    }

    static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            for i in bytes.indices {
                bytes[i] = UInt8.random(in: 0...255)
            }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func timingSafeEqual(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        let maxLen = max(aBytes.count, bBytes.count)
        var diff: UInt8 = aBytes.count == bBytes.count ? 0 : 1
        for i in 0..<maxLen {
            let lhs = i < aBytes.count ? aBytes[i] : 0
            let rhs = i < bBytes.count ? bBytes[i] : 0
            diff |= lhs ^ rhs
        }
        return diff == 0
    }

    func start(bindLAN: Bool, port: UInt16) async throws -> UInt16 {
        try Task.checkCancellation()
        let token = Self.generateToken()
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let host: NWEndpoint.Host = bindLAN ? .ipv4(.any) : .ipv4(.loopback)
        let nwPort: NWEndpoint.Port = (port == 0) ? .any : (NWEndpoint.Port(rawValue: port) ?? .any)
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: host, port: nwPort)

        let newListener = try NWListener(using: params)

        final class StartGate: @unchecked Sendable {
            private let lock = NSLock()
            private var resumed = false
            private var cancelled = false
            func markCancelled() {
                lock.lock()
                cancelled = true
                lock.unlock()
            }
            var isCancelled: Bool {
                lock.lock()
                defer { lock.unlock() }
                return cancelled
            }
            func finish(_ work: () -> Void) {
                lock.lock()
                defer { lock.unlock() }
                guard !resumed else { return }
                resumed = true
                work()
            }
        }
        let gate = StartGate()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                newListener.stateUpdateHandler = { [weak self, weak newListener] state in
                    guard let self, let newListener else { return }
                    switch state {
                    case .ready:
                        guard !gate.isCancelled, self.listener === newListener else {
                            if self.listener === newListener {
                                self.teardownLocked()
                            } else {
                                newListener.cancel()
                            }
                            gate.finish {
                                continuation.resume(throwing: CancellationError())
                            }
                            return
                        }
                        guard let boundPort = newListener.port?.rawValue else {
                            self.teardownLocked()
                            gate.finish {
                                continuation.resume(throwing: Failure("Companion listener started without a bound port."))
                            }
                            return
                        }
                        self.currentPort = boundPort
                        self.startHeartbeat()
                        gate.finish {
                            continuation.resume(returning: boundPort)
                        }
                    case .failed(let error):
                        if self.listener === newListener {
                            self.teardownLocked()
                        }
                        gate.finish {
                            continuation.resume(throwing: error)
                        }
                    case .cancelled:
                        gate.finish {
                            continuation.resume(throwing: CancellationError())
                        }
                    default:
                        break
                    }
                }

                newListener.newConnectionHandler = { [weak self] connection in
                    self?.accept(connection)
                }

                self.queue.async {
                    guard !gate.isCancelled, !Task.isCancelled else {
                        newListener.cancel()
                        gate.finish {
                            continuation.resume(throwing: CancellationError())
                        }
                        return
                    }
                    self.teardownLocked()
                    self.currentToken = token
                    self.currentBindLAN = bindLAN
                    self.listener = newListener
                    newListener.start(queue: self.queue)
                }
            }
        } onCancel: {
            gate.markCancelled()
            self.queue.async { [weak self, weak newListener] in
                guard let self, let newListener else { return }
                if self.listener === newListener {
                    self.teardownLocked()
                } else {
                    newListener.cancel()
                }
            }
        }
    }

    func stop() {
        queue.sync {
            teardownLocked()
        }
    }

    private func teardownLocked() {
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
        listener?.cancel()
        listener = nil
        currentPort = nil
        currentToken = ""
        for (_, timer) in readDeadlines { timer.cancel() }
        readDeadlines.removeAll()
        for (_, conn) in sseConnections { conn.cancel() }
        sseConnections.removeAll()
        for (_, conn) in activeConnections { conn.cancel() }
        activeConnections.removeAll()
    }

    func broadcastState(_ state: CompanionState) {
        guard let encoded = try? JSONEncoder().encode(state) else { return }
        queue.async { [weak self] in
            guard let self else { return }
            self.latestStateData = encoded
            guard !self.sseConnections.isEmpty else { return }
            var frame = Data("event: state\ndata: ".utf8)
            frame.append(encoded)
            frame.append(Data("\n\n".utf8))
            for (id, conn) in self.sseConnections {
                conn.send(content: frame, completion: .contentProcessed { [weak self] error in
                    if error != nil {
                        self?.queue.async {
                            self?.removeSSEConnection(id)
                        }
                    }
                })
            }
        }
    }

    private func startHeartbeat() {
        heartbeatTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .seconds(15), repeating: .seconds(15))
        timer.setEventHandler { [weak self] in
            guard let self, !self.sseConnections.isEmpty else { return }
            let ping = Data(": keepalive\n\n".utf8)
            for (id, conn) in self.sseConnections {
                conn.send(content: ping, completion: .contentProcessed { [weak self] error in
                    if error != nil {
                        self?.queue.async { self?.removeSSEConnection(id) }
                    }
                })
            }
        }
        heartbeatTimer = timer
        timer.resume()
    }

    private func cancelDeadline(for id: ObjectIdentifier) {
        if let timer = readDeadlines.removeValue(forKey: id) {
            timer.cancel()
        }
    }

    private func accept(_ connection: NWConnection) {
        guard activeConnections.count < Self.maxActiveConnections else {
            connection.cancel()
            return
        }
        let id = ObjectIdentifier(connection)
        activeConnections[id] = connection
        let deadline = DispatchSource.makeTimerSource(queue: queue)
        deadline.schedule(deadline: .now() + .seconds(Self.requestTimeoutSeconds))
        deadline.setEventHandler { [weak self, weak connection] in
            self?.cancelDeadline(for: id)
            connection?.cancel()
        }
        readDeadlines[id] = deadline
        deadline.resume()

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.queue.async {
                    self?.cancelDeadline(for: id)
                    self?.sseConnections.removeValue(forKey: id)
                    self?.activeConnections.removeValue(forKey: id)
                }
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveLoop(connection: connection, buffer: Data())
    }

    private func removeSSEConnection(_ id: ObjectIdentifier) {
        cancelDeadline(for: id)
        if let conn = sseConnections.removeValue(forKey: id) {
            conn.cancel()
        }
        activeConnections.removeValue(forKey: id)
    }

    private func receiveLoop(connection: NWConnection, buffer: Data) {
        let id = ObjectIdentifier(connection)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] chunk, _, isComplete, error in
            guard let self else { return }
            var nextBuffer = buffer
            if let chunk, !chunk.isEmpty {
                nextBuffer.append(chunk)
            }
            if error != nil {
                self.cancelDeadline(for: id)
                connection.cancel()
                return
            }
            if nextBuffer.count > Self.maxHeaderBytes + Self.maxBodyBytes {
                self.cancelDeadline(for: id)
                self.sendJSON(
                    connection: connection,
                    status: 413,
                    statusText: Self.reasonPhrase(413),
                    payload: ["error": "payload_too_large"],
                    close: true
                )
                return
            }
            switch Self.parseRequest(nextBuffer) {
            case .incomplete:
                if isComplete {
                    self.cancelDeadline(for: id)
                    connection.cancel()
                } else {
                    self.receiveLoop(connection: connection, buffer: nextBuffer)
                }
            case .error(let status, let reason):
                self.cancelDeadline(for: id)
                self.sendJSON(
                    connection: connection,
                    status: status,
                    statusText: Self.reasonPhrase(status),
                    payload: ["error": reason],
                    close: true
                )
            case .complete(let request):
                self.cancelDeadline(for: id)
                self.route(request, on: connection)
            }
        }
    }

    private static func parseRequest(_ data: Data) -> ParseResult {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEndRange = data.range(of: separator) else {
            if data.count > maxHeaderBytes {
                return .error(status: 431, reason: "headers_too_large")
            }
            return .incomplete
        }
        if headerEndRange.lowerBound > maxHeaderBytes {
            return .error(status: 431, reason: "headers_too_large")
        }
        let headerData = data[..<headerEndRange.lowerBound]
        guard let headerString = String(data: headerData, encoding: .utf8) else {
            return .error(status: 400, reason: "invalid_encoding")
        }
        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            return .error(status: 400, reason: "empty_request")
        }
        let parts = requestLine.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2 else {
            return .error(status: 400, reason: "bad_request_line")
        }
        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        let path = String(rawTarget.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0])

        var headers = [String: String]()
        let uniqueHeaders: Set<String> = ["content-length", "transfer-encoding", "host", "origin", "authorization", "cookie"]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else {
                return .error(status: 400, reason: "bad_header")
            }
            let rawName = line[..<colon]
            // Reject obsolete whitespace before ":" (RFC 9112 §5.1).
            if rawName.contains(where: { $0.isWhitespace }) || rawName.isEmpty {
                return .error(status: 400, reason: "bad_header")
            }
            let name = rawName.lowercased()
            if uniqueHeaders.contains(name) && headers[name] != nil {
                return .error(status: 400, reason: "duplicate_header")
            }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }

        if let te = headers["transfer-encoding"], !te.isEmpty {
            return .error(status: 501, reason: "transfer_encoding_not_supported")
        }

        var contentLength = 0
        if let rawLength = headers["content-length"] {
            guard let parsed = Int(rawLength), parsed >= 0 else {
                return .error(status: 400, reason: "invalid_content_length")
            }
            if parsed > maxBodyBytes {
                return .error(status: 413, reason: "payload_too_large")
            }
            contentLength = parsed
        }

        let bodyStart = headerEndRange.upperBound
        let availableBody = data.count - bodyStart
        if availableBody < contentLength {
            return .incomplete
        }
        let body = data[bodyStart..<(bodyStart + contentLength)]
        return .complete(ParsedHTTPRequest(method: method, path: path, headers: headers, body: Data(body)))
    }

    private func isAuthorized(_ request: ParsedHTTPRequest) -> Bool {
        guard !currentToken.isEmpty else { return false }
        if let auth = request.headers["authorization"] {
            let trimmed = auth.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix("bearer ") {
                let candidate = String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                if Self.timingSafeEqual(candidate, currentToken) {
                    return true
                }
            }
        }
        if let cookieHeader = request.headers["cookie"] {
            for pair in cookieHeader.split(separator: ";") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                guard kv.count == 2 else { continue }
                let name = kv[0].trimmingCharacters(in: .whitespaces)
                let value = kv[1].trimmingCharacters(in: .whitespaces)
                if name == Self.cookieName && Self.timingSafeEqual(value, currentToken) {
                    return true
                }
            }
        }
        return false
    }

    private func isHostAllowed(_ request: ParsedHTTPRequest) -> Bool {
        guard let rawHost = request.headers["host"]?.trimmingCharacters(in: .whitespaces).lowercased(), !rawHost.isEmpty else {
            return true
        }
        let hostOnly: String
        if rawHost.hasPrefix("["), let close = rawHost.firstIndex(of: "]") {
            hostOnly = String(rawHost[rawHost.index(after: rawHost.startIndex)..<close])
        } else {
            hostOnly = String(rawHost.split(separator: ":", maxSplits: 1)[0])
        }
        if hostOnly == "127.0.0.1" || hostOnly == "localhost" {
            return true
        }
        if currentBindLAN, let lanIP = LocalNetworkAddress.bestIPv4()?.lowercased(), hostOnly == lanIP {
            return true
        }
        return false
    }

    private static func isOriginAllowed(_ request: ParsedHTTPRequest) -> Bool {
        guard let origin = request.headers["origin"]?.trimmingCharacters(in: .whitespaces), !origin.isEmpty else {
            return true
        }
        guard let originURL = URL(string: origin),
            originURL.scheme?.lowercased() == "http",
            let originHost = originURL.host?.lowercased(),
            let hostHeader = request.headers["host"]?.trimmingCharacters(in: .whitespaces).lowercased(),
            !hostHeader.isEmpty
        else {
            return false
        }
        let originPort = originURL.port ?? 80
        let parts = hostHeader.split(separator: ":", maxSplits: 1)
        let hostOnly = String(parts[0])
        let hostPort = parts.count == 2 ? Int(parts[1]) : 80
        return originHost == hostOnly && originPort == hostPort
    }

    private func requireAuth(_ request: ParsedHTTPRequest, on connection: NWConnection) -> Bool {
        guard isAuthorized(request) else {
            sendJSON(connection: connection, status: 401, statusText: "Unauthorized", payload: ["error": "unauthorized"])
            return false
        }
        return true
    }

    private func sendDispatchResult(_ result: CompanionDispatchResult, on connection: NWConnection) {
        switch result {
        case .accepted:
            sendJSON(connection: connection, status: 202, statusText: "Accepted", payload: ["ok": true])
        case .conflict(let reason):
            sendJSON(connection: connection, status: 409, statusText: "Conflict", payload: ["error": reason])
        }
    }

    private func route(_ request: ParsedHTTPRequest, on connection: NWConnection) {
        guard isHostAllowed(request) else {
            sendJSON(connection: connection, status: 403, statusText: "Forbidden", payload: ["error": "forbidden_host"])
            return
        }
        if request.method == "POST" && request.path.hasPrefix("/api/") && !Self.isOriginAllowed(request) {
            sendJSON(connection: connection, status: 403, statusText: "Forbidden", payload: ["error": "forbidden_origin"])
            return
        }
        switch (request.method, request.path) {
        case ("GET", "/"):
            sendHTML(connection: connection, html: RemoteCompanionUI.html)

        case ("GET", "/health"):
            sendJSON(connection: connection, status: 200, statusText: "OK", payload: ["ok": true])

        case ("POST", "/api/auth"):
            struct AuthBody: Decodable { let token: String }
            guard let decoded = try? JSONDecoder().decode(AuthBody.self, from: request.body),
                !currentToken.isEmpty,
                Self.timingSafeEqual(decoded.token.clean, currentToken)
            else {
                sendJSON(connection: connection, status: 401, statusText: "Unauthorized", payload: ["error": "unauthorized"])
                return
            }
            let cookie = "\(Self.cookieName)=\(currentToken); HttpOnly; SameSite=Strict; Path=/"
            sendJSON(
                connection: connection,
                status: 200,
                statusText: "OK",
                payload: ["ok": true],
                extraHeaders: ["Set-Cookie": cookie]
            )

        case ("POST", "/api/logout"):
            let clear = "\(Self.cookieName)=; HttpOnly; SameSite=Strict; Path=/; Max-Age=0"
            sendJSON(
                connection: connection,
                status: 200,
                statusText: "OK",
                payload: ["ok": true],
                extraHeaders: ["Set-Cookie": clear]
            )

        case ("GET", "/api/state"):
            guard requireAuth(request, on: connection) else { return }
            sendRawResponse(
                connection: connection,
                status: 200,
                statusText: "OK",
                contentType: "application/json; charset=utf-8",
                body: latestStateData
            )

        case ("GET", "/api/events"):
            guard requireAuth(request, on: connection) else { return }
            guard sseConnections.count < Self.maxSSEConnections else {
                sendJSON(connection: connection, status: 503, statusText: "Service Unavailable", payload: ["error": "too_many_streams"])
                return
            }
            openSSEStream(connection: connection)

        case ("POST", "/api/ask"):
            guard requireAuth(request, on: connection) else { return }
            guard let payload = try? JSONDecoder().decode(CompanionAskPayload.self, from: request.body) else {
                sendJSON(connection: connection, status: 400, statusText: "Bad Request", payload: ["error": "invalid_json"])
                return
            }
            let trimmed = payload.question.clean
            guard !trimmed.isEmpty, trimmed.count <= 4000 else {
                sendJSON(connection: connection, status: 400, statusText: "Bad Request", payload: ["error": "invalid_question"])
                return
            }
            let sanitized = CompanionAskPayload(
                question: trimmed,
                webSearch: payload.webSearch,
                ragSearch: payload.ragSearch
            )
            let callback = handlers.onAsk
            Task { [weak self] in
                let result = await callback(sanitized)
                guard let self else { return }
                self.queue.async {
                    self.sendDispatchResult(result, on: connection)
                }
            }

        case ("POST", "/api/action"):
            guard requireAuth(request, on: connection) else { return }
            guard let payload = try? JSONDecoder().decode(CompanionActionPayload.self, from: request.body),
                let action = CompanionAction(rawValue: payload.action)
            else {
                sendJSON(connection: connection, status: 400, statusText: "Bad Request", payload: ["error": "unknown_action"])
                return
            }
            let callback = handlers.onAction
            Task { [weak self] in
                let result = await callback(action)
                guard let self else { return }
                self.queue.async {
                    self.sendDispatchResult(result, on: connection)
                }
            }

        case ("POST", "/api/concepts/dismiss"):
            guard requireAuth(request, on: connection) else { return }
            guard let payload = try? JSONDecoder().decode(CompanionDismissPayload.self, from: request.body),
                let id = UUID(uuidString: payload.id)
            else {
                sendJSON(connection: connection, status: 400, statusText: "Bad Request", payload: ["error": "invalid_id"])
                return
            }
            let callback = handlers.onDismissConcept
            Task { await callback(id) }
            sendJSON(connection: connection, status: 200, statusText: "OK", payload: ["ok": true])

        case ("POST", "/api/screen/dismiss"):
            guard requireAuth(request, on: connection) else { return }
            let callback = handlers.onDismissScreenInsight
            Task { await callback() }
            sendJSON(connection: connection, status: 200, statusText: "OK", payload: ["ok": true])

        case (_, "/"), (_, "/health"), (_, "/api/auth"), (_, "/api/logout"), (_, "/api/state"),
            (_, "/api/events"), (_, "/api/ask"), (_, "/api/action"), (_, "/api/concepts/dismiss"),
            (_, "/api/screen/dismiss"):
            sendJSON(connection: connection, status: 405, statusText: "Method Not Allowed", payload: ["error": "method_not_allowed"])

        default:
            sendJSON(connection: connection, status: 404, statusText: "Not Found", payload: ["error": "not_found"])
        }
    }

    private func openSSEStream(connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        sseConnections[id] = connection
        var header = "HTTP/1.1 200 OK\r\n"
        header += "Content-Type: text/event-stream; charset=utf-8\r\n"
        header += "Connection: keep-alive\r\n"
        for (k, v) in Self.securityHeaders {
            header += "\(k): \(v)\r\n"
        }
        header += "\r\n"
        var initial = Data(header.utf8)
        initial.append(Data("event: state\ndata: ".utf8))
        initial.append(latestStateData)
        initial.append(Data("\n\n".utf8))
        connection.send(content: initial, completion: .contentProcessed { [weak self] error in
            if error != nil {
                self?.queue.async { self?.removeSSEConnection(id) }
            }
        })
        watchSSEDisconnect(connection: connection, id: id)
    }

    private func watchSSEDisconnect(connection: NWConnection, id: ObjectIdentifier) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, isComplete, error in
            guard let self else { return }
            if isComplete || error != nil {
                self.removeSSEConnection(id)
            } else if self.sseConnections[id] != nil {
                self.watchSSEDisconnect(connection: connection, id: id)
            }
        }
    }

    private func sendHTML(connection: NWConnection, html: String) {
        let csp = "default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; img-src 'self' data:"
        sendRawResponse(
            connection: connection,
            status: 200,
            statusText: "OK",
            contentType: "text/html; charset=utf-8",
            body: Data(html.utf8),
            extraHeaders: ["Content-Security-Policy": csp]
        )
    }

    private func sendJSON(
        connection: NWConnection,
        status: Int,
        statusText: String,
        payload: JSON,
        extraHeaders: [String: String] = [:],
        close: Bool = true
    ) {
        let body = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data("{}".utf8)
        sendRawResponse(
            connection: connection,
            status: status,
            statusText: statusText,
            contentType: "application/json; charset=utf-8",
            body: body,
            extraHeaders: extraHeaders,
            close: close
        )
    }

    private func sendRawResponse(
        connection: NWConnection,
        status: Int,
        statusText: String,
        contentType: String,
        body: Data,
        extraHeaders: [String: String] = [:],
        close: Bool = true
    ) {
        var header = "HTTP/1.1 \(status) \(statusText)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        for (k, v) in Self.securityHeaders {
            header += "\(k): \(v)\r\n"
        }
        header += "Connection: \(close ? "close" : "keep-alive")\r\n"
        for (k, v) in extraHeaders.sorted(by: { $0.key < $1.key }) {
            header += "\(k): \(v)\r\n"
        }
        header += "\r\n"
        var response = Data(header.utf8)
        response.append(body)
        let id = ObjectIdentifier(connection)
        connection.send(content: response, completion: .contentProcessed { [weak self] _ in
            if close {
                connection.cancel()
                self?.queue.async {
                    self?.activeConnections.removeValue(forKey: id)
                }
            }
        })
    }

    private static func reasonPhrase(_ status: Int) -> String {
        switch status {
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 409: return "Conflict"
        case 413: return "Payload Too Large"
        case 431: return "Request Header Fields Too Large"
        case 501: return "Not Implemented"
        case 503: return "Service Unavailable"
        default: return "Error"
        }
    }
}
