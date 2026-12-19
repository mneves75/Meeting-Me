import AppKit
import CoreImage.CIFilterBuiltins
import CryptoKit
import Darwin
import Foundation
import Network
import Security
import zlib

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

struct CompanionActionPayload: Decodable, Sendable { let action: String }
struct CompanionDismissPayload: Decodable, Sendable { let id: String }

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

/// Zero-dependency HTTP gzip compression powered by Darwin `libz`.
enum HTTPCompression {
    static func gzip(_ data: Data) -> Data? {
        guard !data.isEmpty else { return Data() }
        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            MAX_WBITS + 16,
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { return nil }
        defer { deflateEnd(&stream) }

        var output = Data(count: max(64, Int(deflateBound(&stream, uLong(data.count)))))
        let finalSize: Int? = data.withUnsafeBytes { srcRaw in
            guard let srcPtr = srcRaw.bindMemory(to: Bytef.self).baseAddress else { return nil }
            stream.next_in = UnsafeMutablePointer(mutating: srcPtr)
            stream.avail_in = uInt(data.count)
            return output.withUnsafeMutableBytes { dstRaw in
                guard let dstPtr = dstRaw.bindMemory(to: Bytef.self).baseAddress else { return nil }
                stream.next_out = dstPtr
                stream.avail_out = uInt(dstRaw.count)
                let rc = deflate(&stream, Z_FINISH)
                guard rc == Z_STREAM_END else { return nil }
                return Int(stream.total_out)
            }
        }
        guard let finalSize else { return nil }
        output.count = finalSize
        return output
    }

    static func gunzip(_ data: Data, maxOutputBytes: Int = 4 * 1024 * 1024) -> Data? {
        guard !data.isEmpty else { return Data() }
        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            MAX_WBITS + 16,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { return nil }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 16_384
        var chunk = [Bytef](repeating: 0, count: chunkSize)
        let ok: Bool = data.withUnsafeBytes { srcRaw in
            guard let srcPtr = srcRaw.bindMemory(to: Bytef.self).baseAddress else { return false }
            stream.next_in = UnsafeMutablePointer(mutating: srcPtr)
            stream.avail_in = uInt(data.count)
            while true {
                let rc: Int32 = chunk.withUnsafeMutableBufferPointer { dst in
                    stream.next_out = dst.baseAddress
                    stream.avail_out = uInt(dst.count)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    guard output.count + produced <= maxOutputBytes else { return false }
                    output.append(contentsOf: chunk.prefix(produced))
                }
                if rc == Z_STREAM_END { return true }
                if rc != Z_OK { return false }
            }
        }
        return ok ? output : nil
    }

    static func strongETag(for data: Data) -> String {
        let hex = SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
        return "\"\(hex)\""
    }
}

