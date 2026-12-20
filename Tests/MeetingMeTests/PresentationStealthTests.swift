import AppKit
import Carbon.HIToolbox
import Foundation
import Network
import SwiftUI
import XCTest

@testable import MeetingMe

final class PresentationStealthTests: XCTestCase {
    // MARK: - R1: Localization & Presentation Actions

    func testPortugueseSystemResolutionAndDefaults() throws {
        XCTAssertEqual(AppLanguage.resolveSystem(preferredLanguages: ["pt-BR", "en-US"]), .ptBR)
        XCTAssertEqual(AppLanguage.resolveSystem(preferredLanguages: ["pt-PT"]), .ptBR)
        XCTAssertEqual(AppLanguage.ptBR.localeIdentifier, "pt-BR")
        XCTAssertEqual(AppLanguage.ptBR.nativeName, "Português (Brasil)")
        XCTAssertTrue(L10n.isSwitchMessage("Trocado para tradução offline"))
        XCTAssertTrue(L10n.isSwitchMessage("Alternado para Apple Speech"))
        XCTAssertTrue(L10n.isSwitchMessage("Mudou para Gemini"))

        let m = Meeting(title: "Arquitetura", context: "Apresentação técnica")
        let lines = [Line(time: 15, speaker: Mode.both.speaker(.system, in: .ptBR), text: "Estamos usando Raft para consenso.")]
        var s = Settings()
        s.uiLanguage = .ptBR

        for action in [Action.explainConcept, .webResearch, .explainSlide] {
            let prompt = try Prompt(action, settings: s, meeting: m, lines: lines, history: [], question: "")
            XCTAssertTrue(prompt.system.contains("Português (Brasil)"), action.rawValue)
            XCTAssertTrue(prompt.user.contains("Português (Brasil)"), action.rawValue)
            XCTAssertFalse(prompt.user.contains(ReplyLanguages.token), action.rawValue)
            let data = try JSONSerialization.jsonObject(with: Data(prompt.user.utf8)) as? [String: Any]
            XCTAssertNotNil(data?["transcricao_completa"] as? [String], action.rawValue)
            for lang in [AppLanguage.zh, .en, .fr, .es, .ptBR] {
                XCTAssertFalse(action.title(in: lang).isEmpty)
                XCTAssertFalse(action.instruction(in: lang).isEmpty)
            }
        }

        s.uiLanguage = .en
        let enPrompt = try Prompt(.explainConcept, settings: s, meeting: m, lines: lines, history: [], question: "")
        XCTAssertTrue(enPrompt.system.lowercased().contains("english"))
        XCTAssertTrue(enPrompt.user.contains("Explain Concept"))
    }

    func testSettingsDecodesFromEmptyLegacyJSONAndLegacyIcons() throws {
        let decoded = try JSONDecoder().decode(Settings.self, from: Data("{}".utf8))
        XCTAssertTrue(decoded.zeroFocus)
        XCTAssertTrue(decoded.hideDockIcon)
        XCTAssertFalse(decoded.autoCheckUpdates)
        XCTAssertFalse(decoded.conceptWatch.enabled)
        XCTAssertEqual(decoded.conceptWatch.cooldownSeconds, 25)
        XCTAssertEqual(decoded.conceptWatch.minNewChars, 80)
        XCTAssertEqual(decoded.conceptWatch.maxCards, 5)
        XCTAssertFalse(decoded.remoteCompanionEnabled)
        XCTAssertFalse(decoded.remoteCompanionBindLAN)
        XCTAssertEqual(decoded.remoteCompanionPort, 17890)

        let legacyPayload = #"{"stealthIcon":"活动监视器","normalIcon":"访达"}"#
        let legacyDecoded = try JSONDecoder().decode(Settings.self, from: Data(legacyPayload.utf8))
        XCTAssertEqual(legacyDecoded.stealthIcon, .activity)
        XCTAssertEqual(legacyDecoded.normalIcon, .finder)
        XCTAssertEqual(legacyDecoded.stealthIcon.title(in: .ptBR), "Launch")
        XCTAssertEqual(legacyDecoded.normalIcon.title(in: .ptBR), "Launch")
    }

