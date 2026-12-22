import JavaScriptCore
import Network
import XCTest

@testable import MeetingMe

/// The companion over real sockets, with the page's own JavaScript as the client.
final class CompanionTests: XCTestCase {
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var commands = [CompanionCommand]()
        func add(_ command: CompanionCommand) { lock.withLock { commands.append(command) } }
        var all: [CompanionCommand] { lock.withLock { commands } }
    }

    private func started(_ server: RemoteCompanionServer) async throws -> UInt16 {
        let port = try await server.start(bindLAN: false, port: 0)
        addTeardownBlock { server.stop() }
        return port
    }

    /// Sends one raw request and reads until the server closes.
    private func raw(_ port: UInt16, _ text: String) async throws -> String {
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        defer { connection.cancel() }
        connection.start(queue: .global())
        connection.send(content: Data(text.utf8), completion: .idempotent)
        var received = Data()
        while true {
            let (chunk, done): (Data?, Bool) = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { chunk, _, done, error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: (chunk, done)) }
                }
            }
            received += chunk ?? Data()
            if done { return String(decoding: received, as: UTF8.self) }
        }
    }

    private func request(
        _ port: UInt16, _ method: String, _ path: String, _ headers: [String: String] = [:], body: String = ""
    ) async throws -> String {
        let fields = ["Host": "127.0.0.1:\(port)", "Content-Length": "\(body.utf8.count)"].merging(headers) { $1 }
        return try await raw(
            port, "\(method) \(path) HTTP/1.1\r\n" + fields.map { "\($0): \($1)\r\n" }.joined() + "\r\n" + body)
    }

    func testAmbiguousOrForeignRequestsAreRefused() async throws {
        let server = RemoteCompanionServer()
        let port = try await started(server)
        let host = "Host: 127.0.0.1:\(port)\r\n"
        let big = String(repeating: "A", count: HTTPRequest.maxHeaderBytes)
        let cases: [(status: Int, request: String)] = [
            (200, "GET /health HTTP/1.1\r\n\(host)\r\n"),
            (200, "GET /health HTTP/1.1\r\nHost: localhost\r\n\r\n"),
            (400, "GET /health HTTP/1.1\r\n\(host)Transfer-Encoding: chunked\r\nTransfer-Encoding: \r\n\r\n"),
            (400, "GET /health HTTP/1.1\r\nHost : 127.0.0.1\r\n\r\n"),
            (400, "GET /health HTTP/1.1\r\n\(host)\(host)\r\n"),
            (400, "POST /api/auth HTTP/1.1\r\n\(host)Content-Length: -1\r\n\r\n"),
            (400, "POST /api/auth HTTP/1.1\r\n\(host)Content-Length: +2\r\n\r\n{}"),
            (400, "POST /api/auth HTTP/1.1\r\n\(host)Content-Length: 99999999999999999999\r\n\r\n"),
            (501, "POST /api/auth HTTP/1.1\r\n\(host)Transfer-Encoding: chunked\r\n\r\n"),
            (413, "POST /api/ask HTTP/1.1\r\n\(host)Content-Length: \(HTTPRequest.maxBodyBytes + 1)\r\n\r\n"),
            (431, "GET /health HTTP/1.1\r\n\(host)X-Big: \(big)\r\n\r\n"),
            (403, "GET /health HTTP/1.1\r\nHost: evil.example:\(port)\r\n\r\n"),
            (403, "GET /health HTTP/1.1\r\nHost: :\(port)\r\n\r\n"),
            (403, "GET /health HTTP/1.1\r\n\r\n"),
            (403, "POST /api/auth HTTP/1.1\r\n\(host)Origin: https://127.0.0.1:\(port)\r\n\r\n"),
            (403, "POST /api/auth HTTP/1.1\r\n\(host)Origin: http://127.0.0.1:1\r\n\r\n"),
            (403, "POST /api/auth HTTP/1.1\r\n\(host)Origin: null\r\n\r\n"),
            (404, "GET /nope HTTP/1.1\r\n\(host)\r\n"),
            (405, "POST /api/state HTTP/1.1\r\n\(host)\r\n"),
        ]
        for (status, request) in cases {
            let answer = try await raw(port, request)
            XCTAssertTrue(answer.hasPrefix("HTTP/1.1 \(status) "), "\(request.prefix(120)) -> \(answer.prefix(80))")
        }
    }

    func testOnlyTheTokenOpensTheSession() async throws {
        let server = RemoteCompanionServer(
            initialState: CompanionState(transcript: [.init(time: 3, speaker: "S", text: "PRIVATE LINE")]))
        let port = try await started(server)
        let token = server.authToken
        XCTAssertEqual(token.count, 64)

        let shell = try await request(port, "GET", "/")
        XCTAssertFalse(shell.contains(token) || shell.contains("PRIVATE LINE"))
        for header in ["Content-Security-Policy: default-src 'none'", "X-Frame-Options: DENY", "nosniff"] {
            XCTAssertTrue(shell.contains(header), header)
        }
        let etag = try XCTUnwrap(shell.firstMatch(of: #/ETag: (.*)\r\n/#)?.1)
        let current = try await request(port, "GET", "/", ["If-None-Match": String(etag)])
        XCTAssertTrue(current.hasPrefix("HTTP/1.1 304 ") && current.hasSuffix("\r\n\r\n"))
        let compressed = try await request(port, "GET", "/", ["If-None-Match": String(etag), "Accept-Encoding": "gzip"])
        XCTAssertTrue(compressed.hasPrefix("HTTP/1.1 200 "), "A plain copy must not validate the gzip representation")

        for path in ["/api/state", "/api/state?token=\(token)", "/api/events"] {
            for headers in [[:], ["Authorization": "Bearer nope"], ["Cookie": "mm_session=nope"]] {
                let answer = try await request(port, "GET", path, headers)
                XCTAssertTrue(answer.hasPrefix("HTTP/1.1 401 "), path)
                XCTAssertFalse(answer.contains("PRIVATE LINE"))
            }
        }
        let refused = try await request(port, "POST", "/api/auth", body: #"{"token":"nope"}"#)
        XCTAssertTrue(refused.hasPrefix("HTTP/1.1 401 ") && !refused.contains("Set-Cookie"))
        let signedIn = try await request(port, "POST", "/api/auth", body: #"{"token":"\#(token)"}"#)
        let cookie = try XCTUnwrap(signedIn.firstMatch(of: #/Set-Cookie: (\S+); HttpOnly; SameSite=Strict/#)?.1)
        for headers in [["Cookie": "a=b; \(cookie)"], ["Authorization": "Bearer \(token)"]] {
            let state = try await request(port, "GET", "/api/state", headers)
            XCTAssertTrue(state.hasPrefix("HTTP/1.1 200 ") && state.contains("PRIVATE LINE"))
        }
        let signedOut = try await request(port, "POST", "/api/logout")
        XCTAssertTrue(signedOut.contains("mm_session=; Max-Age=0"))
    }

    func testCommandsReachTheAppOnceAndRefusalsReachTheBrowser() async throws {
        let recorder = Recorder(), id = UUID()
        let server = RemoteCompanionServer { command in
            recorder.add(command)
            return command == .action(.recap) ? .conflict("busy") : .accepted
        }
        let port = try await started(server)
        let auth = ["Authorization": "Bearer \(server.authToken)"]
        let long = String(repeating: "a", count: 4_001)
        let target = CompanionState.ResearchTarget(id: id, name: "OpenAI · m")
        let shown = #""target":{"id":"\#(id)","name":"OpenAI · m"}"#
        let cases: [(status: Int, path: String, body: String, command: CompanionCommand?)] = [
            (202, "/api/ask", #"{"question":" Paxos? ","webSearch":true}"#, .ask(.init(question: "Paxos?", webSearch: true))),
            (400, "/api/ask", #"{"question":"   "}"#, nil),
            (400, "/api/ask", #"{"question":"\#(long)"}"#, nil),
            (400, "/api/ask", "{bad json", nil),
            (202, "/api/research", #"{"query":" QUIC loss recovery ",\#(shown)}"#, .research("QUIC loss recovery", target)),
            (400, "/api/research", #"{"query":"QUIC loss recovery"}"#, nil),
            (400, "/api/research", #"{"query":"   ",\#(shown)}"#, nil),
            (400, "/api/research", #"{"query":"\#(long.prefix(161))",\#(shown)}"#, nil),
            (202, "/api/action", #"{"action":"toggleScreenWatch"}"#, .action(.toggleScreenWatch)),
            (409, "/api/action", #"{"action":"recap"}"#, .action(.recap)),
            (400, "/api/action", #"{"action":"execShell"}"#, nil),
            (202, "/api/concepts/dismiss", #"{"id":"\#(id)"}"#, .dismissConcept(id)),
            (400, "/api/concepts/dismiss", #"{"id":"not-a-uuid"}"#, nil),
            (202, "/api/screen/dismiss", "", .dismissScreenInsight),
        ]
        for item in cases {
            let anonymous = try await request(port, "POST", item.path, body: item.body)
            XCTAssertTrue(anonymous.hasPrefix("HTTP/1.1 401 "), item.path)
            let answer = try await request(port, "POST", item.path, auth, body: item.body)
            XCTAssertTrue(answer.hasPrefix("HTTP/1.1 \(item.status) "), "\(item.body.prefix(60)) -> \(answer.prefix(60))")
        }
        XCTAssertEqual(recorder.all, cases.compactMap(\.command))
    }

    @MainActor func testActionsThatNeedAMeetingAreRefusedWithoutOne() {
        let session = Session()
        let needsMeeting: [CompanionAction] = [
            .explainConcept, .webResearch, .explainSlide, .recap, .summary, .toggleWeb, .toggleRAG, .toggleConceptWatch,
            .toggleScreenWatch, .analyzeScreenNow,
        ]
        for action in CompanionAction.allCases {
            XCTAssertEqual(
                session.perform(.action(action)), needsMeeting.contains(action) ? .conflict("not_recording") : .accepted,
                action.rawValue)
        }
        XCTAssertEqual(session.perform(.ask(.init(question: "?"))), .conflict("not_recording"))
        XCTAssertEqual(session.perform(.research("QUIC", .init(id: UUID(), name: "m"))), .conflict("not_recording"))
    }

    // MARK: - Event stream

    /// The page's own `applyDelta`.
    private func page() throws -> JSContext {
        let start = try XCTUnwrap(RemoteCompanionUI.html.range(of: "function applyDelta"))
        let end = try XCTUnwrap(RemoteCompanionUI.html.range(of: "\n}", range: start.upperBound..<RemoteCompanionUI.html.endIndex))
        let context = try XCTUnwrap(JSContext())
        context.exceptionHandler = { _, error in XCTFail(error?.toString() ?? "JavaScript error") }
        context.evaluateScript(String(RemoteCompanionUI.html[start.lowerBound..<end.upperBound]))
        context.evaluateScript(
            "let state;function receive(name,data){const d=JSON.parse(data);state=name==='state'?d:applyDelta(state,d);return JSON.stringify(state)}")
        return context
    }

    private func randomChange(_ state: inout CompanionState, _ step: Int, _ rng: inout SeededRNG) {
        let text = ["é", "e\u{301}", "\u{301}", "👩‍👩‍👧", " a", "\n\n", "\"\\", "\u{2028}"][rng.int(in: 0..<8)]
        switch rng.int(in: 0..<13) {
        case 0, 1: state.streamingAnswer += text
        case 2: state.streamingAnswer = ""; state.replies = (state.replies + [.init(question: "q\(step)", answer: text, model: "m")]).suffix(4)
        case 3: state.transcript = (state.transcript + [.init(time: step, speaker: "S", text: text)]).suffix(6)
        case 4 where !state.transcript.isEmpty:
            let last = state.transcript.removeLast()
            state.transcript.append(.init(time: last.time, speaker: last.speaker, text: last.text + text))
        case 5: state.screenInsight = rng.bool() ? .init(headline: text, bullets: [text], suggestedQuestion: "", researchQuery: text) : nil
        case 6: state.concepts = rng.bool() ? [] : [.init(id: UUID(), term: text, summary: "", whyItMatters: "", researchQuery: "")] + state.concepts.prefix(3)
        case 7: state.transcript.shuffle(using: &rng)
        case 8: state.slideTimeline = (state.slideTimeline + [.init(time: step, title: text, ocr: text)]).suffix(3)
        case 9, 10:
            let texts: [WritableKeyPath<CompanionState, String>] = [
                \.progress, \.streamingQuestion, \.streamingModel, \.screenWatchPhase, \.screenWatchProfile,
            ]
            state[keyPath: texts[rng.int(in: 0..<texts.count)]] = text
        case 11: state.research = rng.bool() ? .init(query: text, status: .searching) : nil
            state.researchTarget = rng.bool() ? .init(id: UUID(), name: text) : nil
        default:
            let flags: [WritableKeyPath<CompanionState, Bool>] = [
                \.recording, \.zeroFocus, \.overlayHidden, \.webSearch, \.ragSearch, \.conceptWatch, \.busy, \.screenWatchActive,
            ]
            state[keyPath: flags[rng.int(in: 0..<flags.count)]].toggle()
        }
    }

    func testDeltasRebuildEveryState() throws {
        var rng = SeededRNG(seed: 707), state = CompanionState()
        let page = try page(), encoder = JSONEncoder()
        func receive(_ name: String, _ value: some Encodable) throws -> CompanionState {
            let json = String(decoding: try encoder.encode(value), as: UTF8.self)
            let result = try XCTUnwrap(page.objectForKeyedSubscript("receive").call(withArguments: [name, json])?.toString())
            return try JSONDecoder().decode(CompanionState.self, from: Data(result.utf8))
        }
        XCTAssertEqual(try receive("state", state), state)
        let first = Mirror(reflecting: state).children.map { "\($0.value)" }
        var unchanged = Set(first.indices)
        for step in 0..<1_000 {
            let old = state
            for _ in 0...rng.int(in: 0..<3) { randomChange(&state, step, &rng) }
            let shown = try receive("delta", CompanionState.Delta(old: old, new: state))
            // Swift strings compare by canonical equivalence, so compare the text a browser would draw byte by byte.
            XCTAssertEqual(Array(shown.streamingAnswer.utf8), Array(state.streamingAnswer.utf8), "step \(step)")
            XCTAssertEqual(shown, state, "step \(step)")
            for (index, field) in Mirror(reflecting: state).children.enumerated()
            where unchanged.contains(index) && "\(field.value)" != first[index] { unchanged.remove(index) }
        }
        XCTAssertEqual(unchanged, [], "A new field needs a case in randomChange")
    }

    func testEveryBrowserConvergesOnTheLastStateOverTheCompressedStream() async throws {
        let server = RemoteCompanionServer()
        let port = try await started(server)
        var url = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/events")!)
        url.setValue("Bearer \(server.authToken)", forHTTPHeaderField: "Authorization")
        let (bytes, response) = try await URLSession.shared.bytes(for: url)
        XCTAssertEqual((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Encoding"), "gzip")

        var rng = SeededRNG(seed: 808), state = CompanionState()
        for step in 0..<400 { randomChange(&state, step, &rng); server.broadcast(state) }
        state.progress = "last"
        server.broadcast(state)

        let page = try page()
        var name = "", frames = 0, line = "", buffer = [UInt8]()
        // Not `bytes.lines`: it also splits at U+2028, which an event stream does not.
        for try await byte in bytes {
            guard byte == 0x0A else { buffer.append(byte); continue }
            line = String(decoding: buffer, as: UTF8.self)
            buffer = []
            if line.hasPrefix("event: ") { name = String(line.dropFirst(7)) }
            guard line.hasPrefix("data: ") else { continue }
            frames += 1
            let result = page.objectForKeyedSubscript("receive").call(withArguments: [name, String(line.dropFirst(6))])
            let shown = try JSONDecoder().decode(CompanionState.self, from: Data(XCTUnwrap(result?.toString()).utf8))
            guard shown.progress == "last" else { continue }
            XCTAssertEqual(shown, state)
            break
        }
        XCTAssertLessThan(frames, 402, "Updates made while a frame was in flight must merge")
    }

    func testStreamSlotsAreLimitedAndFreedOnDisconnect() async throws {
        let server = RemoteCompanionServer()
        let port = try await started(server)
        let request = "GET /api/events HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer \(server.authToken)\r\n\r\n"
        func open() async throws -> (NWConnection, String) {
            let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            connection.start(queue: .global())
            connection.send(content: Data(request.utf8), completion: .idempotent)
            let head: String = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: 12, maximumLength: 4_096) { data, _, _, error in
                    if let error { continuation.resume(throwing: error) } else {
                        continuation.resume(returning: String(decoding: data ?? Data(), as: UTF8.self))
                    }
                }
            }
            return (connection, head)
        }
        var streams = [NWConnection]()
        for _ in 0..<RemoteCompanionServer.maxStreams {
            let (connection, head) = try await open()
            XCTAssertTrue(head.hasPrefix("HTTP/1.1 200 "))
            streams.append(connection)
        }
        let (extra, refused) = try await open()
        XCTAssertTrue(refused.hasPrefix("HTTP/1.1 503 "), refused)
        extra.cancel()
        streams.removeFirst().cancel()
        var reopened = false
        for _ in 0..<100 where !reopened {
            let (connection, head) = try await open()
            streams.append(connection)
            reopened = head.hasPrefix("HTTP/1.1 200 ")
            if !reopened { try await Task.sleep(for: .milliseconds(10)) }
        }
        XCTAssertTrue(reopened, "A closed page must free its slot")
        streams.forEach { $0.cancel() }
    }

    func testStoppingRevokesTheTokenAndRestartingIssuesAnother() async throws {
        let server = RemoteCompanionServer()
        _ = try await started(server)
        let first = server.authToken
        server.stop()
        XCTAssertFalse(server.isRunning)
        XCTAssertEqual(server.authToken, "")
        let port = try await started(server)
        XCTAssertNotEqual(server.authToken, first)
        let answer = try await request(port, "GET", "/api/state", ["Authorization": "Bearer \(first)"])
        XCTAssertTrue(answer.hasPrefix("HTTP/1.1 401 "))
    }

    func testCancelledStartLeavesNothingListening() async throws {
        var rng = SeededRNG(seed: 909), cancelled = 0
        let server = RemoteCompanionServer()
        let port = try await started(server)
        let url = URL(string: "http://127.0.0.1:\(port)/health")!
        for round in 0..<60 {
            server.stop()
            let start = Task { try await server.start(bindLAN: false, port: port) }
            try await Task.sleep(for: .microseconds(rng.int(in: 0..<1_500)))
            start.cancel()
            guard (try? await start.value) == nil else { continue }
            cancelled += 1
            XCTAssertFalse(server.isRunning, "round \(round)")
            var answers = true
            for _ in 0..<100 where answers {
                answers = (try? await URLSession.shared.data(from: url)) != nil
                if answers { try await Task.sleep(for: .milliseconds(10)) }
            }
            XCTAssertFalse(answers, "round \(round)")
        }
        XCTAssertGreaterThan(cancelled, 0)
    }

    /// `start` retries while its port is taken. Stopping or restarting meanwhile must end that attempt for good.
    func testStopAndRestartEndAStartThatIsStillRetrying() async throws {
        for restarts in [false, true] {
            let holder = RemoteCompanionServer(), server = RemoteCompanionServer()
            let port = try await started(holder)
            let retrying = Task { try await server.start(bindLAN: false, port: port) }
            try await Task.sleep(for: .milliseconds(150))
            server.stop()
            let token = restarts ? try await { _ = try await server.start(bindLAN: false, port: 0); return server.authToken }() : ""
            holder.stop()
            let late = try? await retrying.value
            XCTAssertNil(late, "restarts: \(restarts)")
            XCTAssertEqual(server.isRunning, restarts)
            XCTAssertEqual(server.authToken, token)
            server.stop()
        }
    }

    // MARK: - Headers

    func testContentNegotiationHeaders() {
        for (header, accepts) in [
            ("gzip, deflate, br", true), ("x-gzip", true), ("br, gzip;q=0.5", true), ("gzip;q=0", false),
            ("gzip;q=0.000", false), ("br, deflate", false),
        ] { XCTAssertEqual(HTTPRequest.acceptsGzip(header), accepts, header) }
        XCTAssertFalse(HTTPRequest.acceptsGzip(nil))
        for (header, matches) in [
            ("\"a\"", true), ("W/\"a\"", true), ("\"b\", W/\"a\"", true), ("*", true), ("\"b\"", false),
        ] { XCTAssertEqual(HTTPRequest.matchesETag(header, current: "\"a\""), matches, header) }
        XCTAssertFalse(HTTPRequest.matchesETag(nil, current: "\"a\""))
    }

    func testTokenComparisonCoversLengthAndEveryByte() {
        XCTAssertTrue(RemoteCompanionServer.timingSafeEqual("abcdef", "abcdef"))
        for other in ["abcdeg", "bbcdef", "abcde", "abcdefg", "", "abcdef\0"] {
            XCTAssertFalse(RemoteCompanionServer.timingSafeEqual("abcdef", other), other)
        }
    }
}