/// Incremental SSE delta codec sending only changed fields and append suffixes.
enum CompanionDelta {
    static func diff(from prev: CompanionState, to next: CompanionState, seq: UInt64) -> Data? {
        guard prev != next else { return nil }
        let encoder = JSONEncoder()
        func jsonObject<T: Encodable>(_ value: T) -> Any? {
            guard let d = try? encoder.encode(value) else { return nil }
            return try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])
        }

        var patch: [String: Any] = ["seq": seq]
        if prev.recording != next.recording { patch["recording"] = next.recording }
        if prev.stealth != next.stealth { patch["stealth"] = next.stealth }
        if prev.zeroFocus != next.zeroFocus { patch["zeroFocus"] = next.zeroFocus }
        if prev.overlayHidden != next.overlayHidden { patch["overlayHidden"] = next.overlayHidden }
        if prev.webSearch != next.webSearch { patch["webSearch"] = next.webSearch }
        if prev.ragSearch != next.ragSearch { patch["ragSearch"] = next.ragSearch }
        if prev.conceptWatch != next.conceptWatch { patch["conceptWatch"] = next.conceptWatch }
        if prev.busy != next.busy { patch["busy"] = next.busy }
        if prev.progress != next.progress { patch["progress"] = next.progress }
        if prev.streamingQuestion != next.streamingQuestion { patch["streamingQuestion"] = next.streamingQuestion }
        if prev.streamingModel != next.streamingModel { patch["streamingModel"] = next.streamingModel }
        if prev.screenWatchActive != next.screenWatchActive { patch["screenWatchActive"] = next.screenWatchActive }
        if prev.screenWatchPhase != next.screenWatchPhase { patch["screenWatchPhase"] = next.screenWatchPhase }
        if prev.screenWatchProfile != next.screenWatchProfile { patch["screenWatchProfile"] = next.screenWatchProfile }
        if prev.lang != next.lang { patch["lang"] = next.lang }

        if prev.streamingAnswer != next.streamingAnswer {
            if !prev.streamingAnswer.isEmpty,
                next.streamingAnswer.hasPrefix(prev.streamingAnswer),
                next.streamingAnswer.count > prev.streamingAnswer.count
            {
                patch["streamingAppend"] = String(next.streamingAnswer.dropFirst(prev.streamingAnswer.count))
            } else {
                patch["streamingAnswer"] = next.streamingAnswer
            }
        }

        if prev.screenInsight != next.screenInsight {
            patch["screenInsight"] = next.screenInsight.flatMap(jsonObject) ?? NSNull()
        }
        if prev.slideTimeline != next.slideTimeline {
            patch["slideTimeline"] = jsonObject(next.slideTimeline) ?? []
        }
        if prev.concepts != next.concepts {
            patch["concepts"] = jsonObject(next.concepts) ?? []
        }
        if prev.transcript != next.transcript {
            if !prev.transcript.isEmpty, next.transcript.count > prev.transcript.count,
                Array(next.transcript.prefix(prev.transcript.count)) == prev.transcript
            {
                patch["transcriptAppend"] = jsonObject(Array(next.transcript.dropFirst(prev.transcript.count))) ?? []
            } else {
                patch["transcript"] = jsonObject(next.transcript) ?? []
            }
        }
        if prev.translations != next.translations {
            if !prev.translations.isEmpty, next.translations.count > prev.translations.count,
                Array(next.translations.prefix(prev.translations.count)) == prev.translations
            {
                patch["translationsAppend"] = jsonObject(Array(next.translations.dropFirst(prev.translations.count))) ?? []
            } else {
                patch["translations"] = jsonObject(next.translations) ?? []
            }
        }
        if prev.replies != next.replies {
            if !prev.replies.isEmpty, next.replies.count > prev.replies.count,
                Array(next.replies.prefix(prev.replies.count)) == prev.replies
            {
                patch["repliesAppend"] = jsonObject(Array(next.replies.dropFirst(prev.replies.count))) ?? []
            } else {
                patch["replies"] = jsonObject(next.replies) ?? []
            }
        }
        return try? JSONSerialization.data(withJSONObject: patch, options: [.withoutEscapingSlashes])
    }

    @discardableResult
    static func apply(_ deltaData: Data, to state: inout CompanionState) -> UInt64? {
        guard let obj = try? JSONSerialization.jsonObject(with: deltaData) as? [String: Any] else { return nil }
        let decoder = JSONDecoder()
        func decode<T: Decodable>(_ type: T.Type, _ value: Any) -> T? {
            guard let raw = try? JSONSerialization.data(withJSONObject: value) else { return nil }
            return try? decoder.decode(type, from: raw)
        }

        if let v = obj["recording"] as? Bool { state.recording = v }
        if let v = obj["stealth"] as? Bool { state.stealth = v }
        if let v = obj["zeroFocus"] as? Bool { state.zeroFocus = v }
        if let v = obj["overlayHidden"] as? Bool { state.overlayHidden = v }
        if let v = obj["webSearch"] as? Bool { state.webSearch = v }
        if let v = obj["ragSearch"] as? Bool { state.ragSearch = v }
        if let v = obj["conceptWatch"] as? Bool { state.conceptWatch = v }
        if let v = obj["busy"] as? Bool { state.busy = v }
        if let v = obj["progress"] as? String { state.progress = v }
        if let v = obj["streamingQuestion"] as? String { state.streamingQuestion = v }
        if let v = obj["streamingAnswer"] as? String { state.streamingAnswer = v }
        if let v = obj["streamingAppend"] as? String { state.streamingAnswer += v }
        if let v = obj["streamingModel"] as? String { state.streamingModel = v }
        if let v = obj["screenWatchActive"] as? Bool { state.screenWatchActive = v }
        if let v = obj["screenWatchPhase"] as? String { state.screenWatchPhase = v }
        if let v = obj["screenWatchProfile"] as? String { state.screenWatchProfile = v }
        if let v = obj["lang"] as? String { state.lang = v }
        if let v = obj["screenInsight"] {
            state.screenInsight = (v is NSNull) ? nil : decode(CompanionScreenInsightDTO.self, v)
        }
        if let v = obj["slideTimeline"], let decoded = decode([CompanionSlideDTO].self, v) { state.slideTimeline = decoded }
        if let v = obj["concepts"], let decoded = decode([CompanionConceptDTO].self, v) { state.concepts = decoded }
        if let v = obj["transcript"], let decoded = decode([CompanionLineDTO].self, v) { state.transcript = decoded }
        if let v = obj["transcriptAppend"], let decoded = decode([CompanionLineDTO].self, v) { state.transcript.append(contentsOf: decoded) }
        if let v = obj["translations"], let decoded = decode([CompanionLineDTO].self, v) { state.translations = decoded }
        if let v = obj["translationsAppend"], let decoded = decode([CompanionLineDTO].self, v) { state.translations.append(contentsOf: decoded) }
        if let v = obj["replies"], let decoded = decode([CompanionReplyDTO].self, v) { state.replies = decoded }
        if let v = obj["repliesAppend"], let decoded = decode([CompanionReplyDTO].self, v) { state.replies.append(contentsOf: decoded) }
        return (obj["seq"] as? NSNumber)?.uint64Value
    }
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
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: hostBuffer)
            let name = String(cString: current.pointee.ifa_name)
            if name == "en0" || name == "en1" { return ip }
            if fallback == nil && !ip.hasPrefix("169.254.") { fallback = ip }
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
        let rep = NSCIImageRep(ciImage: output.transformed(by: CGAffineTransform(scaleX: scale, y: scale)))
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
/// Supports gzip compression, strong ETag/304 revalidation for the static shell, and incremental
/// SSE delta frames with monotonic sequence IDs (`id: <seq>`).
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
    private var currentToken = ""
    private var currentPort: UInt16?
    private var currentBindLAN = false
    private var latestState: CompanionState
    private var latestStateData: Data
    private var seq: UInt64 = 0
    private var handlers: CompanionHandlers

    private static let baseSecurityHeaders: [(String, String)] = [
        ("X-Content-Type-Options", "nosniff"),
        ("X-Frame-Options", "DENY"),
        ("Referrer-Policy", "no-referrer"),
    ]
    private static let shellCSP = "default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; img-src 'self' data:"
    private static let htmlData = Data(RemoteCompanionUI.html.utf8)
    private static let htmlGzipData = HTTPCompression.gzip(htmlData)
    private static let htmlETag = HTTPCompression.strongETag(for: htmlData)
    private static let htmlGzipETag = HTTPCompression.strongETag(for: htmlGzipData ?? htmlData)

    var actualPort: UInt16? { queue.sync { currentPort } }
    var isRunning: Bool { queue.sync { listener != nil } }
    var isBindingLAN: Bool { queue.sync { currentBindLAN } }
    var authToken: String { queue.sync { currentToken } }
    var currentSequence: UInt64 { queue.sync { seq } }

    init(
        initialState: CompanionState = CompanionState(),
        handlers: CompanionHandlers = CompanionHandlers(onAsk: { _ in .accepted }, onAction: { _ in .accepted }, onDismissConcept: { _ in })
    ) {
        self.handlers = handlers
        self.latestState = initialState
        self.latestStateData = (try? JSONEncoder().encode(initialState)) ?? Data("{}".utf8)
    }

    func setHandlers(_ handlers: CompanionHandlers) {
        queue.sync { self.handlers = handlers }
    }

    static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func timingSafeEqual(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        var diff: UInt8 = aBytes.count == bBytes.count ? 0 : 1
        for i in 0..<max(aBytes.count, bBytes.count) {
            diff |= (i < aBytes.count ? aBytes[i] : 0) ^ (i < bBytes.count ? bBytes[i] : 0)
        }
        return diff == 0
    }

    func start(bindLAN: Bool, port: UInt16) async throws -> UInt16 {
        try Task.checkCancellation()
        let token = Self.generateToken()
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let host: NWEndpoint.Host = bindLAN ? .ipv4(.any) : .ipv4(.loopback)
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: host, port: port == 0 ? .any : (NWEndpoint.Port(rawValue: port) ?? .any))
        let newListener = try NWListener(using: params)

        final class StartGate: @unchecked Sendable {
            private let lock = NSLock()
            private var resumed = false
            private var cancelled = false
            func markCancelled() { lock.withLock { cancelled = true } }
            var isCancelled: Bool { lock.withLock { cancelled } }
            func finish(_ work: () -> Void) {
                lock.withLock {
                    guard !resumed else { return }
                    resumed = true
                    work()
                }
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
                            if self.listener === newListener { self.teardownLocked() } else { newListener.cancel() }
                            gate.finish { continuation.resume(throwing: CancellationError()) }
                            return
                        }
                        guard let boundPort = newListener.port?.rawValue else {
                            self.teardownLocked()
                            gate.finish { continuation.resume(throwing: Failure("Companion listener started without a bound port.")) }
                            return
                        }
                        self.currentPort = boundPort
                        self.startHeartbeat()
                        gate.finish { continuation.resume(returning: boundPort) }
                    case .failed(let error):
                        if self.listener === newListener { self.teardownLocked() }
                        gate.finish { continuation.resume(throwing: error) }
                    case .cancelled:
                        gate.finish { continuation.resume(throwing: CancellationError()) }
                    default:
                        break
                    }
                }
                newListener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
                self.queue.async {
                    guard !gate.isCancelled, !Task.isCancelled else {
                        newListener.cancel()
                        gate.finish { continuation.resume(throwing: CancellationError()) }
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
                if self.listener === newListener { self.teardownLocked() } else { newListener.cancel() }
            }
        }
    }

    func stop() { queue.sync { teardownLocked() } }

    private func teardownLocked() {
        heartbeatTimer?.cancel(); heartbeatTimer = nil
        listener?.cancel(); listener = nil
        currentPort = nil; currentToken = ""
        for (_, timer) in readDeadlines { timer.cancel() }
        readDeadlines.removeAll()
        for (_, conn) in sseConnections { conn.cancel() }
        sseConnections.removeAll()
        for (_, conn) in activeConnections { conn.cancel() }
        activeConnections.removeAll()
    }

    func broadcastState(_ state: CompanionState) {
        queue.async { [weak self] in
            guard let self, state != self.latestState else { return }
            guard let encoded = try? JSONEncoder().encode(state) else { return }
            let nextSeq = self.seq + 1
            let delta = CompanionDelta.diff(from: self.latestState, to: state, seq: nextSeq)
            self.seq = nextSeq
            self.latestState = state
            self.latestStateData = encoded
            guard !self.sseConnections.isEmpty else { return }

            let frame: Data
            if let delta, delta.count < encoded.count {
                var f = Data("id: \(nextSeq)\nevent: delta\ndata: ".utf8)
                f.append(delta)
                f.append(Data("\n\n".utf8))
                frame = f
            } else {
                var f = Data("id: \(nextSeq)\nevent: state\ndata: ".utf8)
                f.append(encoded)
                f.append(Data("\n\n".utf8))
                frame = f
            }
            for (id, conn) in self.sseConnections {
                conn.send(content: frame, completion: .contentProcessed { [weak self] error in
                    if error != nil { self?.queue.async { self?.removeSSEConnection(id) } }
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
                    if error != nil { self?.queue.async { self?.removeSSEConnection(id) } }
                })
            }
        }
        heartbeatTimer = timer
        timer.resume()
    }

    private func cancelDeadline(for id: ObjectIdentifier) {
        readDeadlines.removeValue(forKey: id)?.cancel()
    }

    private func accept(_ connection: NWConnection) {
        guard activeConnections.count < Self.maxActiveConnections else { connection.cancel(); return }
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
            if case .failed = state { self?.cleanupConn(id) }
            else if case .cancelled = state { self?.cleanupConn(id) }
        }
        connection.start(queue: queue)
        receiveLoop(connection: connection, buffer: Data())
    }

    private func cleanupConn(_ id: ObjectIdentifier) {
        queue.async { [weak self] in
            self?.cancelDeadline(for: id)
            self?.sseConnections.removeValue(forKey: id)
            self?.activeConnections.removeValue(forKey: id)
        }
    }

    private func removeSSEConnection(_ id: ObjectIdentifier) {
        cancelDeadline(for: id)
        sseConnections.removeValue(forKey: id)?.cancel()
        activeConnections.removeValue(forKey: id)
    }

    private func receiveLoop(connection: NWConnection, buffer: Data) {
        let id = ObjectIdentifier(connection)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] chunk, _, isComplete, error in
            guard let self else { return }
            var nextBuffer = buffer
            if let chunk, !chunk.isEmpty { nextBuffer.append(chunk) }
            if error != nil { self.cancelDeadline(for: id); connection.cancel(); return }
            if nextBuffer.count > Self.maxHeaderBytes + Self.maxBodyBytes {
                self.cancelDeadline(for: id)
                self.sendJSON(connection: connection, status: 413, payload: ["error": "payload_too_large"])
                return
            }
            switch Self.parseRequest(nextBuffer) {
            case .incomplete:
                if isComplete { self.cancelDeadline(for: id); connection.cancel() }
                else { self.receiveLoop(connection: connection, buffer: nextBuffer) }
            case .error(let status, let reason):
                self.cancelDeadline(for: id)
                self.sendJSON(connection: connection, status: status, payload: ["error": reason])
            case .complete(let request):
                self.cancelDeadline(for: id)
                self.route(request, on: connection)
            }
        }
    }

    private static func parseRequest(_ data: Data) -> ParseResult {
        guard let headerEndRange = data.range(of: Data("\r\n\r\n".utf8)) else {
            return data.count > maxHeaderBytes ? .error(status: 431, reason: "headers_too_large") : .incomplete
        }
        guard headerEndRange.lowerBound <= maxHeaderBytes else { return .error(status: 431, reason: "headers_too_large") }
        guard let headerString = String(data: data[..<headerEndRange.lowerBound], encoding: .utf8) else {
            return .error(status: 400, reason: "invalid_encoding")
        }
        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return .error(status: 400, reason: "empty_request") }
        let parts = requestLine.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2 else { return .error(status: 400, reason: "bad_request_line") }
        let method = String(parts[0]).uppercased()
        let path = String(String(parts[1]).split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0])

        var headers = [String: String]()
        let uniqueHeaders: Set<String> = ["content-length", "transfer-encoding", "host", "origin", "authorization", "cookie"]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return .error(status: 400, reason: "bad_header") }
            let rawName = line[..<colon]
            if rawName.isEmpty || rawName.contains(where: { $0.isWhitespace }) { return .error(status: 400, reason: "bad_header") }
            let name = rawName.lowercased()
            if uniqueHeaders.contains(name) && headers[name] != nil { return .error(status: 400, reason: "duplicate_header") }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        if let te = headers["transfer-encoding"], !te.isEmpty { return .error(status: 501, reason: "transfer_encoding_not_supported") }
        var contentLength = 0
        if let rawLength = headers["content-length"] {
            guard let parsed = Int(rawLength), parsed >= 0 else { return .error(status: 400, reason: "invalid_content_length") }
            if parsed > maxBodyBytes { return .error(status: 413, reason: "payload_too_large") }
            contentLength = parsed
        }
        let bodyStart = headerEndRange.upperBound
        if data.count - bodyStart < contentLength { return .incomplete }
        return .complete(ParsedHTTPRequest(method: method, path: path, headers: headers, body: Data(data[bodyStart..<(bodyStart + contentLength)])))
    }

    static func acceptsGzipHeader(_ header: String?) -> Bool {
        guard let ae = header?.lowercased() else { return false }
        return ae.split(separator: ",").contains { token in
            let parts = token.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.first == "gzip" || parts.first == "x-gzip" else { return false }
            if let qPart = parts.dropFirst().first(where: { $0.hasPrefix("q=") }),
                let qVal = Double(qPart.dropFirst(2))
            {
                return qVal.isFinite && qVal > 0
            }
            return true
        }
    }

    static func matchesETag(_ header: String?, current: String) -> Bool {
        guard let header else { return false }
        let cleanCurrent = current.hasPrefix("W/") ? String(current.dropFirst(2)) : current
        return header.split(separator: ",").contains { rawToken in
            let token = rawToken.trimmingCharacters(in: .whitespaces)
            if token == "*" { return true }
            let normalized = token.hasPrefix("W/") ? String(token.dropFirst(2)) : token
            return normalized == cleanCurrent
        }
    }

    private func acceptsGzip(_ request: ParsedHTTPRequest) -> Bool {
        Self.acceptsGzipHeader(request.headers["accept-encoding"])
    }

    private func isAuthorized(_ request: ParsedHTTPRequest) -> Bool {
        guard !currentToken.isEmpty else { return false }
        if let auth = request.headers["authorization"]?.trimmingCharacters(in: .whitespaces),
            auth.lowercased().hasPrefix("bearer ")
        {
            if Self.timingSafeEqual(String(auth.dropFirst(7)).trimmingCharacters(in: .whitespaces), currentToken) { return true }
        }
        if let cookieHeader = request.headers["cookie"] {
            for pair in cookieHeader.split(separator: ";") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                if kv.count == 2, kv[0].trimmingCharacters(in: .whitespaces) == Self.cookieName,
                    Self.timingSafeEqual(kv[1].trimmingCharacters(in: .whitespaces), currentToken)
                {
                    return true
                }
            }
        }
        return false
    }

    private func isHostAllowed(_ request: ParsedHTTPRequest) -> Bool {
        guard let rawHost = request.headers["host"]?.trimmingCharacters(in: .whitespaces).lowercased(), !rawHost.isEmpty else { return true }
        let hostOnly: String
        if rawHost.hasPrefix("["), let close = rawHost.firstIndex(of: "]") {
            hostOnly = String(rawHost[rawHost.index(after: rawHost.startIndex)..<close])
        } else {
            hostOnly = String(rawHost.split(separator: ":", maxSplits: 1)[0])
        }
        if hostOnly == "127.0.0.1" || hostOnly == "localhost" { return true }
        return currentBindLAN && (LocalNetworkAddress.bestIPv4()?.lowercased() == hostOnly)
    }

    private static func isOriginAllowed(_ request: ParsedHTTPRequest) -> Bool {
        guard let origin = request.headers["origin"]?.trimmingCharacters(in: .whitespaces), !origin.isEmpty else { return true }
        guard let originURL = URL(string: origin),
            originURL.scheme?.lowercased() == "http",
            let originHost = originURL.host?.lowercased(),
            let hostHeader = request.headers["host"]?.trimmingCharacters(in: .whitespaces).lowercased(),
            !hostHeader.isEmpty
        else { return false }
        let originPort = originURL.port ?? 80
        let parts = hostHeader.split(separator: ":", maxSplits: 1)
        return originHost == String(parts[0]) && originPort == (parts.count == 2 ? Int(parts[1]) : 80)
    }

    private func requireAuth(_ request: ParsedHTTPRequest, on connection: NWConnection) -> Bool {
        guard isAuthorized(request) else {
            sendJSON(connection: connection, status: 401, payload: ["error": "unauthorized"])
            return false
        }
        return true
    }

    private func sendDispatchResult(_ result: CompanionDispatchResult, on connection: NWConnection) {
        switch result {
        case .accepted: sendJSON(connection: connection, status: 202, payload: ["ok": true])
        case .conflict(let reason): sendJSON(connection: connection, status: 409, payload: ["error": reason])
        }
    }

    private func route(_ request: ParsedHTTPRequest, on connection: NWConnection) {
        guard isHostAllowed(request) else { sendJSON(connection: connection, status: 403, payload: ["error": "forbidden_host"]); return }
        if request.method == "POST" && request.path.hasPrefix("/api/") && !Self.isOriginAllowed(request) {
            sendJSON(connection: connection, status: 403, payload: ["error": "forbidden_origin"]); return
        }
        switch (request.method, request.path) {
        case ("GET", "/"):
            let ifNone = request.headers["if-none-match"]?.trimmingCharacters(in: .whitespaces)
            let useGzip = acceptsGzip(request) && Self.htmlGzipData != nil
            let selectedETag = useGzip ? Self.htmlGzipETag : Self.htmlETag
            var shellHeaders: [String: String] = [
                "Cache-Control": "no-cache",
                "ETag": selectedETag,
                "Vary": "Accept-Encoding",
                "Content-Security-Policy": Self.shellCSP,
            ]
            if Self.matchesETag(ifNone, current: selectedETag) {
                sendRawResponse(connection: connection, status: 304, contentType: "text/html; charset=utf-8", body: Data(), extraHeaders: shellHeaders)
                return
            }
            if useGzip, let gz = Self.htmlGzipData {
                shellHeaders["Content-Encoding"] = "gzip"
                sendRawResponse(connection: connection, status: 200, contentType: "text/html; charset=utf-8", body: gz, extraHeaders: shellHeaders)
            } else {
                sendRawResponse(connection: connection, status: 200, contentType: "text/html; charset=utf-8", body: Self.htmlData, extraHeaders: shellHeaders)
            }

        case ("GET", "/health"):
            sendJSON(connection: connection, status: 200, payload: ["ok": true])

        case ("POST", "/api/auth"):
            struct AuthBody: Decodable { let token: String }
            guard let decoded = try? JSONDecoder().decode(AuthBody.self, from: request.body),
                !currentToken.isEmpty, Self.timingSafeEqual(decoded.token.clean, currentToken)
            else { sendJSON(connection: connection, status: 401, payload: ["error": "unauthorized"]); return }
            sendJSON(connection: connection, status: 200, payload: ["ok": true],
                extraHeaders: ["Set-Cookie": "\(Self.cookieName)=\(currentToken); HttpOnly; SameSite=Strict; Path=/"])

        case ("POST", "/api/logout"):
            sendJSON(connection: connection, status: 200, payload: ["ok": true],
                extraHeaders: ["Set-Cookie": "\(Self.cookieName)=; HttpOnly; SameSite=Strict; Path=/; Max-Age=0"])

        case ("GET", "/api/state"):
            guard requireAuth(request, on: connection) else { return }
            var headers = ["X-Companion-Seq": "\(seq)", "Cache-Control": "no-store", "Vary": "Accept-Encoding"]
            if acceptsGzip(request), latestStateData.count >= 256, let gz = HTTPCompression.gzip(latestStateData), gz.count < latestStateData.count {
                headers["Content-Encoding"] = "gzip"
                sendRawResponse(connection: connection, status: 200, contentType: "application/json; charset=utf-8", body: gz, extraHeaders: headers)
            } else {
                sendRawResponse(connection: connection, status: 200, contentType: "application/json; charset=utf-8", body: latestStateData, extraHeaders: headers)
            }

        case ("GET", "/api/events"):
            guard requireAuth(request, on: connection) else { return }
            guard sseConnections.count < Self.maxSSEConnections else {
                sendJSON(connection: connection, status: 503, payload: ["error": "too_many_streams"]); return
            }
            openSSEStream(connection: connection)

        case ("POST", "/api/ask"):
            guard requireAuth(request, on: connection) else { return }
            guard let payload = try? JSONDecoder().decode(CompanionAskPayload.self, from: request.body) else {
                sendJSON(connection: connection, status: 400, payload: ["error": "invalid_json"]); return
            }
            let trimmed = payload.question.clean
            guard !trimmed.isEmpty, trimmed.count <= 4000 else {
                sendJSON(connection: connection, status: 400, payload: ["error": "invalid_question"]); return
            }
            let sanitized = CompanionAskPayload(question: trimmed, webSearch: payload.webSearch, ragSearch: payload.ragSearch)
            let cb = handlers.onAsk
            Task { [weak self] in
                let result = await cb(sanitized)
                self?.queue.async { self?.sendDispatchResult(result, on: connection) }
            }

        case ("POST", "/api/action"):
            guard requireAuth(request, on: connection) else { return }
            guard let payload = try? JSONDecoder().decode(CompanionActionPayload.self, from: request.body),
                let action = CompanionAction(rawValue: payload.action)
            else { sendJSON(connection: connection, status: 400, payload: ["error": "unknown_action"]); return }
            let cb = handlers.onAction
            Task { [weak self] in
                let result = await cb(action)
                self?.queue.async { self?.sendDispatchResult(result, on: connection) }
            }

        case ("POST", "/api/concepts/dismiss"):
            guard requireAuth(request, on: connection) else { return }
            guard let payload = try? JSONDecoder().decode(CompanionDismissPayload.self, from: request.body),
                let id = UUID(uuidString: payload.id)
            else { sendJSON(connection: connection, status: 400, payload: ["error": "invalid_id"]); return }
            let cb = handlers.onDismissConcept
            Task { await cb(id) }
            sendJSON(connection: connection, status: 200, payload: ["ok": true])

        case ("POST", "/api/screen/dismiss"):
            guard requireAuth(request, on: connection) else { return }
            let cb = handlers.onDismissScreenInsight
            Task { await cb() }
            sendJSON(connection: connection, status: 200, payload: ["ok": true])

        case (_, "/"), (_, "/health"), (_, "/api/auth"), (_, "/api/logout"), (_, "/api/state"),
            (_, "/api/events"), (_, "/api/ask"), (_, "/api/action"), (_, "/api/concepts/dismiss"),
            (_, "/api/screen/dismiss"):
            sendJSON(connection: connection, status: 405, payload: ["error": "method_not_allowed"])

        default:
            sendJSON(connection: connection, status: 404, payload: ["error": "not_found"])
        }
    }

    private func openSSEStream(connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        sseConnections[id] = connection
        var header = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\nCache-Control: no-store\r\nConnection: keep-alive\r\n"
        for (k, v) in Self.baseSecurityHeaders { header += "\(k): \(v)\r\n" }
        header += "\r\nid: \(seq)\nevent: state\ndata: "
        var initial = Data(header.utf8)
        initial.append(latestStateData)
        initial.append(Data("\n\n".utf8))
        connection.send(content: initial, completion: .contentProcessed { [weak self] error in
            if error != nil { self?.queue.async { self?.removeSSEConnection(id) } }
        })
        watchSSEDisconnect(connection: connection, id: id)
    }

    private func watchSSEDisconnect(connection: NWConnection, id: ObjectIdentifier) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, isComplete, error in
            guard let self else { return }
            if isComplete || error != nil { self.removeSSEConnection(id) }
            else if self.sseConnections[id] != nil { self.watchSSEDisconnect(connection: connection, id: id) }
        }
    }

    private func sendJSON(connection: NWConnection, status: Int, payload: JSON, extraHeaders: [String: String] = [:]) {
        let body = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data("{}".utf8)
        var headers = extraHeaders
        if headers["Cache-Control"] == nil { headers["Cache-Control"] = "no-store" }
        sendRawResponse(connection: connection, status: status, contentType: "application/json; charset=utf-8", body: body, extraHeaders: headers)
    }

    private func sendRawResponse(
        connection: NWConnection,
        status: Int,
        contentType: String,
        body: Data,
        extraHeaders: [String: String] = [:]
    ) {
        var header = "HTTP/1.1 \(status) \(Self.reasonPhrase(status))\r\n"
        if status != 304 {
            header += "Content-Type: \(contentType)\r\n"
            header += "Content-Length: \(body.count)\r\n"
        }
        for (k, v) in Self.baseSecurityHeaders { header += "\(k): \(v)\r\n" }
        header += "Connection: close\r\n"
        for (k, v) in extraHeaders.sorted(by: { $0.key < $1.key }) { header += "\(k): \(v)\r\n" }
        header += "\r\n"
        var response = Data(header.utf8)
        if status != 304 { response.append(body) }
        let id = ObjectIdentifier(connection)
        connection.send(content: response, completion: .contentProcessed { [weak self] _ in
            connection.cancel()
            self?.queue.async { self?.activeConnections.removeValue(forKey: id) }
        })
    }

    private static func reasonPhrase(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 202: return "Accepted"
        case 304: return "Not Modified"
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
