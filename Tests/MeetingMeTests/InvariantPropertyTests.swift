import Foundation
import XCTest

@testable import MeetingMe

/// Deterministic seeded PRNG (xorshift64*) so property tests reproduce identically on every run.
struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64 = 0x5EED_2500_BEEF_CAFE) { self.state = seed == 0 ? 1 : seed }
    mutating func next() -> UInt64 {
        var x = state
        x ^= x >> 12
        x ^= x << 25
        x ^= x >> 27
        state = x
        return x &* 0x2545_F491_4F6C_DD1D
    }
    mutating func int(in range: Range<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }
    mutating func bool() -> Bool { (next() & 1) == 1 }
}

final class InvariantPropertyTests: XCTestCase {
    private func runEverystateConform(spec: String, traceLines: [String], config: String? = nil) throws {
        let everystate = "/opt/homebrew/bin/everystate"
        guard FileManager.default.isExecutableFile(atPath: everystate) else {
            throw XCTSkip("everystate not installed")
        }
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let specURL = repoRoot.appendingPathComponent("specs/tla/\(spec).tla")
        let traceURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("mm-trace-\(spec)-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: traceURL) }
        try (traceLines.joined(separator: "\n") + "\n").write(to: traceURL, atomically: true, encoding: .utf8)

        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: everystate)
        let configURL = traceURL.appendingPathExtension("cfg")
        defer { try? FileManager.default.removeItem(at: configURL) }
        try config?.write(to: configURL, atomically: true, encoding: .utf8)
        proc.arguments = ["conform"] + (config == nil ? [] : ["-config", configURL.path])
            + ["-trace", traceURL.path, specURL.path]
        proc.standardOutput = pipe
        proc.standardError = pipe
        try proc.run()
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        XCTAssertEqual(
            proc.terminationStatus, 0,
            "everystate conform failed for \(spec): \(String(decoding: out, as: UTF8.self))"
        )
    }

