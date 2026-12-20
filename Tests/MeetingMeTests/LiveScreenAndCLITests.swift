import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Darwin
import Foundation
import XCTest

@testable import MeetingMe

final class LiveScreenAndCLITests: XCTestCase {
    // MARK: - Helpers

    private func writeFakeScript(_ content: String) throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("mm-fake-cli-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("fake_server.py")
        try content.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return url
    }

    private func isProcessAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 {
            var status: Int32 = 0
            let waited = waitpid(pid, &status, WNOHANG)
            if waited == pid { return false }
            if waited == 0 { return true }
            return errno == ECHILD
        }
        return errno != ESRCH
    }

    private func waitForExit(_ pid: Int32, timeout: TimeInterval = 2.0) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline && isProcessAlive(pid) {
            usleep(2_000)
        }
    }

    private func waitForMarker(_ url: URL, containing needle: String? = nil, timeout: TimeInterval = 2.0) async -> String {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let text = try? String(contentsOf: url, encoding: .utf8),
                !text.isEmpty,
                needle == nil || text.contains(needle!)
            {
                return text
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    private func makeTestImage(
        width: Int = 480,
        height: Int = 270,
        background: CGColor,
        accent: CGColor,
        title: String,
        bodyLines: [String],
        clockText: String? = nil,
        blurOffset: CGFloat = 0
    ) throws -> CGImage {
        let space = CGColorSpaceCreateDeviceRGB()
        guard
            let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        else {
            throw Failure("Failed to allocate CGContext")
        }

        let flipped = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = flipped
        defer { NSGraphicsContext.restoreGraphicsState() }

        ctx.setFillColor(background)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        ctx.setFillColor(accent)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: 14))
        ctx.fill(CGRect(x: 44 + blurOffset, y: 56, width: 220, height: 6))

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 24),
            .foregroundColor: NSColor.white,
        ]
        (title as NSString).draw(at: NSPoint(x: 22 + blurOffset, y: 38), withAttributes: titleAttrs)

        let bodyFont = bodyLines.count >= 16
            ? NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
            : NSFont.systemFont(ofSize: 15, weight: .medium)
        let bodyAttrs: [NSAttributedString.Key: Any] = [
            .font: bodyFont,
            .foregroundColor: NSColor(white: 0.92, alpha: 1.0),
        ]
        var y: CGFloat = 76
        let step: CGFloat = bodyLines.count >= 16 ? 11 : 22
        for line in bodyLines {
            (line as NSString).draw(at: NSPoint(x: 22 + blurOffset, y: y), withAttributes: bodyAttrs)
            y += step
        }

        if let clockText {
            let clockAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular),
                .foregroundColor: NSColor(white: 0.72, alpha: 1.0),
            ]
            (clockText as NSString).draw(at: NSPoint(x: width - 54, y: height - 18), withAttributes: clockAttrs)
        }

        guard let image = ctx.makeImage() else {
            throw Failure("Failed to create CGImage")
        }
        return image
    }

    // MARK: - Settings & Policy

    func testSettingsV24BackwardCompatibility() throws {
        let empty = try JSONDecoder().decode(Settings.self, from: Data("{}".utf8))
        XCTAssertTrue(empty.codexUseAutoHome)
        XCTAssertEqual(empty.codexReasoningEffort, "medium")
        XCTAssertEqual(empty.codexWatchEffort, "low")
        XCTAssertFalse(empty.piStrictPrivacyBlockNonZDR)
        XCTAssertEqual(empty.screenWatch.captureMode, .scStream1FPS)
        XCTAssertEqual(empty.screenWatch.targetKind, .window)
        XCTAssertEqual(empty.screenWatch.profile, .presentation)
        XCTAssertEqual(empty.screenWatch.maxAnalysesPerMinute, 3)
        XCTAssertEqual(empty.screenWatch.cooldownSeconds, 20)
        XCTAssertEqual(empty.screenWatch.dwellSeconds, 1.2, accuracy: 0.001)
        XCTAssertTrue(empty.screenWatch.autoPauseWhenHidden)
        XCTAssertTrue(empty.screenWatch.useLowEffortForWatch)

        let v23 = #"{"zeroFocus":true,"remoteCompanionPort":17891,"uiLanguage":"pt-BR"}"#
        let decoded = try JSONDecoder().decode(Settings.self, from: Data(v23.utf8))
        XCTAssertEqual(decoded.remoteCompanionPort, 17891)
        XCTAssertEqual(decoded.uiLanguage, .ptBR)
        XCTAssertTrue(decoded.codexUseAutoHome)
        XCTAssertEqual(decoded.screenWatch.captureMode, .scStream1FPS)
        XCTAssertTrue(Provider.codexAppServer.isLocalCLI)
        XCTAssertTrue(Provider.piCLI.isLocalCLI)
        XCTAssertTrue(Provider.codexAppServer.allowsOptionalKey)
        XCTAssertTrue(Provider.piCLI.allowsOptionalKey)
    }

    func testPiModelPolicySplitAndNonZDRClassification() {
        let multi = PiModelPolicy.splitModelID("openrouter/~anthropic/claude-sonnet-latest")
        XCTAssertEqual(multi?.provider, "openrouter")
        XCTAssertEqual(multi?.modelId, "~anthropic/claude-sonnet-latest")

        let standard = PiModelPolicy.splitModelID("openai-codex/gpt-5.6-sol")
        XCTAssertEqual(standard?.provider, "openai-codex")
        XCTAssertEqual(standard?.modelId, "gpt-5.6-sol")

        XCTAssertNil(PiModelPolicy.splitModelID("invalid-no-slash"))
        XCTAssertTrue(PiModelPolicy.isNonZDR(provider: "opencode-go", modelId: "deepseek-v4.1-flash"))
        XCTAssertTrue(PiModelPolicy.isNonZDR(provider: "deepseek", modelId: "deepseek-chat"))
        XCTAssertFalse(PiModelPolicy.isNonZDR(provider: "anthropic", modelId: "claude-sonnet-4-6"))
        XCTAssertFalse(PiModelPolicy.isNonZDR(provider: "openai-codex", modelId: "gpt-5.6-sol"))
    }

    func testJSONLineFramingHandlesArbitraryFragmentation() {
        var framing = JSONLineFraming()
        let full = "{\"a\":\"áéí🚀\"}\r\n{\"b\":2}\n"
        let bytes = Array(full.utf8)
        var collected = [String]()
        for b in bytes {
            let lines = framing.append(Data([b]))
            for line in lines {
                collected.append(String(decoding: line, as: UTF8.self))
            }
        }
        XCTAssertEqual(collected, ["{\"a\":\"áéí🚀\"}", "{\"b\":2}"])
    }

    func testScreenWatchShortcutDoesNotCollide() {
        let s = Settings()
        let watchBinding = Shortcut.binding(7, s)
        XCTAssertTrue(watchBinding.enabled)
        XCTAssertEqual(watchBinding.name, "W")
        XCTAssertNil(Shortcut.duplicate(watchBinding, for: 7, in: s))
    }

    // MARK: - CodexAppServerClient Fake Stdio Contract Tests

    func testCodexClientFragmentedStreamingApprovalDenialImageCleanupAndZeroOrphan() async throws {
        let script = try writeFakeScript(
            """
            #!/usr/bin/env python3
            import json, os, stat, sys, time

            def send_chunked(obj):
                raw = (json.dumps(obj) + "\\n").encode("utf-8")
                # Fragment across arbitrary byte boundaries including mid-line
                for i in range(0, len(raw), 7):
                    sys.stdout.buffer.write(raw[i:i+7])
                    sys.stdout.buffer.flush()

            denied = 0
            state = {}
            for line in sys.stdin:
                line = line.strip()
                if not line:
                    continue
                msg = json.loads(line)
                if "method" not in msg:
                    if "error" in msg:
                        denied += 1
                    continue
                m = msg["method"]
                rid = msg.get("id")
                params = msg.get("params") or {}
                if m == "initialize":
                    send_chunked({"method": "remoteControl/status/changed", "params": {"connected": False}})
                    send_chunked({"id": rid, "result": {"userAgent": "fake", "codexHome": "/tmp/fake"}})
                elif m == "model/list":
                    send_chunked({"method": "account/updated", "params": {}})
                    send_chunked({"id": rid, "result": {"data": [
                        {"model": "gpt-6.2-astra", "displayName": "Astra", "inputModalities": ["text", "image"], "hidden": False},
                        {"model": "hidden-model", "displayName": "Hidden", "inputModalities": ["text"], "hidden": True},
                        {"model": "text-only", "displayName": "Text", "inputModalities": ["text"], "hidden": False}
                    ]}})
                elif m == "thread/start":
                    state["sandbox"] = params.get("sandbox")
                    state["ephemeral"] = params.get("ephemeral")
                    state["approvalPolicy"] = params.get("approvalPolicy")
                    send_chunked({"id": rid, "result": {"thread": {"id": "thr-1"}}})
                elif m == "turn/start":
                    img_paths = []
                    img_modes = []
                    for item in params.get("input") or []:
                        if item.get("type") == "localImage":
                            img_path = item.get("path")
                            img_paths.append(img_path)
                            if img_path and os.path.exists(img_path):
                                img_modes.append(oct(stat.S_IMODE(os.stat(img_path).st_mode)))
                    send_chunked({"id": rid, "result": {"turn": {"id": "turn-1"}}})
                    # Attempt two malicious approval requests mid-turn (must both be denied!)
                    send_chunked({"id": 9001, "method": "item/commandExecution/requestApproval", "params": {"cmd": "rm -rf /"}})
                    send_chunked({"id": 9002, "method": "item/fileChange/requestApproval", "params": {"path": "/etc/passwd"}})
                    # Wait briefly for client denial replies
                    end_wait = time.time() + 1.5
                    while denied < 2 and time.time() < end_wait:
                        rline = sys.stdin.readline()
                        if not rline:
                            break
                        rm = json.loads(rline)
                        if "error" in rm and rm.get("id") in (9001, 9002):
                            denied += 1
                    send_chunked({"method": "item/agentMessage/delta", "params": {"threadId": "thr-1", "turnId": "turn-1", "delta": "Olá "}})
                    send_chunked({"method": "item/agentMessage/delta", "params": {"threadId": "thr-1", "turnId": "turn-1", "delta": f"imgs={len(img_paths)} mode={img_modes[0] if img_modes else None} denied={denied} ro={state.get('sandbox')} eph={state.get('ephemeral')}"}})
                    send_chunked({"method": "turn/completed", "params": {"threadId": "thr-1", "turn": {"id": "turn-1", "status": "completed", "items": []}}})
                elif m == "turn/interrupt":
                    send_chunked({"method": "turn/completed", "params": {"threadId": "thr-1", "turn": {"id": "turn-1", "status": "interrupted", "items": []}}})
            """
        )
        let client = CodexAppServerClient { _ in
            (
                spec: CLILaunchSpec(executablePath: "/usr/bin/python3", arguments: [script.path], environment: ProcessInfo.processInfo.environment),
                codexHome: "/tmp/fake"
            )
        }
        let s = Settings()
        let models = try await client.listModels(settings: s)
        XCTAssertEqual(models.map(\.id), ["gpt-6.2-astra", "text-only"])
        XCTAssertTrue(models[0].supportsVision)
        XCTAssertFalse(models[1].supportsVision)

        let pid = try XCTUnwrap(client.activePID)
        var streamed = ""
        let imageData = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let answer = try await client.runTurn(
            model: "gpt-6.2-astra",
            settings: s,
            prompt: Prompt(system: "Test system", user: "Explain slide"),
            images: [imageData, Data([0xFF, 0xD8, 0x01, 0xFF, 0xD9])],
            options: InferenceRequestOptions(reasoningEffort: "low", imageDetail: .high),
            onDelta: { delta in streamed += delta }
        )
        XCTAssertTrue(answer.contains("imgs=2"), answer)
        XCTAssertTrue(answer.contains("mode=0o600"), answer)
        XCTAssertTrue(answer.contains("denied=2"), answer)
        XCTAssertTrue(answer.contains("ro=read-only"), answer)
        XCTAssertTrue(answer.contains("eph=True"), answer)
        XCTAssertEqual(streamed, answer)
        XCTAssertEqual(client.deniedApprovalCount, 2)
        if let sandbox = client.currentSandboxPath {
            let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: sandbox)) ?? []
            XCTAssertTrue(leftovers.isEmpty, "Temporary images must be removed: \(leftovers)")
        }

        await client.stop()
        waitForExit(pid)
        XCTAssertFalse(isProcessAlive(pid), "Codex child PID must be terminated on stop()")
    }

    func testCodexCancellationBeforeAcknowledgementRetiresUnresponsiveServer() async throws {
        let script = try writeFakeScript(
            """
            import json, pathlib, sys
            for line in sys.stdin:
                msg = json.loads(line)
                method = msg.get("method")
                if method == "turn/start":
                    image = msg["params"]["input"][1]["path"]
                    assert pathlib.Path(image).is_file()
                    pathlib.Path(__file__).with_suffix(".ready").write_text(image)
                    continue
                if "id" in msg:
                    result = {"thread": {"id": "pending"}, "data": [{"model": "recovered"}]}
                    print(json.dumps({"id": msg["id"], "result": result}), flush=True)
            """
        )
        let client = CodexAppServerClient { _ in
            (CLILaunchSpec(executablePath: "/usr/bin/python3", arguments: [script.path], environment: [:]), nil)
        }
        defer { client.stopSync() }
        let task = Task {
            try await client.runTurn(
                model: "test", settings: Settings(), prompt: Prompt(system: "test", user: "synthetic"),
                jpeg: Data([1, 2, 3]))
        }
        let image = await waitForMarker(script.deletingPathExtension().appendingPathExtension("ready"))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancellation must not return a reply")
        } catch is CancellationError {}
        XCTAssertFalse(image.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: image))
        XCTAssertNil(client.activePID, "An unacknowledged turn cannot be interrupted by ID")
        let models = try await client.listModels(settings: Settings())
        XCTAssertEqual(models.map(\.id), ["recovered"])
    }

    func testCodexClientCancelSendsInterruptAndCrashRespawns() async throws {
        let logFile = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("codex-cancel-\(UUID().uuidString).log")
        addTeardownBlock { try? FileManager.default.removeItem(at: logFile) }

        let script = try writeFakeScript(
            """
            #!/usr/bin/env python3
            import json, sys, time
            log_path = \(String(reflecting: logFile.path))
            def send(obj):
                sys.stdout.write(json.dumps(obj) + "\\n")
                sys.stdout.flush()
            def log(text):
                with open(log_path, "a") as f:
                    f.write(text + "\\n")
            for line in sys.stdin:
                msg = json.loads(line)
                m = msg.get("method")
                rid = msg.get("id")
                if m == "initialize":
                    send({"id": rid, "result": {"codexHome": "/tmp/x"}})
                elif m == "model/list":
                    send({"id": rid, "result": {"data": [{"model": "respawned", "displayName": "Respawned", "inputModalities": ["text"]}]}})
                elif m == "thread/start":
                    send({"id": rid, "result": {"thread": {"id": "t-cancel"}}})
                elif m == "turn/start":
                    send({"id": rid, "result": {"turn": {"id": "turn-c"}}})
                    log("READY")
                    # Wait for interrupt
                    t0 = time.time()
                    while time.time() - t0 < 3:
                        nxt = sys.stdin.readline()
                        if not nxt:
                            break
                        nm = json.loads(nxt)
                        if nm.get("method") == "turn/interrupt":
                            log("INTERRUPTED")
                            send({"method": "turn/completed", "params": {"turn": {"id": "turn-c", "status": "interrupted"}}})
                            break
            """
        )
        let client = CodexAppServerClient { _ in
            (
                spec: CLILaunchSpec(executablePath: "/usr/bin/python3", arguments: [script.path], environment: ProcessInfo.processInfo.environment),
                codexHome: nil
            )
        }
        let s = Settings()
        let task = Task {
            try await client.runTurn(model: "gpt-6.2-astra", settings: s, prompt: Prompt(system: "sys", user: "hi"), jpeg: nil)
        }
        _ = await waitForMarker(logFile, containing: "READY")
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected
        }
        let logged = await waitForMarker(logFile, containing: "INTERRUPTED")
        XCTAssertTrue(logged.contains("INTERRUPTED"), "Expected turn/interrupt to be delivered")

        // Verify crash recovery: kill PID externally, then listModels must respawn.
        if let pid = client.activePID {
            kill(pid, SIGKILL)
            waitForExit(pid)
        }
        let models = try await client.listModels(settings: s)
        XCTAssertEqual(models.map(\.id), ["respawned"])
        await client.stop()
    }

    // MARK: - PiRPCClient Fake JSONL Contract Tests

    func testPiClientInterleavedEventsNonZDRGateErrorSurfacingAndCancel() async throws {
        let logFile = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pi-rpc-\(UUID().uuidString).log")
        addTeardownBlock { try? FileManager.default.removeItem(at: logFile) }

        let script = try writeFakeScript(
            """
            #!/usr/bin/env python3
            import json, sys
            log_path = \(String(reflecting: logFile.path))
            def send(obj):
                sys.stdout.write(json.dumps(obj) + "\\n")
                sys.stdout.flush()
            def log(text):
                with open(log_path, "a") as f:
                    f.write(text + "\\n")
            current_model = ""
            for line in sys.stdin:
                line = line.strip()
                if not line:
                    continue
                msg = json.loads(line)
                t = msg.get("type")
                rid = msg.get("id")
                if t == "get_available_models":
                    send({"id": rid, "type": "response", "command": t, "success": True, "data": {"models": [
                        {"provider": "opencode-go", "id": "deepseek-v4.1-flash", "name": "DS Flash", "input": ["text"]},
                        {"provider": "openrouter", "id": "~anthropic/claude-sonnet-latest", "name": "Claude", "input": ["text", "image"]},
                        {"provider": "anthropic", "id": "broken-oauth", "name": "Broken", "input": ["text", "image"]}
                    ]}})
                elif t == "new_session":
                    send({"id": rid, "type": "response", "command": t, "success": True})
                elif t == "set_model":
                    current_model = f"{msg.get('provider')}/{msg.get('modelId')}"
                    send({"id": rid, "type": "response", "command": t, "success": True})
                elif t == "set_thinking_level":
                    # Emit async event BEFORE response (matches real pi 1.10.0 behavior!)
                    send({"type": "thinking_level_changed", "level": msg.get("level")})
                    send({"id": rid, "type": "response", "command": t, "success": True})
                elif t == "prompt":
                    send({"id": rid, "type": "response", "command": t, "success": True, "data": {"disposition": "started"}})
                    if current_model == "anthropic/broken-oauth":
                        send({"type": "turn_end", "message": {"stopReason": "error", "errorMessage": "Bearer secret-token-12345 failed\\n    at auth.js:9", "content": []}})
                        send({"type": "agent_end", "messages": []})
                    elif current_model == "opencode-go/deepseek-v4.1-flash":
                        send({"type": "message_update", "assistantMessageEvent": {"type": "text_delta", "delta": "DS "}})
                        send({"type": "message_update", "assistantMessageEvent": {"type": "text_delta", "delta": "OK"}})
                        send({"type": "turn_end", "message": {"stopReason": "stop", "content": [{"type": "text", "text": "DS OK"}]}})
                        send({"type": "agent_end", "messages": []})
                    elif "slow" in msg.get("message", ""):
                        nxt = sys.stdin.readline()
                        if nxt and json.loads(nxt).get("type") == "abort":
                            log("ABORTED")
                            send({"type": "turn_end", "message": {"stopReason": "aborted", "content": []}})
                            send({"type": "agent_end", "messages": []})
                    else:
                        imgs = msg.get("images") or []
                        has_img = bool(imgs)
                        send({"type": "message_update", "assistantMessageEvent": {"type": "text_delta", "delta": f"model={current_model} img={has_img} imgs={len(imgs)}"}})
                        send({"type": "turn_end", "message": {"stopReason": "stop", "content": []}})
                        send({"type": "agent_end", "messages": []})
                elif t == "abort":
                    log("ABORTED")
            """
        )
        let client = PiRPCClient { _ in
            CLILaunchSpec(executablePath: "/usr/bin/python3", arguments: [script.path], environment: ProcessInfo.processInfo.environment)
        }
        var s = Settings()
        s.piStrictPrivacyBlockNonZDR = false
        let allModels = try await client.listModels(settings: s)
        XCTAssertEqual(allModels.count, 3)
        XCTAssertTrue(allModels.first(where: { $0.id == "opencode-go/deepseek-v4.1-flash" })?.isNonZDR == true)

        let pid = try XCTUnwrap(client.activePID)

        // Default allows non-ZDR models.
        var streamed = ""
        let dsOut = try await client.runTurn(
            compositeModel: "opencode-go/deepseek-v4.1-flash",
            settings: s,
            prompt: Prompt(system: "sys", user: "hi"),
            jpeg: nil,
            onDelta: { streamed += $0 }
        )
        XCTAssertEqual(dsOut, "DS OK")
        XCTAssertEqual(streamed, "DS OK")

        // Vision mismatch fails cleanly when sending an image to a text-only model.
        do {
            _ = try await client.runTurn(
                compositeModel: "opencode-go/deepseek-v4.1-flash",
                settings: s,
                prompt: Prompt(system: "sys", user: "see image"),
                jpeg: Data([0xFF, 0xD8, 0xFF, 0xD9])
            )
            XCTFail("Expected vision mismatch error")
        } catch {
            XCTAssertTrue(error.localizedDescription.lowercased().contains("image"))
        }

        // Strict non-ZDR toggle blocks non-ZDR models.
        s.piStrictPrivacyBlockNonZDR = true
        let filteredModels = try await client.listModels(settings: s)
        XCTAssertFalse(filteredModels.contains(where: { $0.id == "opencode-go/deepseek-v4.1-flash" }))
        do {
            _ = try await client.runTurn(
                compositeModel: "opencode-go/deepseek-v4.1-flash",
                settings: s,
                prompt: Prompt(system: "sys", user: "secret"),
                jpeg: nil
            )
            XCTFail("Expected non-ZDR block error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("non-ZDR"))
        }

        // Multi-slash OpenRouter model ID with image works end-to-end.
        let orOut = try await client.runTurn(
            compositeModel: "openrouter/~anthropic/claude-sonnet-latest",
            settings: s,
            prompt: Prompt(system: "sys", user: "slide"),
            jpeg: Data([0xFF, 0xD8, 0xFF, 0xD9])
        )
        XCTAssertEqual(orOut, "model=openrouter/~anthropic/claude-sonnet-latest img=True imgs=1")
        let multiOut = try await client.runTurn(
            compositeModel: "openrouter/~anthropic/claude-sonnet-latest",
            settings: s,
            prompt: Prompt(system: "sys", user: "two images"),
            images: [Data([0xFF, 0xD8, 0xFF, 0xD9]), Data([0xFF, 0xD8, 0x02, 0xFF, 0xD9])]
        )
        XCTAssertEqual(multiOut, "model=openrouter/~anthropic/claude-sonnet-latest img=True imgs=2")

        // Upstream turn_end error surfaces sanitized message without stack trace or bearer token.
        do {
            _ = try await client.runTurn(
                compositeModel: "anthropic/broken-oauth",
                settings: s,
                prompt: Prompt(system: "sys", user: "hi"),
                jpeg: nil
            )
            XCTFail("Expected turn_end error")
        } catch {
            XCTAssertFalse(error.localizedDescription.contains("secret-token-12345"))
            XCTAssertFalse(error.localizedDescription.contains("auth.js"))
            XCTAssertTrue(error.localizedDescription.contains("[redacted]"))
        }

        // Cancellation sends abort command.
        let cancelTask = Task {
            try await client.runTurn(
                compositeModel: "openrouter/~anthropic/claude-sonnet-latest",
                settings: s,
                prompt: Prompt(system: "sys", user: "slow"),
                jpeg: nil
            )
        }
        try await Task.sleep(for: .milliseconds(200))
        cancelTask.cancel()
        do {
            _ = try await cancelTask.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {}
        try await Task.sleep(for: .milliseconds(120))
        let logText = (try? String(contentsOf: logFile, encoding: .utf8)) ?? ""
        XCTAssertTrue(logText.contains("ABORTED"))

        await client.stop()
        waitForExit(pid)
        XCTAssertFalse(isProcessAlive(pid), "Pi child PID must be terminated on stop()")
    }

    // MARK: - Deterministic 15-Frame Visual Replay Suite (Real Apple Vision!)

    func testDeterministic15FrameVisualReplay() throws {
        let blueBG = CGColor(red: 0.08, green: 0.14, blue: 0.24, alpha: 1.0)
        let darkBG = CGColor(red: 0.07, green: 0.09, blue: 0.12, alpha: 1.0)
        let tealBG = CGColor(red: 0.06, green: 0.20, blue: 0.20, alpha: 1.0)
        let slateAccent = CGColor(red: 0.18, green: 0.72, blue: 0.68, alpha: 1.0)
        let amberAccent = CGColor(red: 0.92, green: 0.62, blue: 0.16, alpha: 1.0)
        let greenAccent = CGColor(red: 0.22, green: 0.78, blue: 0.45, alpha: 1.0)

        let slideA = try makeTestImage(
            background: blueBG,
            accent: slateAccent,
            title: "Kubernetes Ingress",
            bodyLines: [
                "Layer 7 HTTP routing and TLS termination",
                "Path-based rules map traffic to cluster services",
                "Controller watches Ingress resources continuously",
            ],
            clockText: "10:01"
        )
        let slideAClockTick = try makeTestImage(
            background: blueBG,
            accent: slateAccent,
            title: "Kubernetes Ingress",
            bodyLines: [
                "Layer 7 HTTP routing and TLS termination",
                "Path-based rules map traffic to cluster services",
                "Controller watches Ingress resources continuously",
            ],
            clockText: "10:02"
        )
        let transitionFrame = try makeTestImage(
            background: darkBG,
            accent: amberAccent,
            title: "QUIC Transitioning",
            bodyLines: [
                "Slide moving fast across screen",
            ],
            blurOffset: 160
        )
        let slideB = try makeTestImage(
            background: tealBG,
            accent: amberAccent,
            title: "QUIC HTTP/3 Architecture",
            bodyLines: [
                "Multiplexed streams eliminate head-of-line blocking",
                "Zero-RTT connection resumption over UDP 443",
                "Connection ID migration preserves mobile sessions",
            ]
        )
        let codeSlide = try makeTestImage(
            background: darkBG,
            accent: greenAccent,
            title: "Swift Actor Gate",
            bodyLines: [
                "import Foundation",
                "struct Gate { var locked = false }",
                "func acquire(token: UUID) -> Bool {",
                "  let key = \"session::active\"",
                "  guard !key.isEmpty else { return false }",
                "  if token.uuidString.isEmpty { return false }",
                "  let query = \"SELECT * FROM events WHERE id = 1;\"",
                "  let map = (0..<10).map { $0 => $0 * 2 }",
                "  return !query.isEmpty && !map.isEmpty",
                "}",
                "class Worker { func run() async { await step() } }",
                "func step() async { print(\"running\") }",
                "const retries = 3;",
                "let timeout = 20;",
                "let budget = 3;",
                "let status = \"ok\";",
                "let result = true;",
                "let done = true;",
            ]
        )
        let slideC = try makeTestImage(
            background: CGColor(red: 0.22, green: 0.10, blue: 0.12, alpha: 1.0),
            accent: amberAccent,
            title: "Consensus Raft Quorums",
            bodyLines: [
                "Leader election uses randomized heartbeat timeouts",
                "Committed entries require majority N/2 + 1 acks",
                "Log replication preserves strict ordering",
            ]
        )

        let featA = VisionFeatureExtractor.extract(from: slideA, hasDirtyRects: true)
        let featATick = VisionFeatureExtractor.extract(from: slideAClockTick, hasDirtyRects: true)
        let featANoDirty = VisionFeatureExtractor.extract(from: slideA, hasDirtyRects: false)
        let featTrans = VisionFeatureExtractor.extract(from: transitionFrame, hasDirtyRects: true)
        let featB = VisionFeatureExtractor.extract(from: slideB, hasDirtyRects: true)
        let featCode = VisionFeatureExtractor.extract(from: codeSlide, hasDirtyRects: true)
        let featC = VisionFeatureExtractor.extract(from: slideC, hasDirtyRects: true)

        XCTAssertTrue(featCode.isDenseTechnical, "Dense Swift/SQL code slide must escalate to high LOD")

        var config = ScreenWatchConfig()
        config.cooldownSeconds = 20
        config.dwellSeconds = 1.2
        config.maxAnalysesPerMinute = 3

        // 15-frame deterministic timeline: (timestamp, features, expectedLabel)
        let timeline: [(TimeInterval, VisualFrameFeatures, String)] = [
            (0.0, featA, "baseline-A"),
            (1.0, featANoDirty, "static-1"),
            (2.0, featANoDirty, "static-2"),
            (3.0, featANoDirty, "static-3"),
            (4.0, featATick, "clock-tick"),
            (5.0, featANoDirty, "static-4"),
            (21.0, featTrans, "transition-unstable"),
            (22.0, featB, "slideB-arrived"),
            (23.0, featB, "slideB-settling"),
            (24.5, featB, "slideB-settled-analyze"),
            (26.0, featA, "flickback-A-dedup"),
            (27.5, featA, "flickback-A-dedup-2"),
            (46.0, featCode, "code-arrived"),
            (47.0, featCode, "code-settling"),
            (48.5, featCode, "code-settled-analyze-high"),
        ]

        var gate = VisualChangeGate()
        var analyzedEvents = [(TimeInterval, ImageDetail, String)]()
        var staticSkipped = 0
        var staticTotal = 0

        for (t, feat, label) in timeline {
            if label.hasPrefix("static") || label == "clock-tick" {
                staticTotal += 1
            }
            let decision = gate.evaluate(features: feat, now: t, isBusy: false, config: config)
            switch decision {
            case .skip:
                if label.hasPrefix("static") || label == "clock-tick" {
                    staticSkipped += 1
                }
            case .analyze(let lod):
                analyzedEvents.append((t, lod, label))
                gate.completeAnalysis(features: feat, now: t, succeeded: true)
            }
        }

        XCTAssertEqual(staticSkipped, staticTotal, "100% of static/clock-tick frames should be skipped")
        XCTAssertEqual(analyzedEvents.count, 3, "Expected exactly 3 analyses (A, B, Code): \(analyzedEvents)")
        XCTAssertEqual(analyzedEvents[0].2, "baseline-A")
        XCTAssertEqual(analyzedEvents[1].2, "slideB-settled-analyze")
        XCTAssertEqual(analyzedEvents[2].2, "code-settled-analyze-high")
        XCTAssertEqual(analyzedEvents[2].1, .high, "Code slide must select .high LOD")

        // Prove rolling 60-second quota governor caps a 4th analysis at t=70? Wait t=0,24.5,48.5 -> at t=55 budget is 0!
        // At t=55 (past 20s? no, let's test with cooldown=5 to isolate quota governor strictly).
        var tightConfig = config
        tightConfig.cooldownSeconds = 5
        _ = gate.evaluate(features: featC, now: 55.0, isBusy: false, config: tightConfig)
        _ = gate.evaluate(features: featC, now: 56.0, isBusy: false, config: tightConfig)
        let cappedDecision = gate.evaluate(features: featC, now: 57.5, isBusy: false, config: tightConfig)
        XCTAssertEqual(cappedDecision, .skip(reason: "budget_capped"))
        XCTAssertEqual(gate.phase, .budgetCapped)
    }

    // MARK: - Companion Server v2.4.0 Endpoints

    func testCompanionV24ScreenActionsAndDismissRoute() async throws {
        let recordedActions = LockedArray<CompanionAction>()
        let dismissed = LockedFlag()
        let server = RemoteCompanionServer(
            initialState: CompanionState(recording: true, screenWatchActive: true, screenWatchPhase: "watching"),
            handlers: CompanionHandlers(
                onAsk: { _ in .accepted },
                onAction: { action in
                    recordedActions.append(action)
                    return .accepted
                },
                onDismissConcept: { _ in },
                onDismissScreenInsight: {
                    dismissed.setTrue()
                }
            )
        )
        let port = try await server.start(bindLAN: false, port: 0)
        defer { server.stop() }
        let token = server.authToken
        let base = "http://127.0.0.1:\(port)"

        // Unauthenticated dismiss -> 401
        var unauth = URLRequest(url: URL(string: "\(base)/api/screen/dismiss")!)
        unauth.httpMethod = "POST"
        let (_, r401) = try await URLSession.shared.data(for: unauth)
        XCTAssertEqual((r401 as? HTTPURLResponse)?.statusCode, 401)

        // Authenticated dismiss -> 200
        var dismissReq = URLRequest(url: URL(string: "\(base)/api/screen/dismiss")!)
        dismissReq.httpMethod = "POST"
        dismissReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (_, r200) = try await URLSession.shared.data(for: dismissReq)
        XCTAssertEqual((r200 as? HTTPURLResponse)?.statusCode, 200)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(dismissed.value)

        // New v2.4 actions -> 202
        for action in [CompanionAction.toggleScreenWatch, .cycleScreenProfile, .analyzeScreenNow, .cancelAsk] {
            var req = URLRequest(url: URL(string: "\(base)/api/action")!)
            req.httpMethod = "POST"
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: ["action": action.rawValue])
            let (_, resp) = try await URLSession.shared.data(for: req)
            XCTAssertEqual((resp as? HTTPURLResponse)?.statusCode, 202, action.rawValue)
        }
        XCTAssertEqual(
            recordedActions.snapshot(),
            [.toggleScreenWatch, .cycleScreenProfile, .analyzeScreenNow, .cancelAsk]
        )
    }

    // MARK: - Opt-In Live Probes

    func testLiveCLIProbesWhenEnabled() async throws {
        guard ProcessInfo.processInfo.environment["MEETING_ME_LIVE_CLI_PROBES"] == "1" else {
            throw XCTSkip("Set MEETING_ME_LIVE_CLI_PROBES=1 to run live codex/pi probes")
        }
        let s = Settings()
        let codex = CodexAppServerClient()
        let codexModels = try await codex.listModels(settings: s)
        XCTAssertFalse(codexModels.isEmpty, "Real codex app-server returned no models")
        let codexPID = try XCTUnwrap(codex.activePID)
        let redImg = try makeTestImage(
            width: 64,
            height: 64,
            background: CGColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0),
            accent: CGColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0),
            title: "",
            bodyLines: []
        )
        let redJPEG = try XCTUnwrap(ScreenWatcher.encodeJPEG(image: redImg, lod: .low))
        let codexModelID = codexModels.first(where: { $0.id == "gpt-6.2-astra" })?.id
            ?? codexModels.first(where: { $0.supportsVision })?.id
            ?? codexModels[0].id
        var codexStreamed = ""
        let codexOut = try await codex.runTurn(
            model: codexModelID,
            settings: s,
            prompt: Prompt(system: "Reply with one color word only.", user: "What color is this image?"),
            jpeg: redJPEG,
            options: InferenceRequestOptions(reasoningEffort: "low", imageDetail: .low),
            onDelta: { codexStreamed += $0 }
        )
        XCTAssertFalse(codexOut.clean.isEmpty, "Real codex multimodal turn returned empty")
        XCTAssertEqual(codexStreamed, codexOut)
        await codex.stop()
        waitForExit(codexPID)
        XCTAssertFalse(isProcessAlive(codexPID))

        let pi = PiRPCClient()
        let piModels = try await pi.listModels(settings: s)
        XCTAssertFalse(piModels.isEmpty, "Real pi --mode rpc returned no models")
        let piPID = try XCTUnwrap(pi.activePID)
        var streamed = ""
        let out = try await pi.runTurn(
            compositeModel: "opencode-go/deepseek-v4.1-flash",
            settings: s,
            prompt: Prompt(system: "Reply with one word only.", user: "Say OK."),
            jpeg: nil,
            onDelta: { streamed += $0 }
        )
        XCTAssertFalse(out.clean.isEmpty)
        XCTAssertEqual(streamed, out)
        await pi.stop()
        waitForExit(piPID)
        XCTAssertFalse(isProcessAlive(piPID))
    }

    // MARK: - Interrogate Regression Tests (All 13 Proven Defects)

    func testRegressionStdoutEOFKillsStillRunningChildAndDescendantOrphans() async throws {
        let childPidFile = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("mm-child-\(UUID().uuidString).pid")
        addTeardownBlock { try? FileManager.default.removeItem(at: childPidFile) }

        let eofScript = try writeFakeScript(
            """
            #!/usr/bin/env python3
            import json, os, subprocess, sys, time
            child_file = \(String(reflecting: childPidFile.path))
            mode = sys.argv[1]
            line = sys.stdin.readline()
            msg = json.loads(line)
            if mode == "orphan":
                p = subprocess.Popen(["/bin/sleep", "30"])
                with open(child_file, "w") as f:
                    f.write(str(p.pid))
                # Never respond; wait to be terminated
                time.sleep(30)
            else:
                # Close stdout fd directly while staying alive
                os.close(1)
                time.sleep(30)
            """
        )

        // 1. Codex stdout EOF must terminate still-running child
        let codexEOF = CodexAppServerClient { _ in
            (CLILaunchSpec(executablePath: "/usr/bin/python3", arguments: [eofScript.path, "eof"], environment: ProcessInfo.processInfo.environment), nil)
        }
        do {
            _ = try await codexEOF.listModels(settings: Settings())
            XCTFail("Expected EOF failure")
        } catch {}
        XCTAssertNil(codexEOF.activePID)

        // 2. Codex descendant orphan must be killed on stop()
        let codexOrphan = CodexAppServerClient { _ in
            (CLILaunchSpec(executablePath: "/usr/bin/python3", arguments: [eofScript.path, "orphan"], environment: ProcessInfo.processInfo.environment), nil)
        }
        let orphanTask = Task { try await codexOrphan.listModels(settings: Settings()) }
        let spawnedCodexStr = await waitForMarker(childPidFile)
        let spawnedPID = Int32(spawnedCodexStr.clean) ?? 0
        XCTAssertGreaterThan(spawnedPID, 0, "Expected fake CLI to spawn /bin/sleep child")
        let codexParentPID = try XCTUnwrap(codexOrphan.activePID)
        XCTAssertTrue(
            CLIProcessTermination.descendantPIDs(of: codexParentPID).contains(spawnedPID),
            "proc_listchildpids must detect live /bin/sleep descendant \(spawnedPID)"
        )
        await codexOrphan.stop()
        orphanTask.cancel()
        _ = try? await orphanTask.value
        waitForExit(spawnedPID, timeout: 2.0)
        XCTAssertFalse(isProcessAlive(spawnedPID), "Descendant /bin/sleep orphan must be terminated")

        // 3. Pi stdout EOF & orphan
        let piEOF = PiRPCClient { _ in
            CLILaunchSpec(executablePath: "/usr/bin/python3", arguments: [eofScript.path, "eof"], environment: ProcessInfo.processInfo.environment)
        }
        do {
            _ = try await piEOF.listModels(settings: Settings())
            XCTFail("Expected Pi EOF failure")
        } catch {}
        XCTAssertNil(piEOF.activePID)

        try? FileManager.default.removeItem(at: childPidFile)
        let piOrphan = PiRPCClient { _ in
            CLILaunchSpec(executablePath: "/usr/bin/python3", arguments: [eofScript.path, "orphan"], environment: ProcessInfo.processInfo.environment)
        }
        let piOrphanTask = Task { try await piOrphan.listModels(settings: Settings()) }
        let spawnedPiStr = await waitForMarker(childPidFile)
        let piSpawnedPID = Int32(spawnedPiStr.clean) ?? 0
        XCTAssertGreaterThan(piSpawnedPID, 0)
        let piParentPID = try XCTUnwrap(piOrphan.activePID)
        XCTAssertTrue(
            CLIProcessTermination.descendantPIDs(of: piParentPID).contains(piSpawnedPID),
            "proc_listchildpids must detect live Pi descendant \(piSpawnedPID)"
        )
        await piOrphan.stop()
        piOrphanTask.cancel()
        _ = try? await piOrphanTask.value
        waitForExit(piSpawnedPID, timeout: 2.0)
        XCTAssertFalse(isProcessAlive(piSpawnedPID), "Pi descendant orphan must be terminated")
    }

    func testRegressionCancelDuringPreTurnRPCAndNoTempJPEGLeak() async throws {
        let marker = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("preturn-\(UUID().uuidString).flag")
        addTeardownBlock { try? FileManager.default.removeItem(at: marker) }
        let script = try writeFakeScript(
            """
            #!/usr/bin/env python3
            import json, sys, time
            marker = \(String(reflecting: marker.path))
            for line in sys.stdin:
                msg = json.loads(line)
                m = msg.get("method") or msg.get("type")
                rid = msg.get("id")
                if m == "initialize":
                    sys.stdout.write(json.dumps({"id": rid, "result": {"codexHome": "/tmp/x"}}) + "\\n")
                    sys.stdout.flush()
                elif m in ("thread/start", "new_session"):
                    with open(marker, "a") as f: f.write(m + "\\n")
                    time.sleep(10)
            """
        )

        let codex = CodexAppServerClient { _ in
            (CLILaunchSpec(executablePath: "/usr/bin/python3", arguments: [script.path], environment: ProcessInfo.processInfo.environment), nil)
        }
        let codexTask = Task {
            try await codex.runTurn(
                model: "gpt-6.2-astra",
                settings: Settings(),
                prompt: Prompt(system: "sys", user: "hi"),
                jpeg: Data([0xFF, 0xD8, 0xFF, 0xD9])
            )
        }
        _ = await waitForMarker(marker, containing: "thread/start")
        let codexSandbox = codex.currentSandboxPath
        codexTask.cancel()
        let start = Date()
        do {
            _ = try await codexTask.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {}
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.0, "Cancel during thread/start must not hang")
        if let codexSandbox {
            let contents = (try? FileManager.default.contentsOfDirectory(atPath: codexSandbox)) ?? []
            XCTAssertTrue(contents.isEmpty, "Temp JPEG must not be written before thread/start completes: \(contents)")
        }
        await codex.stop()
        if let codexSandbox {
            XCTAssertFalse(FileManager.default.fileExists(atPath: codexSandbox), "Sandbox dir must be removed on stop()")
        }

        let pi = PiRPCClient { _ in
            CLILaunchSpec(executablePath: "/usr/bin/python3", arguments: [script.path], environment: ProcessInfo.processInfo.environment)
        }
        let piTask = Task {
            try await pi.runTurn(
                compositeModel: "fake/model",
                settings: Settings(),
                prompt: Prompt(system: "sys", user: "hi"),
                jpeg: nil
            )
        }
        _ = await waitForMarker(marker, containing: "new_session")
        piTask.cancel()
        let piStart = Date()
        do {
            _ = try await piTask.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {}
        XCTAssertLessThan(Date().timeIntervalSince(piStart), 1.0, "Cancel during new_session must not hang")
        await pi.stop()
    }

    func testRegressionCodexErrorIgnoresOtherThreadAndWillRetry() async throws {
        let script = try writeFakeScript(
            """
            #!/usr/bin/env python3
            import json, sys
            def send(obj):
                sys.stdout.write(json.dumps(obj) + "\\n")
                sys.stdout.flush()
            for line in sys.stdin:
                msg = json.loads(line)
                m = msg.get("method")
                rid = msg.get("id")
                if m == "initialize":
                    send({"id": rid, "result": {"codexHome": "/tmp/x"}})
                elif m == "thread/start":
                    send({"id": rid, "result": {"thread": {"id": "thr-B"}}})
                elif m == "turn/start":
                    send({"id": rid, "result": {"turn": {"id": "turn-B"}}})
                    send({"method": "error", "params": {"threadId": "thr-A", "message": "old thread error"}})
                    send({"method": "error", "params": {"threadId": "thr-B", "willRetry": True, "message": "transient retry"}})
                    send({"method": "item/agentMessage/delta", "params": {"threadId": "thr-B", "turnId": "turn-B", "delta": "OK"}})
                    send({"method": "turn/completed", "params": {"threadId": "thr-B", "turn": {"id": "turn-B", "status": "completed"}}})
            """
        )
        let client = CodexAppServerClient { _ in
            (CLILaunchSpec(executablePath: "/usr/bin/python3", arguments: [script.path], environment: ProcessInfo.processInfo.environment), nil)
        }
        let out = try await client.runTurn(model: "gpt-6.2-astra", settings: Settings(), prompt: Prompt(system: "sys", user: "hi"), jpeg: nil)
        XCTAssertEqual(out, "OK")
        await client.stop()
    }

    func testRegressionCodexAutoHugeStderrAndSanitizerAndWhitespaceVisionAndFailoverReset() async throws {
        // CodexHomeResolver with 1 MiB stderr must NOT deadlock.
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("mm-auto-\(UUID().uuidString)", isDirectory: true)
        let rotated = dir.appendingPathComponent("rotated", isDirectory: true)
        let fallback = dir.appendingPathComponent("default", isDirectory: true)
        try FileManager.default.createDirectory(at: rotated, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        let autoScript = dir.appendingPathComponent("codex-auto")
        let body = """
            #!/usr/bin/env python3
            import sys
            sys.stderr.write("x" * (1024 * 1024))
            sys.stderr.flush()
            print(\(String(reflecting: rotated.path)))
            """
        try body.write(to: autoScript, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: autoScript.path)

        let res = CodexHomeResolver.resolve(
            settings: Settings(),
            timeoutSeconds: 3.0,
            autoBinaryOverride: autoScript.path,
            defaultHomeOverride: fallback.path
        )
        XCTAssertEqual(res.source, "codex-auto")
        XCTAssertEqual(res.path, rotated.path)

        // Error sanitizer must redact full Bearer (+ / =) and x-api-key.
        let sanitized = CLIErrorSanitizer.sanitize(
            "Authorization: Bearer abc+def/ghi==; x-api-key: KEY01234567890; api_key=XYZ999",
            fallback: "err"
        )
        XCTAssertFalse(sanitized.contains("FAKE"), sanitized)
        XCTAssertFalse(sanitized.contains("ghi=="), sanitized)
        XCTAssertFalse(sanitized.contains("KEY01234567890"), sanitized)
        XCTAssertFalse(sanitized.contains("XYZ999"), sanitized)
        XCTAssertEqual(sanitized, "Authorization: Bearer [redacted]; x-api-key: [redacted]; api_key=[redacted]")

        // Pi whitespace model ID normalization must still reject text-only model with image.
        let piScript = try writeFakeScript(
            """
            #!/usr/bin/env python3
            import json, sys
            for line in sys.stdin:
                msg = json.loads(line)
                t = msg.get("type")
                rid = msg.get("id")
                if t == "get_available_models":
                    sys.stdout.write(json.dumps({"id": rid, "type": "response", "command": t, "success": True, "data": {"models": [
                        {"provider": "fake", "id": "text", "name": "TextOnly", "input": ["text"]}
                    ]}}) + "\\n")
                    sys.stdout.flush()
            """
        )
        let pi = PiRPCClient { _ in
            CLILaunchSpec(executablePath: "/usr/bin/python3", arguments: [piScript.path], environment: ProcessInfo.processInfo.environment)
        }
        _ = try await pi.listModels(settings: Settings())
        do {
            _ = try await pi.runTurn(
                compositeModel: "fake/ text",
                settings: Settings(),
                prompt: Prompt(system: "sys", user: "hi"),
                jpeg: Data([0xFF, 0xD8, 0xFF, 0xD9])
            )
            XCTFail("Expected whitespace model ID to be blocked for image input")
        } catch {
            XCTAssertTrue(error.localizedDescription.lowercased().contains("image"))
        }
        await pi.stop()

        // Models.answer failover resets partial stream delta & propagates URLError.cancelled.
        var s = Settings()
        s.routes = [
            ModelRoute(provider: .openai, model: "m1", enabled: true),
            ModelRoute(provider: .gemini, model: "m2", enabled: true),
        ]
        var streamed = ""
        let (finalAns, _) = try await Models.answer(
            s,
            Prompt(system: "s", user: "u"),
            nil,
            call: { route, _, _, _ in
                if route.model == "m1" {
                    streamed += "BAD"
                    throw Failure("boom")
                }
                return "OK"
            },
            onDelta: { streamed += $0 },
            onReset: { streamed = "" },
            progress: { _ in }
        )
        XCTAssertEqual(finalAns, "OK")
        XCTAssertEqual(streamed, "OK", "Partial delta from failed route must be cleared on failover")

        var single = Settings()
        single.routes = [ModelRoute(provider: .openai, model: "only", enabled: true)]
        do {
            _ = try await Models.answer(
                single,
                Prompt(system: "s", user: "u"),
                nil,
                call: { _, _, _, _ in throw URLError(.cancelled) },
                progress: { _ in }
            )
            XCTFail("Expected CancellationError for URLError.cancelled on last route")
        } catch is CancellationError {}

        // Returning normally after cancellation must still throw CancellationError.
        var lateTask: Task<(String, String), Error>!
        lateTask = Task {
            try await Models.answer(
                single,
                Prompt(system: "s", user: "u"),
                nil,
                call: { _, _, _, _ in
                    lateTask.cancel()
                    return "STALE_SUCCESS"
                },
                progress: { _ in }
            )
        }
        do {
            _ = try await lateTask.value
            XCTFail("Expected CancellationError when task cancels before Models.answer returns")
        } catch is CancellationError {}
    }

    func testRegressionVisualGateSingleCutFailingBaselineAndSingleCharTokens() throws {
        let blueBG = CGColor(red: 0.08, green: 0.14, blue: 0.24, alpha: 1.0)
        let tealBG = CGColor(red: 0.06, green: 0.20, blue: 0.20, alpha: 1.0)
        let accent = CGColor(red: 0.18, green: 0.72, blue: 0.68, alpha: 1.0)

        let imgA = try makeTestImage(background: blueBG, accent: accent, title: "Slide Alpha", bodyLines: ["Initial overview"])
        let imgB = try makeTestImage(background: tealBG, accent: accent, title: "Slide Beta", bodyLines: ["Completely new diagram"])
        let featA = VisionFeatureExtractor.extract(from: imgA, hasDirtyRects: true)
        let featB = VisionFeatureExtractor.extract(from: imgB, hasDirtyRects: true)
        let featBIdle = VisionFeatureExtractor.extract(from: imgB, hasDirtyRects: false)

        // F1: Single-cut dirty frame B followed by idle zero-dirty heartbeats must settle & analyze B.
        var config = ScreenWatchConfig()
        config.cooldownSeconds = 20
        config.dwellSeconds = 1.2
        config.maxAnalysesPerMinute = 3

        var gate = VisualChangeGate()
        let baselineDecision = gate.evaluate(features: featA, now: 0.0, isBusy: false, config: config)
        guard case .analyze = baselineDecision else {
            return XCTFail("Expected baseline analyze, got \(baselineDecision)")
        }
        gate.completeAnalysis(features: featA, now: 0.0, succeeded: true)
        XCTAssertEqual(gate.evaluate(features: featB, now: 21.0, isBusy: false, config: config), .skip(reason: "motion_unstable"))
        XCTAssertEqual(gate.evaluate(features: featBIdle, now: 21.5, isBusy: false, config: config), .skip(reason: "settling_dwell"))
        let settledDecision = gate.evaluateIdleHeartbeat(now: 22.5, isBusy: false, config: config)
        guard case .analyze = settledDecision else {
            return XCTFail("Expected single-cut slide B to settle and analyze via idle heartbeat, got \(settledDecision)")
        }

        // F2: Failing baseline must obey cooldown and 60s budget (<= 3 calls in 60s, NOT 24).
        var failGate = VisualChangeGate()
        var failCalls = 0
        var t = 0.0
        while t < 60.0 {
            if case .analyze = failGate.evaluate(features: featA, now: t, isBusy: false, config: config) {
                failCalls += 1
                failGate.completeAnalysis(features: featA, now: t + 0.5, succeeded: false)
            }
            t += 2.5
        }
        XCTAssertLessThanOrEqual(failCalls, 3, "Failing baseline retried too aggressively: \(failCalls)")

        // F3: 1-character tokens ("Step 1" vs "Step 2", "Tier A" vs "Tier B") must not collide as duplicate.
        let t1 = OCRMetrics.tokenize("Migration Plan Step 1 Budget tier A approved")
        let t2 = OCRMetrics.tokenize("Migration Plan Step 2 Budget tier B approved")
        XCTAssertNotEqual(OCRMetrics.normalizedHash(t1), OCRMetrics.normalizedHash(t2))
        XCTAssertGreaterThan(OCRMetrics.jaccardDelta(previous: t1, current: t2), 0.0)
    }

    @MainActor func testRegressionSessionAutoPauseDisableResumesAndCompanionIdleConflict() async throws {
        let session = Session()
        session.settings.routes = [ModelRoute(provider: .openai, model: "gpt-4o", enabled: true)]
        session.recording = true
        session.screenWatchActive = true
        session.settings.screenWatch.autoPauseWhenHidden = true

        session.handleOverlayVisibilityChanged(hidden: true)
        XCTAssertEqual(session.screenWatchPhase, .pausedHidden)

        // Turning off autoPauseWhenHidden while paused must resume immediately (not stick in .pausedHidden).
        session.recording = false  // avoid invoking ScreenCaptureKit in headless test
        session.settings.screenWatch.autoPauseWhenHidden = false
        XCTAssertEqual(session.screenWatchPhase, .watching)

        // Companion toggleScreenWatch while idle returns 409 Conflict.
        let server = RemoteCompanionServer(
            initialState: CompanionState(recording: false),
            handlers: CompanionHandlers(
                onAsk: { _ in .accepted },
                onAction: { action in
                    await MainActor.run {
                        if action == .toggleScreenWatch && !session.recording {
                            return .conflict("not_recording")
                        }
                        return .accepted
                    }
                },
                onDismissConcept: { _ in }
            )
        )
        let port = try await server.start(bindLAN: false, port: 0)
        defer { server.stop() }
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/action")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(server.authToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["action": CompanionAction.toggleScreenWatch.rawValue])
        let (_, resp) = try await URLSession.shared.data(for: req)
        XCTAssertEqual((resp as? HTTPURLResponse)?.statusCode, 409)
    }
}

private final class LockedArray<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = [T]()
    func append(_ value: T) { lock.withLock { storage.append(value) } }
    func snapshot() -> [T] { lock.withLock { storage } }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func setTrue() { lock.withLock { flag = true } }
    var value: Bool { lock.withLock { flag } }
}