    @MainActor func testUpdaterTargetsForkAndV230() {
        XCTAssertEqual(AppUpdater.repo, "mneves75/Meeting-Me")
        XCTAssertEqual(AppUpdater.compareVersions("2.3.0", "2.2.1"), .orderedDescending)
    }

    // MARK: - R2: Zero-Focus NSPanel & Shortcut Non-Collision

    @MainActor func testFloatingPanelZeroFocusAndFirstMouse() {
        let panel = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 180),
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.allowsKeyFocus = false
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)

        panel.allowsKeyFocus = true
        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)

        let host = FirstMouseHostingView(rootView: Text("Test"))
        XCTAssertTrue(host.acceptsFirstMouse(for: nil))
    }

    func testZeroFocusShortcutDoesNotCollideWithActions() {
        let s = Settings()
        let zeroFocusKey = Shortcut.binding(6, s)
        XCTAssertTrue(zeroFocusKey.enabled)
        XCTAssertEqual(zeroFocusKey.key, kVK_ANSI_F)
        XCTAssertNil(Shortcut.duplicate(zeroFocusKey, for: 6, in: s))

        let slideIndex = Shortcut.actions.firstIndex(of: .explainSlide)
        XCTAssertNotNil(slideIndex)
        if let idx = slideIndex {
            let slideKey = Shortcut.binding(10 + idx, s)
            XCTAssertTrue(slideKey.enabled)
            XCTAssertNil(Shortcut.duplicate(slideKey, for: 10 + idx, in: s))
        }
    }

    // MARK: - R3: Proactive Concept Watch Gate

    func testConceptWatchGateThresholdsParsingDedupDismissAndEviction() {
        var gate = ConceptWatchGate()
        let config = ConceptWatchConfig(enabled: true, cooldownSeconds: 25, minNewChars: 40, maxCards: 2)
        let longText = "Estamos discutindo consistência eventual usando CRDTs em bancos distribuídos."

        var disabled = config
        disabled.enabled = false
        XCTAssertFalse(gate.shouldEvaluate(newText: longText, now: 100, isBusy: false, config: disabled))
        XCTAssertFalse(gate.shouldEvaluate(newText: longText, now: 100, isBusy: true, config: config))
        XCTAssertFalse(gate.shouldEvaluate(newText: "curto", now: 100, isBusy: false, config: config))
        XCTAssertTrue(gate.shouldEvaluate(newText: longText, now: 100, isBusy: false, config: config))

        gate.markEvaluated(at: 100)
        XCTAssertFalse(gate.shouldEvaluate(newText: longText, now: 120, isBusy: false, config: config))
        XCTAssertTrue(gate.shouldEvaluate(newText: longText, now: 125, isBusy: false, config: config))

        // Raw JSON and fenced JSON parsing
        let raw = #"{"shouldSurface":true,"term":"Atenção","summary":"Mecanismo de ponderação contextual.","whyItMatters":"Base dos transformers.","searchQuery":"attention mechanism transformer"}"#
        let parsedRaw = ConceptWatchGate.parseCandidate(from: raw)
        XCTAssertNotNil(parsedRaw)
        XCTAssertEqual(parsedRaw?.term, "Atenção")

        let fenced = """
            ```json
            {"shouldSurface": true, "term": "CRDT", "summary": "Estrutura de dados replicada sem conflitos.", "whyItMatters": "Sync offline.", "searchQuery": "CRDT distributed systems"}
            ```
            """
        XCTAssertEqual(ConceptWatchGate.parseCandidate(from: fenced)?.term, "CRDT")

        // Rejected payloads
        XCTAssertNil(ConceptWatchGate.parseCandidate(from: #"{"shouldSurface":false,"term":"X","summary":"Y"}"#))
        XCTAssertNil(ConceptWatchGate.parseCandidate(from: #"{"shouldSurface":true,"term":"","summary":"Y"}"#))
        XCTAssertNil(ConceptWatchGate.parseCandidate(from: #"{"shouldSurface":true,"term":"X","summary":"   "}"#))
        XCTAssertNil(ConceptWatchGate.parseCandidate(from: "not json at all {{{"))

        // Deduplication (case + diacritics)
        let first = gate.accept(parsedRaw!, model: "test", now: 130, config: config)
        XCTAssertNotNil(first)
        let dup = ConceptCandidate(shouldSurface: true, term: "atencao", summary: "Dup summary")
        XCTAssertNil(gate.accept(dup, model: "test", now: 160, config: config))

        // Dismiss prevents re-surface
        gate.dismiss(id: first!.id)
        XCTAssertTrue(gate.cards.isEmpty)
        XCTAssertNil(gate.accept(parsedRaw!, model: "test", now: 200, config: config))

        // Max card eviction drops oldest
        let c1 = gate.accept(ConceptCandidate(shouldSurface: true, term: "Term1", summary: "S1"), model: "m", now: 210, config: config)
        let c2 = gate.accept(ConceptCandidate(shouldSurface: true, term: "Term2", summary: "S2"), model: "m", now: 240, config: config)
        let c3 = gate.accept(ConceptCandidate(shouldSurface: true, term: "Term3", summary: "S3"), model: "m", now: 270, config: config)
        XCTAssertNotNil(c1); XCTAssertNotNil(c2); XCTAssertNotNil(c3)
        XCTAssertEqual(gate.cards.map(\.term), ["Term3", "Term2"])

        // Direct accept() applies same length caps as parseCandidate()
        let longTerm = String(repeating: "A", count: 120)
        let longSummary = String(repeating: "B", count: 350)
        let capped = gate.accept(
            ConceptCandidate(shouldSurface: true, term: longTerm, summary: longSummary),
            model: "m", now: 310, config: config
        )
        XCTAssertEqual(capped?.term.count, 80)
        XCTAssertEqual(capped?.summary.count, 280)
    }

    // MARK: - R4: RemoteCompanionServer Integration Tests

    func testTimingSafeEqual() {
        XCTAssertTrue(RemoteCompanionServer.timingSafeEqual("abcdef", "abcdef"))
        XCTAssertFalse(RemoteCompanionServer.timingSafeEqual("abcdef", "abcdeg"))
        XCTAssertFalse(RemoteCompanionServer.timingSafeEqual("short", "muchlonger"))
    }

    func testCompanionServerAuthCookiesValidationLimitsAndSSE() async throws {
        let askReceived = expectation(description: "askReceived")
        let actionReceived = expectation(description: "actionReceived")
        final class Recorder: @unchecked Sendable {
            var lastAsk: CompanionAskPayload?
            var lastAction: CompanionAction?
        }
        let recorder = Recorder()

        let initial = CompanionState(
            recording: true,
            stealth: true,
            zeroFocus: true,
            overlayHidden: false,
            transcript: [CompanionLineDTO(id: "1", time: 3, speaker: "Speaker", text: "SECRET_TRANSCRIPT_TEXT", partial: false)]
        )
        let server = RemoteCompanionServer(
            initialState: initial,
            handlers: CompanionHandlers(
                onAsk: { payload in
                    recorder.lastAsk = payload
                    askReceived.fulfill()
                    return .accepted
                },
                onAction: { action in
                    recorder.lastAction = action
                    actionReceived.fulfill()
                    return .accepted
                },
                onDismissConcept: { _ in }
            )
        )

        let port = try await server.start(bindLAN: false, port: 0)
        defer { server.stop() }
        let token = server.authToken
        XCTAssertEqual(token.count, 64)

        let base = URL(string: "http://127.0.0.1:\(port)")!
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.httpCookieAcceptPolicy = .never
        sessionConfig.httpShouldSetCookies = false
        let client = URLSession(configuration: sessionConfig)

        // 1. GET / is unauthenticated shell with security headers and zero session data/token
        let (shellData, shellRespAny) = try await client.data(from: base.appendingPathComponent("/"))
        let shellResp = try XCTUnwrap(shellRespAny as? HTTPURLResponse)
        XCTAssertEqual(shellResp.statusCode, 200)
        XCTAssertTrue((shellResp.value(forHTTPHeaderField: "Content-Type") ?? "").contains("text/html"))
        XCTAssertEqual(shellResp.value(forHTTPHeaderField: "X-Frame-Options"), "DENY")
        XCTAssertEqual(shellResp.value(forHTTPHeaderField: "Cache-Control"), "no-cache")
        let etag = try XCTUnwrap(shellResp.value(forHTTPHeaderField: "ETag"))
        XCTAssertEqual(shellResp.value(forHTTPHeaderField: "X-Content-Type-Options"), "nosniff")
        XCTAssertNotNil(shellResp.value(forHTTPHeaderField: "Content-Security-Policy"))
        var revalReq = URLRequest(url: base.appendingPathComponent("/"))
        revalReq.setValue(etag, forHTTPHeaderField: "If-None-Match")
        let (revalData, revalResp) = try await client.data(for: revalReq)
        XCTAssertEqual((revalResp as? HTTPURLResponse)?.statusCode, 304)
        XCTAssertTrue(revalData.isEmpty)
        let shellText = String(decoding: shellData, as: UTF8.self)
        XCTAssertFalse(shellText.contains(token))
        XCTAssertFalse(shellText.contains("SECRET_TRANSCRIPT_TEXT"))

        // 2. GET /api/state without auth, wrong bearer, and query-param token all return 401
        let (_, unauthResp) = try await client.data(from: base.appendingPathComponent("/api/state"))
        XCTAssertEqual((unauthResp as? HTTPURLResponse)?.statusCode, 401)

        var badBearer = URLRequest(url: base.appendingPathComponent("/api/state"))
        badBearer.setValue("Bearer wrong-token", forHTTPHeaderField: "Authorization")
        let (_, badBearerResp) = try await client.data(for: badBearer)
        XCTAssertEqual((badBearerResp as? HTTPURLResponse)?.statusCode, 401)

        var queryTokComps = URLComponents(url: base.appendingPathComponent("/api/state"), resolvingAgainstBaseURL: false)!
        queryTokComps.queryItems = [URLQueryItem(name: "token", value: token)]
        let (_, queryResp) = try await client.data(from: queryTokComps.url!)
        XCTAssertEqual((queryResp as? HTTPURLResponse)?.statusCode, 401)

        // 3. Valid Bearer returns 200 with state JSON
        var goodBearer = URLRequest(url: base.appendingPathComponent("/api/state"))
        goodBearer.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (stateData, stateResp) = try await client.data(for: goodBearer)
        XCTAssertEqual((stateResp as? HTTPURLResponse)?.statusCode, 200)
        let decodedState = try JSONDecoder().decode(CompanionState.self, from: stateData)
        XCTAssertEqual(decodedState.transcript.first?.text, "SECRET_TRANSCRIPT_TEXT")

        // 4. POST /api/auth rejects invalid token, sets HttpOnly SameSite=Strict cookie on valid token
        var badAuth = URLRequest(url: base.appendingPathComponent("/api/auth"))
        badAuth.httpMethod = "POST"
        badAuth.setValue("application/json", forHTTPHeaderField: "Content-Type")
        badAuth.httpBody = Data(#"{"token":"nope"}"#.utf8)
        let (_, badAuthResp) = try await client.data(for: badAuth)
        XCTAssertEqual((badAuthResp as? HTTPURLResponse)?.statusCode, 401)

        var csrfAuth = URLRequest(url: base.appendingPathComponent("/api/auth"))
        csrfAuth.httpMethod = "POST"
        csrfAuth.setValue("application/json", forHTTPHeaderField: "Content-Type")
        csrfAuth.setValue("https://evil.example", forHTTPHeaderField: "Origin")
        csrfAuth.httpBody = try JSONSerialization.data(withJSONObject: ["token": token])
        let (_, csrfResp) = try await client.data(for: csrfAuth)
        XCTAssertEqual((csrfResp as? HTTPURLResponse)?.statusCode, 403)

        var goodAuth = URLRequest(url: base.appendingPathComponent("/api/auth"))
        goodAuth.httpMethod = "POST"
        goodAuth.setValue("application/json", forHTTPHeaderField: "Content-Type")
        goodAuth.httpBody = try JSONSerialization.data(withJSONObject: ["token": token])
        let (_, goodAuthRespAny) = try await client.data(for: goodAuth)
        let goodAuthResp = try XCTUnwrap(goodAuthRespAny as? HTTPURLResponse)
        XCTAssertEqual(goodAuthResp.statusCode, 200)
        let setCookie = try XCTUnwrap(goodAuthResp.value(forHTTPHeaderField: "Set-Cookie"))
        XCTAssertTrue(setCookie.contains("HttpOnly"))
        XCTAssertTrue(setCookie.contains("SameSite=Strict"))
        let cookiePair = String(setCookie.split(separator: ";").first ?? "")

        var cookieState = URLRequest(url: base.appendingPathComponent("/api/state"))
        cookieState.setValue(cookiePair, forHTTPHeaderField: "Cookie")
        let (_, cookieStateResp) = try await client.data(for: cookieState)
        XCTAssertEqual((cookieStateResp as? HTTPURLResponse)?.statusCode, 200)

        // 5. POST /api/ask valid, empty (400), malformed (400), oversized (413)
        var emptyAsk = URLRequest(url: base.appendingPathComponent("/api/ask"))
        emptyAsk.httpMethod = "POST"
        emptyAsk.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        emptyAsk.httpBody = Data(#"{"question":"   "}"#.utf8)
        let (_, emptyResp) = try await client.data(for: emptyAsk)
        XCTAssertEqual((emptyResp as? HTTPURLResponse)?.statusCode, 400)

        var badJSONAsk = URLRequest(url: base.appendingPathComponent("/api/ask"))
        badJSONAsk.httpMethod = "POST"
        badJSONAsk.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        badJSONAsk.httpBody = Data("{bad json".utf8)
        let (_, badJSONResp) = try await client.data(for: badJSONAsk)
        XCTAssertEqual((badJSONResp as? HTTPURLResponse)?.statusCode, 400)

        var hugeAsk = URLRequest(url: base.appendingPathComponent("/api/ask"))
        hugeAsk.httpMethod = "POST"
        hugeAsk.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        hugeAsk.httpBody = Data(repeating: 0x61, count: RemoteCompanionServer.maxBodyBytes + 10)
        let (_, hugeResp) = try await client.data(for: hugeAsk)
        XCTAssertEqual((hugeResp as? HTTPURLResponse)?.statusCode, 413)

        var validAsk = URLRequest(url: base.appendingPathComponent("/api/ask"))
        validAsk.httpMethod = "POST"
        validAsk.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        validAsk.httpBody = Data(#"{"question":"Explique Paxos","webSearch":true}"#.utf8)
        let (_, validAskResp) = try await client.data(for: validAsk)
        XCTAssertEqual((validAskResp as? HTTPURLResponse)?.statusCode, 202)
        await fulfillment(of: [askReceived], timeout: 2)
        XCTAssertEqual(recorder.lastAsk?.question, "Explique Paxos")
        XCTAssertEqual(recorder.lastAsk?.webSearch, true)

        // 6. POST /api/action valid and unknown (400)
        var badAction = URLRequest(url: base.appendingPathComponent("/api/action"))
        badAction.httpMethod = "POST"
        badAction.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        badAction.httpBody = Data(#"{"action":"execShell"}"#.utf8)
        let (_, badActionResp) = try await client.data(for: badAction)
        XCTAssertEqual((badActionResp as? HTTPURLResponse)?.statusCode, 400)

        var goodAction = URLRequest(url: base.appendingPathComponent("/api/action"))
        goodAction.httpMethod = "POST"
        goodAction.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        goodAction.httpBody = Data(#"{"action":"explainConcept"}"#.utf8)
        let (_, goodActionResp) = try await client.data(for: goodAction)
        XCTAssertEqual((goodActionResp as? HTTPURLResponse)?.statusCode, 202)
        await fulfillment(of: [actionReceived], timeout: 2)
        XCTAssertEqual(recorder.lastAction, .explainConcept)

        // 7. SSE streams initial state and broadcasted update
        var sseReq = URLRequest(url: base.appendingPathComponent("/api/events"))
        sseReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (bytes, sseResp) = try await client.bytes(for: sseReq)
        XCTAssertEqual((sseResp as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertTrue(((sseResp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? "").contains("text/event-stream"))

        var collected = ""
        var broadcasted = false
        let sseTask = Task {
            for try await line in bytes.lines {
                collected += line + "\n"
                if !broadcasted && collected.contains("SECRET_TRANSCRIPT_TEXT") {
                    broadcasted = true
                    var updated = initial
                    updated.progress = "SSE_UPDATE_OK"
                    server.broadcastState(updated)
                }
                if collected.contains("SSE_UPDATE_OK") {
                    return collected
                }
            }
            return collected
        }
        let result = try await sseTask.value
        XCTAssertTrue(result.contains("event: state"))
        XCTAssertTrue(result.contains("SECRET_TRANSCRIPT_TEXT"))
        XCTAssertTrue(result.contains("SSE_UPDATE_OK"))

        server.stop()
        XCTAssertFalse(server.isRunning)
    }

    func testCompanionServerRawHTTPDefensesLogoutDismissAndConflict() async throws {
        let dismissed = expectation(description: "dismissed")
        let targetID = UUID()
        let server = RemoteCompanionServer(
            initialState: CompanionState(),
            handlers: CompanionHandlers(
                onAsk: { _ in .conflict("busy") },
                onAction: { _ in .conflict("not_recording") },
                onDismissConcept: { id in
                    XCTAssertEqual(id, targetID)
                    dismissed.fulfill()
                }
            )
        )
        let port = try await server.start(bindLAN: false, port: 0)
        defer { server.stop() }
        let token = server.authToken
        let base = URL(string: "http://127.0.0.1:\(port)")!
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpShouldSetCookies = false
        let client = URLSession(configuration: cfg)

        // 409 Conflict when busy / not recording
        var busyAsk = URLRequest(url: base.appendingPathComponent("/api/ask"))
        busyAsk.httpMethod = "POST"
        busyAsk.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        busyAsk.httpBody = Data(#"{"question":"Oi"}"#.utf8)
        let (_, busyResp) = try await client.data(for: busyAsk)
        XCTAssertEqual((busyResp as? HTTPURLResponse)?.statusCode, 409)

        // 404 & 405
        let (_, notFoundResp) = try await client.data(from: base.appendingPathComponent("/nope"))
        XCTAssertEqual((notFoundResp as? HTTPURLResponse)?.statusCode, 404)
        var badMethod = URLRequest(url: base.appendingPathComponent("/api/state"))
        badMethod.httpMethod = "POST"
        badMethod.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (_, methodResp) = try await client.data(for: badMethod)
        XCTAssertEqual((methodResp as? HTTPURLResponse)?.statusCode, 405)

        // POST /api/concepts/dismiss valid & invalid
        var badDismiss = URLRequest(url: base.appendingPathComponent("/api/concepts/dismiss"))
        badDismiss.httpMethod = "POST"
        badDismiss.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        badDismiss.httpBody = Data(#"{"id":"not-a-uuid"}"#.utf8)
        let (_, badDismissResp) = try await client.data(for: badDismiss)
        XCTAssertEqual((badDismissResp as? HTTPURLResponse)?.statusCode, 400)

        var okDismiss = URLRequest(url: base.appendingPathComponent("/api/concepts/dismiss"))
        okDismiss.httpMethod = "POST"
        okDismiss.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        okDismiss.httpBody = Data("{\"id\":\"\(targetID.uuidString)\"}".utf8)
        let (_, okDismissResp) = try await client.data(for: okDismiss)
        XCTAssertEqual((okDismissResp as? HTTPURLResponse)?.statusCode, 200)
        await fulfillment(of: [dismissed], timeout: 2)

        // POST /api/logout clears cookie
        var logout = URLRequest(url: base.appendingPathComponent("/api/logout"))
        logout.httpMethod = "POST"
        let (_, logoutRespAny) = try await client.data(for: logout)
        let logoutResp = try XCTUnwrap(logoutRespAny as? HTTPURLResponse)
        XCTAssertEqual(logoutResp.statusCode, 200)
        XCTAssertTrue((logoutResp.value(forHTTPHeaderField: "Set-Cookie") ?? "").contains("Max-Age=0"))

        // Raw HTTP smuggling & header hardening checks
        func sendRaw(_ raw: String) async throws -> String {
            let conn = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            let q = DispatchQueue(label: "test.raw.http")
            return try await withCheckedThrowingContinuation { cont in
                var buf = Data()
                var done = false
                func finish(_ result: Result<String, Error>) {
                    guard !done else { return }
                    done = true
                    conn.cancel()
                    cont.resume(with: result)
                }
                conn.stateUpdateHandler = { state in
                    if case .ready = state {
                        conn.send(content: Data(raw.utf8), completion: .contentProcessed { err in
                            if let err { finish(.failure(err)); return }
                            func readMore() {
                                conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, isComplete, rerr in
                                    if let data { buf.append(data) }
                                    if isComplete || rerr != nil || buf.count > 0 {
                                        finish(.success(String(decoding: buf, as: UTF8.self)))
                                    } else {
                                        readMore()
                                    }
                                }
                            }
                            readMore()
                        })
                    } else if case .failed(let err) = state {
                        finish(.failure(err))
                    }
                }
                conn.start(queue: q)
            }
        }

        // Duplicate Transfer-Encoding header bypass attempt -> 400
        let dupTE = try await sendRaw("GET /health HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nTransfer-Encoding: chunked\r\nTransfer-Encoding: \r\n\r\n")
        XCTAssertTrue(dupTE.hasPrefix("HTTP/1.1 400"), dupTE)

        // Obsolete whitespace before ":" -> 400
        let badHeader = try await sendRaw("GET /health HTTP/1.1\r\nHost : 127.0.0.1:\(port)\r\n\r\n")
        XCTAssertTrue(badHeader.hasPrefix("HTTP/1.1 400"), badHeader)

        // Chunked Transfer-Encoding -> 501
        let chunked = try await sendRaw("POST /api/auth HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nTransfer-Encoding: chunked\r\n\r\n")
        XCTAssertTrue(chunked.hasPrefix("HTTP/1.1 501"), chunked)

        // Oversized header -> 431
        let bigHdr = "X-Big: " + String(repeating: "A", count: RemoteCompanionServer.maxHeaderBytes + 64)
        let tooBig = try await sendRaw("GET /health HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\n\(bigHdr)\r\n\r\n")
        XCTAssertTrue(tooBig.hasPrefix("HTTP/1.1 431"), tooBig)

        // Invalid Host header -> 403
        let badHost = try await sendRaw("GET /health HTTP/1.1\r\nHost: evil.example:\(port)\r\n\r\n")
        XCTAssertTrue(badHost.hasPrefix("HTTP/1.1 403"), badHost)

        // Wrong Origin scheme (https against http listener) -> 403
        let badScheme = try await sendRaw("POST /api/auth HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nOrigin: https://127.0.0.1:\(port)\r\nContent-Length: 2\r\n\r\n{}")
        XCTAssertTrue(badScheme.hasPrefix("HTTP/1.1 403"), badScheme)
    }
}