    private func jsonLine(_ dict: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - 1. ScreenWatchLifecycle (500 random steps + everystate conform)

    func testPropertyScreenWatchLifecycleAndEverystateConform() throws {
        var rng = SeededRNG(seed: 101)
        var lc = ScreenWatchLifecycleState()
        var trace = [String]()
        func stateDict() -> [String: Any] {
            [
                "recording": lc.recording,
                "watchActive": lc.watchActive,
                "overlayHidden": lc.overlayHidden,
                "autoPause": lc.autoPause,
                "pausedForHide": lc.pausedForHide,
                "streaming": lc.streaming,
                "phase": lc.phase.rawValue,
            ]
        }
        trace.append(try jsonLine(["state": stateDict()]))

        for _ in 0..<500 {
            let pick = rng.int(in: 0..<8)
            let action: String
            switch pick {
            case 0:
                guard !lc.recording else { continue }
                _ = lc.startRecording(); action = "StartRecording"
            case 1:
                guard lc.recording else { continue }
                _ = lc.stopRecording(); action = "StopRecording"
            case 2:
                guard lc.recording && !lc.watchActive else { continue }
                _ = lc.enableWatch(overlayHidden: lc.overlayHidden, autoPause: lc.autoPause)
                action = "ToggleWatchOn"
            case 3:
                guard lc.watchActive else { continue }
                _ = lc.disableWatch(); action = "ToggleWatchOff"
            case 4:
                guard !lc.overlayHidden else { continue }
                _ = lc.setOverlayHidden(true); action = "HideOverlay"
            case 5:
                guard lc.overlayHidden else { continue }
                _ = lc.setOverlayHidden(false); action = "ShowOverlay"
            case 6:
                guard !lc.autoPause else { continue }
                _ = lc.setAutoPauseWhenHidden(true); action = "EnableAutoPause"
            default:
                guard lc.autoPause else { continue }
                _ = lc.setAutoPauseWhenHidden(false); action = "DisableAutoPause"
            }
            // Invariants checked on every transition
            if !lc.recording || !lc.watchActive { XCTAssertFalse(lc.streaming) }
            if lc.overlayHidden && lc.autoPause { XCTAssertFalse(lc.streaming) }
            if !lc.overlayHidden { XCTAssertFalse(lc.pausedForHide) }
            if !lc.autoPause { XCTAssertFalse(lc.pausedForHide) }
            if trace.count < 80 {
                trace.append(try jsonLine(["action": action, "state": stateDict()]))
            }
        }
        try runEverystateConform(spec: "ScreenWatchLifecycle", traceLines: trace)
    }

    // MARK: - 2. InactivityAutoStop (500 random steps + everystate conform)

    func testPropertyInactivityAutoStopAndEverystateConform() throws {
        var rng = SeededRNG(seed: 202)
        var timer = InactivityAutoStop()
        var now = 0.0
        var timeoutMinutes = 1
        var busy = false
        var active = false

        // Deterministic conform trace matching IdleLimit=3, CountdownMax=3 (180s -> 60s ticks=20s)
        var trace = [String]()
        trace.append(try jsonLine(["state": ["state": "idle", "timeoutEnabled": true, "busy": false, "idleTicks": 0, "countdownLeft": 0]]))
        timer.start(at: 0)
        trace.append(try jsonLine(["action": "StartSession", "state": ["state": "active", "timeoutEnabled": true, "busy": false, "idleTicks": 0, "countdownLeft": 0]]))
        _ = timer.evaluate(at: 20, timeoutMinutes: 1, busy: false)
        trace.append(try jsonLine(["action": "Tick", "state": ["state": "active", "timeoutEnabled": true, "busy": false, "idleTicks": 1, "countdownLeft": 0]]))
        _ = timer.evaluate(at: 40, timeoutMinutes: 1, busy: false)
        trace.append(try jsonLine(["action": "Tick", "state": ["state": "active", "timeoutEnabled": true, "busy": false, "idleTicks": 2, "countdownLeft": 0]]))
        let r1 = timer.evaluate(at: 60, timeoutMinutes: 1, busy: false)
        XCTAssertNotNil(r1.remaining)
        trace.append(try jsonLine(["action": "Tick", "state": ["state": "countdown", "timeoutEnabled": true, "busy": false, "idleTicks": 3, "countdownLeft": 3]]))
        timer.noteActivity(at: 70)
        trace.append(try jsonLine(["action": "NoteActivity", "state": ["state": "active", "timeoutEnabled": true, "busy": false, "idleTicks": 0, "countdownLeft": 0]]))
        try runEverystateConform(spec: "InactivityAutoStop", traceLines: trace)

        // 500 randomized property steps
        timer.start(at: 0); active = true
        for _ in 0..<500 {
            now += Double(rng.int(in: 1..<35))
            switch rng.int(in: 0..<5) {
            case 0: busy.toggle()
            case 1: timeoutMinutes = rng.bool() ? 1 : 0
            case 2: timer.noteActivity(at: now)
            default: break
            }
            if !active { timer.start(at: now); active = true; continue }
            let res = timer.evaluate(at: now, timeoutMinutes: timeoutMinutes, busy: busy)
            if busy { XCTAssertNil(res.remaining); XCTAssertFalse(res.shouldStop) }
            if timeoutMinutes == 0 { XCTAssertNil(res.remaining); XCTAssertFalse(res.shouldStop) }
            if let rem = res.remaining { XCTAssertGreaterThan(rem, 0) }
            if res.shouldStop { active = false }
        }
    }

    // MARK: - 3. VisualChangeGate (500 random frames + animation starvation + everystate conform)

    func testPropertyVisualChangeGateInvariantsAndEverystateConform() throws {
        var config = ScreenWatchConfig()
        config.cooldownSeconds = 20
        config.dwellSeconds = 1.2
        config.maxAnalysesPerMinute = 3

        func feat(_ tag: String, _ luma: UInt8, dirty: Bool = true) -> VisualFrameFeatures {
            let tokens = OCRMetrics.tokenize(tag)
            return VisualFrameFeatures(
                ocrText: tag,
                ocrTokens: tokens,
                ocrHash: OCRMetrics.normalizedHash(tokens),
                lineCount: 1,
                meanConfidence: 1.0,
                isDenseTechnical: false,
                hasDirtyRects: dirty,
                featurePrint: nil,
                lumaGrid: Array(repeating: luma, count: 256)
            )
        }

        // Animation/blinking-cursor starvation property: continuous dirty updates > maxMotionWaitSeconds MUST still settle!
        var starveGate = VisualChangeGate()
        let baseF = feat("Slide 1 Tier A", 20)
        XCTAssertEqual(starveGate.evaluate(features: baseF, now: 0, isBusy: false, config: config), .analyze(lod: .low))
        starveGate.completeAnalysis(features: baseF, now: 0, succeeded: true)
        var analyzedUnderMotion = false
        for i in 0..<25 {
            let t = 21.0 + Double(i) * 0.5
            let moving = feat("Slide 2 Tier B", UInt8(i % 2 == 0 ? 120 : 220))
            if case .analyze = starveGate.evaluate(features: moving, now: t, isBusy: false, config: config) {
                analyzedUnderMotion = true
                break
            }
        }
        XCTAssertTrue(analyzedUnderMotion, "Bounded motion wait must prevent continuous animation starvation")

        // A single cut while the first response is in flight may be the last dirty frame for minutes.
        var delayed = VisualChangeGate()
        XCTAssertEqual(delayed.evaluate(features: baseF, now: 0, isBusy: false, config: config), .analyze(lod: .low))
        let next = feat("Consensus and quorums", 190)
        XCTAssertEqual(delayed.evaluate(features: next, now: 1, isBusy: true, config: config), .skip(reason: "busy"))
        delayed.completeAnalysis(features: baseF, now: 2, succeeded: true)
        if case .analyze = delayed.evaluateIdleHeartbeat(now: 3, isBusy: false, config: config) {
            XCTFail("A queued slide must respect cooldown")
        }
        XCTAssertEqual(delayed.evaluateIdleHeartbeat(now: 23, isBusy: false, config: config), .analyze(lod: .low))

        // Real conform trace derived directly from VisualChangeGate state (no hardcoded phases)
        var g = VisualChangeGate()
        var trace = [String]()
        func gateState(now: TimeInterval) -> [String: Any] {
            let cooldownActive = g.lastAnalysisAt.map { now - $0 < Double(config.clampedCooldown) } ?? false
            return [
                "phase": g.phase.rawValue,
                "hasBaseline": g.lastAnalyzed != nil,
                "pendingChange": g.pendingChange != nil,
                "dwellTicks": g.settleStartedAt == nil ? 0 : 1,
                "cooldownTicks": cooldownActive ? 2 : 0,
                "budgetUsed": g.analysisTimestamps.filter { now - $0 < 60.0 }.count,
                "isBusy": g.phase == .analyzing,
                "dirtyStreak": g.pendingChange == nil ? 0 : 1,
            ]
        }
        trace.append(try jsonLine(["state": gateState(now: 0)]))
        XCTAssertEqual(g.evaluate(features: baseF, now: 0, isBusy: false, config: config), .analyze(lod: .low))
        trace.append(try jsonLine(["action": "ReceiveBaseline", "state": gateState(now: 0)]))
        g.completeAnalysis(features: baseF, now: 0, succeeded: true)
        trace.append(try jsonLine(["action": "CompleteAnalysisSuccess", "state": gateState(now: 0)]))
        // Verify markResumed during cooldown keeps .cooldown (matches VisualChangeGate.tla ResumeVisible)
        g.markPausedHidden()
        trace.append(try jsonLine(["action": "PauseHidden", "state": gateState(now: 5)]))
        g.markResumed(now: 5, config: config)
        XCTAssertEqual(g.phase, .cooldown)
        trace.append(try jsonLine(["action": "ResumeVisible", "state": gateState(now: 5)]))
        try runEverystateConform(spec: "VisualChangeGate", traceLines: trace)

        // 500 randomized property steps verifying budget cap, cooldown, single-char tokens, failing baseline
        var rng = SeededRNG(seed: 303)
        var prop = VisualChangeGate()
        var now = 0.0
        var callsInWindow = [TimeInterval]()
        for step in 0..<500 {
            now += Double(rng.int(in: 1..<12))
            callsInWindow.removeAll { now - $0 >= 60.0 }
            let slide = feat("Plan Step \(step % 5) Tier \(["A", "B", "C"][step % 3])", UInt8((step * 73) % 255), dirty: rng.bool())
            let isBusy = rng.int(in: 0..<6) == 0
            let dec = prop.evaluate(features: slide, now: now, isBusy: isBusy, config: config)
            if case .analyze = dec {
                XCTAssertFalse(isBusy)
                XCTAssertLessThan(callsInWindow.count, config.clampedBudgetPerMinute)
                let ok = rng.bool()
                prop.completeAnalysis(features: slide, now: now, succeeded: ok)
                callsInWindow.append(now)
            }
            XCTAssertLessThanOrEqual(prop.analysisTimestamps.filter { now - $0 < 60.0 }.count, config.clampedBudgetPerMinute)
        }
    }

    // MARK: - 4. JSONLineFraming, CLIErrorSanitizer, PiModelPolicy

    func testPropertyJSONLineFramingArbitrarySplits() {
        var rng = SeededRNG(seed: 404)
        let samples = ["{\"k\":\"olá 🚀\"}", "{\"m\":\"αβγ\"}", "{\"n\":42}", "{\"s\":\"linha\\nquebra\"}"]
        for _ in 0..<300 {
            let expected = (0..<rng.int(in: 1..<6)).map { _ in samples[rng.int(in: 0..<samples.count)] }
            let joined = expected.map { $0 + (rng.bool() ? "\r\n" : "\n") }.joined()
            let bytes = Array(joined.utf8)
            var framing = JSONLineFraming()
            var got = [String]()
            var idx = 0
            while idx < bytes.count {
                let take = min(bytes.count - idx, rng.int(in: 1..<17))
                for line in framing.append(Data(bytes[idx..<(idx + take)])) {
                    got.append(String(decoding: line, as: UTF8.self))
                }
                idx += take
            }
            XCTAssertEqual(got, expected)
        }
    }

    func testPropertyCLIErrorSanitizerNeverLeaksSecrets() {
        var rng = SeededRNG(seed: 505)
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=-_")
        func randSecret(_ len: Int) -> String {
            String((0..<len).map { _ in alphabet[rng.int(in: 0..<alphabet.count)] })
        }
        for _ in 0..<300 {
            let bearer = randSecret(28) + "=="
            let xKey = randSecret(22)
            let gKey = randSecret(20)
            let sk = "sk-" + randSecret(24)
            let raw = "Authorization: Bearer \(bearer); x-api-key: \(xKey); x-goog-api-key=\(gKey); token=\(sk)"
            let out = CLIErrorSanitizer.sanitize(raw, fallback: "err")
            XCTAssertFalse(out.contains(bearer), out)
            XCTAssertFalse(out.contains(xKey), out)
            XCTAssertFalse(out.contains(gKey), out)
            XCTAssertFalse(out.contains(sk), out)
        }
    }

    func testPropertyPiModelPolicyWhitespaceAndMultiSlash() {
        var rng = SeededRNG(seed: 606)
        let providers = ["openrouter", "openai-codex", "anthropic", "opencode-go", "deepseek"]
        for _ in 0..<200 {
            let p = providers[rng.int(in: 0..<providers.count)]
            let m = rng.bool() ? "~anthropic/claude-sonnet-\(rng.int(in: 1..<9))" : "model-\(rng.int(in: 1..<99))"
            let spaced = "  \(p) /  \(m)  "
            let norm = PiModelPolicy.normalizedComposite(spaced)
            XCTAssertEqual(norm, "\(p)/\(m)")
            let split = PiModelPolicy.splitModelID(spaced)
            XCTAssertEqual(split?.provider, p)
            XCTAssertEqual(split?.modelId, m)
        }
    }

    // MARK: - 5. Pi cancellation

    func testCancelledPiTurnRestartsTheProcess() async throws {
        // Mid-turn Pi cancel marks restart so next turn spawns a fresh PID (zero stale event bleed)
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("mm-pi-restart-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let marker = dir.appendingPathComponent("prompt.flag")
        let script = dir.appendingPathComponent("fake_pi.py")
        try """
        #!/usr/bin/env python3
        import json, sys, time
        marker = \(String(reflecting: marker.path))
        for line in sys.stdin:
            msg = json.loads(line)
            t = msg.get("type")
            rid = msg.get("id")
            if t in ("new_session", "set_model", "set_thinking_level"):
                sys.stdout.write(json.dumps({"id": rid, "type": "response", "command": t, "success": True}) + "\\n")
                sys.stdout.flush()
            elif t == "prompt":
                sys.stdout.write(json.dumps({"id": rid, "type": "response", "command": t, "success": True}) + "\\n")
                sys.stdout.flush()
                if msg.get("message", "").endswith("FIRST"):
                    with open(marker, "w") as f: f.write("started")
                    time.sleep(10)
                else:
                    sys.stdout.write(json.dumps({"type": "message_update", "assistantMessageEvent": {"type": "text_delta", "delta": "CLEAN"}}) + "\\n")
                    sys.stdout.write(json.dumps({"type": "agent_end"}) + "\\n")
                    sys.stdout.flush()
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        let pi = PiRPCClient { _ in
            CLILaunchSpec(executablePath: "/usr/bin/python3", arguments: [script.path], environment: ProcessInfo.processInfo.environment)
        }
        defer { pi.stopSync() }
        let t1 = Task {
            try await pi.runTurn(compositeModel: "anthropic/m", settings: Settings(), prompt: Prompt(system: "s", user: "FIRST"), jpeg: nil)
        }
        let deadline = Date().addingTimeInterval(2.0)
        while !FileManager.default.fileExists(atPath: marker.path) && Date() < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        let pid1 = try XCTUnwrap(pi.activePID)
        t1.cancel()
        do { _ = try await t1.value; XCTFail("Expected CancellationError") } catch is CancellationError {}

        let out = try await pi.runTurn(compositeModel: "anthropic/m", settings: Settings(), prompt: Prompt(system: "s", user: "SECOND"), jpeg: nil)
        let pid2 = try XCTUnwrap(pi.activePID)
        XCTAssertEqual(out, "CLEAN")
        XCTAssertNotEqual(pid1, pid2, "Cancelled Pi turn must force process restart before next turn")

        // Verify cancelling an acknowledged prompt kills unresponsive subprocess even with NO subsequent turn
        let t2 = Task {
            try await pi.runTurn(compositeModel: "anthropic/m", settings: Settings(), prompt: Prompt(system: "s", user: "FIRST"), jpeg: nil)
        }
        try? FileManager.default.removeItem(at: marker)
        let d2 = Date().addingTimeInterval(2.0)
        while !FileManager.default.fileExists(atPath: marker.path) && Date() < d2 {
            try await Task.sleep(for: .milliseconds(5))
        }
        t2.cancel()
        do { _ = try await t2.value; XCTFail("Expected CancellationError") } catch is CancellationError {}
        let d3 = Date().addingTimeInterval(1.5)
        while pi.activePID != nil && Date() < d3 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(pi.activePID, "Cancelled Pi subprocess ignoring abort must be stopped automatically")
    }

    @MainActor func testRegressionToggleScreenWatchEnableDisableEnable() {
        let s = Session()
        s.settings.routes = [ModelRoute(provider: .openai, model: "gpt-4o", enabled: true)]
        s.simulate(.meeting)
        s.screenWatchActive = true
        s.toggleScreenWatch()
        XCTAssertFalse(s.screenWatchActive)
        XCTAssertTrue(s.recording, "Disabling Screen Watch must not clear recording flag")
        s.screenWatchActive = true
        XCTAssertEqual(s.screenWatchPhase, .watching)
    }

    // MARK: - ScreenResearch (random run + everystate conform)

    func testPropertyScreenResearchAndEverystateConform() throws {
        var rng = SeededRNG(seed: 909)
        var state = ScreenResearchState(), config = ScreenResearchConfig()
        config.maxPerMinute = 2
        config.maxPerMeeting = 3
        // The real settings decide what automatic research may do.
        let route = ModelRoute(provider: .openai, model: "m", enabled: true)
        var settings = Settings(), now = 0.0
        settings.routes = [route]
        settings.ragModuleEnabled = true
        settings.ragSelectedProjectID = UUID()
        var number = [UUID: Int](), wire = [UUID](), shown = 0
        var trace = [String](), counts = [String: Int](), typed = ""

        func log(_ action: String?) throws {
            if let request = state.request, number[request.id] == nil { number[request.id] = number.count + 1 }
            let live = state.request.flatMap { number[$0.id] } ?? 0
            let phase: String
            var content = false
            if case .finished(let request, let outcome, _) = state.phase {
                content = outcome.hasContent
                if case .answer(let evidence) = outcome {
                    XCTAssertEqual(evidence.text, request.id.uuidString, "Another request's answer is shown")
                }
            }
            if let request = state.request, request.isEdited { XCTAssertEqual(request.query, typed) }
            switch state.phase {
            case .idle: phase = "idle"; shown = 0
            case .reviewing: phase = "reviewing"; shown = 0
            case .searching: phase = "searching"; shown = 0
            case .finished: phase = "finished"; shown = live
            }
            var line: [String: Any] = [
                "state": [
                    "phase": phase, "origin": state.request?.origin.rawValue ?? "none",
                    "edited": state.request?.isEdited ?? false, "content": content,
                    "mode": settings.screenResearch.mode.rawValue,
                    "chosen": settings.screenResearch.routeID == route.id,
                    "minute": state.attemptsLastMinute(now), "total": state.attemptsThisMeeting, "live": live,
                    "wire": wire.map { number[$0]! }, "shown": shown, "issued": number.count,
                ] as [String: Any]
            ]
            if let action { line["action"] = action; counts[action, default: 0] += 1 }
            trace.append(try jsonLine(line))
        }
        try log(nil)

        for step in 0..<500 {
            switch rng.int(in: 0..<14) {
            case 0...2:
                // Half of the queries name a site, which web mode may not send by itself.
                let mode = settings.effectiveResearchMode
                let query = (rng.bool() ? "Node.js " : "topic ") + "number \(step)"
                let offer = ResearchOffer(query: query, reason: .term, isCurrent: true, screenText: "")
                switch state.offer(offer, mode: mode, config: config, now: now) {
                case .skip: continue
                case .review:
                    if mode == .web { counts["review in web mode"] = 1 }
                    try log("OfferSuggestion")
                case .search(let request): wire.append(request.id); try log("OfferSearch")
                }
            case 3:
                let before = state
                guard state.propose("manual \(step)") else {
                    XCTAssertEqual(state, before)
                    continue
                }
                try log("Propose")
            case 4:
                guard case .reviewing = state.phase else { continue }
                typed = "edited \(step)"
                state.edit(typed); try log("Edit")
            case 5:
                guard let request = state.submit() else { continue }
                wire.append(request.id); try log("Submit")
            case 6, 7:
                // Any request may answer, including ones the user already left behind.
                guard !wire.isEmpty else { continue }
                let id = wire.remove(at: rng.int(in: 0..<wire.count))
                let isLive = state.request?.id == id
                let found = ResearchOutcome.answer(ResearchEvidence(text: id.uuidString, sources: []))
                XCTAssertEqual(state.complete(id, rng.bool() ? .empty : found, model: "m"), isLive)
                XCTAssertFalse(state.complete(id, .timedOut, model: "m"), "A request answered twice")
                try log("Respond")
            case 8: state.dismiss(); try log("Dismiss")
            case 9: state.contextChanged(); try log("ChangeTarget")
            case 10:
                let before = settings.screenResearch
                settings.screenResearch.mode = ScreenResearchMode.allCases[rng.int(in: 0..<4)]
                settings.screenResearch.routeID = rng.bool() ? route.id : nil
                guard settings.screenResearch != before else { continue }
                state.contextChanged(); try log("ChangeSettings")
            case 11:
                guard case .finished(_, let outcome, _) = state.phase, !outcome.hasContent else { continue }
                state.reviewAgain(); try log("ReviewAgain")
            case 12: now += 31; try log("HalfMinutePasses")
            default:
                guard rng.bool() else { continue }
                state.reset(); try log("EndMeeting")
            }
        }
        XCTAssertEqual(counts.count, 13, "Every case must be exercised: \(counts)")
        let specs = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("specs/tla/ScreenResearch.cfg")
        let model = try String(contentsOf: specs, encoding: .utf8)
            .replacingOccurrences(of: "MaxRequests = 5", with: "MaxRequests = 500")
        try runEverystateConform(spec: "ScreenResearch", traceLines: trace, config: model)
    }

    // MARK: - Live captions

    /// Speech recognition resends a growing sentence many times. Each word must be translated once, in order,
    /// even when more text changes where the sentences end.
    func testGrowingSpeechIsTranslatedOnceAndInOrder() {
        let vocabulary = [
            "ship", "the", "release", "Dr.", "Smith", "v2.0", "costs", "12,9%", "etc.", "and", "Then", "we", "wait...",
            "Okay.", "Why?", "stop!", "however,", "first;", "U.S.", "延迟很低。", "好的，", "Voilà", "«", "ça", "»",
        ]
        for seed in 1...10 {
            var rng = SeededRNG(seed: UInt64(seed))
            var stitcher = TranslationSentenceStitcher(softClauseLimit: rng.bool() ? 60 : 280)
            var said = "", translated = ""
            for utterance in 0..<rng.int(in: 1..<4) {
                let words = (0..<rng.int(in: 1..<60)).map { "\(vocabulary.randomElement(using: &rng)!) \(utterance)x\($0)" }
                    .joined(separator: " ").split(separator: " ")
                said += words.joined()
                var heard = 0
                while heard < words.count {
                    heard = min(words.count, heard + rng.int(in: 1..<6))
                    let line = Line(
                        time: Double(utterance), speaker: "S", text: words.prefix(heard).joined(separator: " "),
                        partial: heard < words.count || rng.bool())
                    translated += stitcher.ingest(line).filter { !$0.partial }.map(\.text).joined()
                    if !line.partial { break }
                    if heard == words.count {
                        var last = line
                        last.partial = false
                        translated += stitcher.ingest(last).filter { !$0.partial }.map(\.text).joined()
                    }
                }
            }
            translated += stitcher.flush()?.text ?? ""
            XCTAssertEqual(translated.filter { !$0.isWhitespace }, said, "seed \(seed)")
        }
    }

    /// Only the end of the caption text is replaced. The view must still show exactly the latest text in one style.
    @MainActor func testCaptionViewAlwaysShowsTheLatestText() throws {
        let pieces = ["word ", "e\u{301}", " \u{301}", "👩‍👩‍👧 ", "🇧🇷", "\n", "\r\n", "你好 ", "a", " "]
        for seed in 1...20 {
            var rng = SeededRNG(seed: UInt64(seed))
            let scroll = CaptionHistory(content: "", size: 15, light: false).makeScroll()
            var text = "", size = 15.0, light = false
            for _ in 0..<60 {
                switch rng.int(in: 0..<8) {
                case 0: text = String(text.dropLast(rng.int(in: 1..<12)))
                case 1: size = Double(rng.int(in: 12..<20))
                case 2: light.toggle()
                case 3: scroll.setFrameSize(NSSize(width: rng.bool() ? 0 : rng.int(in: 80..<400), height: 120))
                default: text += pieces.randomElement(using: &rng)!
                }
                scroll.refresh(text, size, light)
                guard scroll.contentSize.width > 1 else { continue }
                let storage = try XCTUnwrap(scroll.text.textStorage)
                XCTAssertEqual(Array(storage.string.utf16), Array(text.utf16), "seed \(seed)")
                storage.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: storage.length)) { color, _, _ in
                    XCTAssertEqual(color as? NSColor, light ? .black : .white, "seed \(seed)")
                }
            }
        }
    }
}
