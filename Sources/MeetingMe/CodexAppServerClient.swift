import Darwin
import Foundation

/// Persistent stdio JSON-RPC client for `codex app-server --listen stdio://`.
/// Uses ChatGPT subscription auth via `CODEX_HOME` (auto-resolved via `~/bin/codex-auto home`).
/// Security invariants: a new thread per question that Codex confirms is isolated (no tools, servers, personal hooks
/// or personal instructions; a company's managed hooks still run), empty 0700 sandbox cwd, read-only sandboxPolicy,
/// approvalPolicy="never", 0600 temp images deleted in `defer`, unconditional denial of incoming approval requests, and
/// strict child + descendant cleanup via `StdioJSONLTransport`.
final class CodexAppServerClient: @unchecked Sendable {
    typealias LaunchSpecProvider = @Sendable (Settings) throws -> (spec: CLILaunchSpec, codexHome: String?)

    /// Everything else Codex can report (commands, files, servers, searches, agents) is an action.
    private static let textItems: Set = ["userMessage", "agentMessage", "reasoning", "plan", "contextCompaction"]

    private let lock = NSLock()
    private let requestGate = AsyncSerialGate()
    private let transport = StdioJSONLTransport(label: "Codex App Server")
    private let launchSpecProvider: LaunchSpecProvider

    private var activeCodexHome: String?
    private var sandboxDir: URL?
    private var activeTurn: ActiveTurn?
    private var cachedModels = [CLIModelInfo]()
    private var _deniedApprovalCount = 0

    private final class ActiveTurn {
        let token = UUID()
        var threadId = ""
        var turnId = ""
        var deltas = ""
        var onDelta: (@MainActor (String) -> Void)?
        let completion = AsyncThrowingStream<String, Error>.makeStream()
    }

    init(launchSpecProvider: LaunchSpecProvider? = nil) {
        self.launchSpecProvider = launchSpecProvider ?? { settings in
            guard let binary = CLIExecutableResolver.resolve("codex", override: settings.codexBinaryPath) else {
                throw Failure(
                    tr(
                        "未找到 codex 可执行文件。请在「设置 → 回答模型」中指定 codex 路径或确认 ~/.nvm/current/bin/codex 存在。",
                        en: "Could not locate `codex` binary. Set the path in Settings → Models or verify ~/.nvm/current/bin/codex exists.",
                        fr: "Exécutable `codex` introuvable. Configure le chemin dans Réglages → Modèles.",
                        es: "No se encontró el binario `codex`. Configura la ruta en Ajustes → Modelos.",
                        pt: "Binário `codex` não encontrado. Configure o caminho em Ajustes → Modelos ou verifique ~/.nvm/current/bin/codex.",
                        in: settings.resolvedLanguage
                    )
                )
            }
            let homeResolution = CodexHomeResolver.resolve(settings: settings)
            var extraEnv = [String: String]()
            if let home = homeResolution.path { extraEnv["CODEX_HOME"] = home }
            return (
                spec: CLILaunchSpec(
                    executablePath: binary,
                    arguments: ["app-server", "--listen", "stdio://"],
                    environment: CLIExecutableResolver.enrichedEnvironment(extraEnv: extraEnv)
                ),
                codexHome: homeResolution.path
            )
        }
    }

    deinit { stopSync() }

    var deniedApprovalCount: Int { lock.withLock { _deniedApprovalCount } }
    var currentCodexHome: String? { lock.withLock { activeCodexHome } }
    var currentSandboxPath: String? { lock.withLock { sandboxDir?.path } }
    var activePID: Int32? { transport.activePID }
    var cachedModelList: [CLIModelInfo] { lock.withLock { cachedModels } }

    func listModels(settings: Settings) async throws -> [CLIModelInfo] {
        try await requestGate.run {
            try await self.ensureConnected(settings: settings)
            let result = try await self.sendRPC(method: "model/list", params: [:])
            let rows = (result["data"] as? [JSON]) ?? (result["models"] as? [JSON]) ?? []
            let parsed: [CLIModelInfo] = rows.compactMap { row in
                guard row["hidden"] as? Bool != true else { return nil }
                let id = ((row["model"] as? String) ?? (row["id"] as? String) ?? "").clean
                guard !id.isEmpty else { return nil }
                let display = ((row["displayName"] as? String) ?? id).clean
                let modalities = (row["inputModalities"] as? [String] ?? []).map { $0.lowercased() }
                return CLIModelInfo(
                    id: id,
                    displayName: display.isEmpty ? id : display,
                    supportsVision: modalities.contains("image"),
                    isNonZDR: false
                )
            }
            self.lock.withLock { self.cachedModels = parsed }
            return parsed
        }
    }

    func runTurn(
        model: String,
        settings: Settings,
        prompt: Prompt,
        jpeg: Data?,
        options: InferenceRequestOptions = .init(),
        onDelta: (@MainActor (String) -> Void)? = nil
    ) async throws -> String {
        try await runTurn(
            model: model, settings: settings, prompt: prompt, images: jpeg.map { [$0] } ?? [], options: options,
            onDelta: onDelta)
    }

    func runTurn(
        model: String,
        settings: Settings,
        prompt: Prompt,
        images: [Data],
        options: InferenceRequestOptions = .init(),
        onDelta: (@MainActor (String) -> Void)? = nil
    ) async throws -> String {
        try await requestGate.run {
            try Task.checkCancellation()
            try await self.ensureConnected(settings: settings)
            let cleanModel = model.clean
            guard !cleanModel.isEmpty else { throw Failure("Codex App Server: empty model ID.") }
            let attachments = images.filter { !$0.isEmpty }

            if !attachments.isEmpty,
                let meta = self.lock.withLock({ self.cachedModels.first(where: { $0.id == cleanModel }) }),
                !meta.supportsVision
            {
                throw Failure("Codex model \(cleanModel) does not support image input.")
            }

            let sandbox = try self.ensureSandboxDir()
            let threadResult = try await self.sendRPC(
                method: "thread/start",
                params: [
                    "approvalPolicy": "never",
                    "baseInstructions": prompt.system,
                    "cwd": sandbox.path,
                    "developerInstructions": "",
                    "environments": [String](),
                    "ephemeral": true,
                    "isolatedDynamicTools": true,
                    "model": cleanModel,
                    "sandbox": "read-only",
                ]
            )
            try Task.checkCancellation()
            // The read-only sandbox alone lets the model read any file and use the user's servers without asking.
            // Older versions ignore the flag and keep every tool, so only Codex's own confirmation counts.
            guard threadResult["isolatedDynamicTools"] as? Bool == true else {
                self.stopSync()
                throw Failure(
                    tr(
                        "此版本的 Codex 无法关闭其工具，因此问题未发送。请将 Codex 更新到 0.179 或更高版本。",
                        en: "This Codex version cannot turn its tools off, so the question was not sent. Update Codex to 0.179 or later.",
                        fr: "Cette version de Codex ne peut pas désactiver ses outils, la question n’a donc pas été envoyée. Mets Codex à jour vers la version 0.179 ou ultérieure.",
                        es: "Esta versión de Codex no puede desactivar sus herramientas, así que la pregunta no se envió. Actualiza Codex a la versión 0.179 o posterior.",
                        pt: "Esta versão do Codex não consegue desligar as próprias ferramentas, por isso a pergunta não foi enviada. Atualize o Codex para a versão 0.179 ou mais recente.",
                        in: settings.resolvedLanguage
                    )
                )
            }
            let threadId = (((threadResult["thread"] as? JSON)?["id"] as? String) ?? (threadResult["threadId"] as? String) ?? "").clean
            guard !threadId.isEmpty else { throw Failure("Codex App Server returned no thread ID.") }

            // Defer temp JPEG creation until after thread/start succeeds so early cancel never writes one.
            var tempImageURLs = [URL]()
            defer {
                for url in tempImageURLs { try? FileManager.default.removeItem(at: url) }
            }
            var inputItems: [JSON] = [["type": "text", "text": self.renderUserPrompt(prompt)]]
            for jpeg in attachments {
                let url = sandbox.appendingPathComponent("frame-\(UUID().uuidString).jpg")
                guard FileManager.default.createFile(atPath: url.path, contents: jpeg, attributes: [.posixPermissions: 0o600]) else {
                    throw Failure("Could not write private temporary image file.")
                }
                tempImageURLs.append(url)
                var imgItem: JSON = ["type": "localImage", "path": url.path]
                if options.imageDetail != .auto { imgItem["detail"] = options.imageDetail.rawValue }
                inputItems.append(imgItem)
            }

            let effort = (options.reasoningEffort?.clean).flatMap { $0.isEmpty ? nil : $0 }
                ?? (options.isProactiveWatch ? settings.codexWatchEffort : settings.codexReasoningEffort)
            var turnParams: JSON = [
                "threadId": threadId,
                "approvalPolicy": "never",
                "sandboxPolicy": ["type": "readOnly", "networkAccess": false],
                "input": inputItems,
            ]
            if !effort.clean.isEmpty { turnParams["effort"] = effort.clean }
            if let schemaStr = options.outputSchemaJSON,
                let schemaData = schemaStr.data(using: .utf8),
                let schemaObj = try? JSONSerialization.jsonObject(with: schemaData) as? JSON
            {
                turnParams["outputSchema"] = schemaObj
            }

            let turn = ActiveTurn()
            turn.threadId = threadId
            turn.onDelta = onDelta
            self.lock.withLock { self.activeTurn = turn }
            self.transport.setTurnState(.turnRunning)

            // Keep the start RPC in the caller's task. Notifications can arrive before the RPC resumes.
            defer {
                self.lock.withLock {
                    if self.activeTurn === turn { self.activeTurn = nil }
                }
                self.transport.setTurnState(.ready)
            }
            do {
                let response = try await self.sendRPC(method: "turn/start", params: turnParams)
                let id = (response["turn"] as? JSON)?["id"] as? String ?? response["turnId"] as? String ?? ""
                self.lock.withLock { turn.turnId = id }
                var results = turn.completion.stream.makeAsyncIterator()
                let answer = try await results.next()
                try Task.checkCancellation()
                guard let answer else { throw Failure("Codex turn ended without a response.") }
                return answer
            } catch {
                guard Task.isCancelled else { throw error }
                let id = self.lock.withLock { turn.turnId }
                if id.isEmpty {
                    // No ID to interrupt. Retire this process before the next caller gets the gate.
                    self.stopSync()
                } else {
                    self.sendInterruptNotification(threadId: threadId, turnId: id)
                }
                throw CancellationError()
            }
        }
    }

    func stop() async { stopSync() }

    func stopSync() {
        let dir = lock.withLock { () -> URL? in
            let d = sandboxDir
            sandboxDir = nil
            return d
        }
        transport.stopSync(graceMs: 400) {
            if let dir { try? FileManager.default.removeItem(at: dir) }
        }
    }

    private func ensureConnected(settings: Settings) async throws {
        let resolved = try launchSpecProvider(settings)
        let key = "\(resolved.spec.executablePath)|\(resolved.spec.arguments.joined(separator: " "))|\(resolved.codexHome ?? "")"
        if transport.isReusable(key: key) { return }

        stopSync()
        let sandbox = try ensureSandboxDir()
        lock.withLock { activeCodexHome = resolved.codexHome }

        try transport.start(
            spec: resolved.spec,
            key: key,
            cwd: sandbox,
            onLine: { [weak self] obj, owner in self?.handleIncoming(obj, owner: owner) },
            onExit: { [weak self] msg in self?.failActiveTurnOnExit(msg) }
        )
        do {
            _ = try await sendRPC(
                method: "initialize",
                params: [
                    "clientInfo": ["name": "meeting-me", "version": "2.9.0"],
                    "capabilities": ["experimentalApi": true],
                ])
            transport.sendRawJSON(["jsonrpc": "2.0", "method": "initialized", "params": JSON()])
            transport.markReady()
        } catch {
            stopSync()
            throw error
        }
    }

    private func handleIncoming(_ obj: JSON, owner: Process) {
        guard transport.owns(owner) else { return }
        let method = obj["method"] as? String
        let rawID = obj["id"]

        // Unconditionally deny any incoming ServerRequest (command/file approval).
        if let method, let rawID, !(rawID is NSNull) {
            lock.withLock { _deniedApprovalCount += 1 }
            transport.sendRawJSON([
                "jsonrpc": "2.0",
                "id": rawID,
                "error": ["code": -32000, "message": "Tool and file approvals are disabled in Meeting Me (\(method))."],
            ])
            return
        }

        if let rawID, !(rawID is NSNull), let id = intID(rawID) {
            if let err = obj["error"] as? JSON {
                transport.resolveRPC(id: "\(id)", result: .failure(Failure(CLIErrorSanitizer.sanitize(err["message"] as? String, fallback: "Codex RPC error"))))
            } else {
                transport.resolveRPC(id: "\(id)", result: .success((obj["result"] as? JSON) ?? [:]))
            }
            return
        }

        guard let method else { return }
        let params = (obj["params"] as? JSON) ?? [:]
        switch method {
        case "item/agentMessage/delta":
            let delta = (params["delta"] as? String) ?? ""
            guard !delta.isEmpty else { return }
            let cb = lock.withLock { () -> (@MainActor (String) -> Void)? in
                guard let turn = activeTurn,
                    matches(turn: turn, threadId: params["threadId"] as? String, turnId: params["turnId"] as? String)
                else { return nil }
                turn.deltas += delta
                return turn.onDelta
            }
            if let cb { Task { @MainActor in cb(delta) } }

        case "item/started", "item/completed":
            let type = (params["item"] as? JSON)?["type"] as? String ?? "unknown"
            guard !Self.textItems.contains(type), let token = lock.withLock({ activeTurn?.token }) else { return }
            finishActiveTurn(
                expectedToken: token,
                result: .failure(Failure("Codex used a tool (\(type)) in an isolated thread. Its answer was discarded.")))
            stopSync()

        case "turn/completed":
            let turnObj = (params["turn"] as? JSON) ?? [:]
            let notifTurn = (turnObj["id"] as? String) ?? (params["turnId"] as? String)
            let snap = lock.withLock { () -> (UUID, String)? in
                guard let turn = activeTurn,
                    matches(turn: turn, threadId: params["threadId"] as? String, turnId: notifTurn)
                else { return nil }
                return (turn.token, turn.deltas)
            }
            guard let (token, accumulated) = snap else { return }
            let status = (turnObj["status"] as? String) ?? "completed"
            let errObj = turnObj["error"] as? JSON
            if status == "interrupted" {
                finishActiveTurn(expectedToken: token, result: .failure(CancellationError()))
            } else if status == "failed" || errObj != nil {
                let msg = (errObj?["message"] as? String) ?? (turnObj["errorMessage"] as? String)
                finishActiveTurn(expectedToken: token, result: .failure(Failure(CLIErrorSanitizer.sanitize(msg, fallback: "Codex turn failed."))))
            } else {
                let text = accumulated.isEmpty ? Self.extractText(turnObj["items"] as? [JSON] ?? []) : accumulated
                finishActiveTurn(expectedToken: token, result: .success(text))
            }

        case "error":
            if params["willRetry"] as? Bool == true { return }
            let notifThread = params["threadId"] as? String
            let token = lock.withLock { () -> UUID? in
                guard let turn = activeTurn, matches(turn: turn, threadId: notifThread, turnId: nil) else { return nil }
                return turn.token
            }
            guard let token else { return }
            let msg = CLIErrorSanitizer.sanitize(
                (params["message"] as? String) ?? ((params["error"] as? JSON)?["message"] as? String),
                fallback: "Codex App Server error."
            )
            finishActiveTurn(expectedToken: token, result: .failure(Failure(msg)))

        default:
            break
        }
    }

    private func matches(turn: ActiveTurn, threadId: String?, turnId: String?) -> Bool {
        if let tid = threadId, !tid.isEmpty, tid != turn.threadId { return false }
        if !turn.turnId.isEmpty, let trn = turnId, !trn.isEmpty, trn != turn.turnId { return false }
        return true
    }

    private static func extractText(_ items: [JSON]) -> String {
        items.filter { ($0["type"] as? String) == "agentMessage" }.flatMap { item -> [String] in
            if let text = item["text"] as? String, !text.isEmpty { return [text] }
            return (item["content"] as? [JSON] ?? []).compactMap { ($0["text"] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        }.joined()
    }

    private func finishActiveTurn(expectedToken: UUID, result: Result<String, Error>) {
        let turn = lock.withLock { () -> ActiveTurn? in
            guard let turn = activeTurn, turn.token == expectedToken else { return nil }
            activeTurn = nil
            return turn
        }
        guard let turn else { return }
        let completion = turn.completion.continuation
        if turn.onDelta != nil {
            Task { @MainActor in
                completion.yield(with: result)
                completion.finish()
            }
        } else {
            completion.yield(with: result)
            completion.finish()
        }
    }

    private func failActiveTurnOnExit(_ message: String) {
        if let token = lock.withLock({ activeTurn?.token }) {
            finishActiveTurn(expectedToken: token, result: .failure(Failure(message)))
        }
    }

    private func sendRPC(method: String, params: JSON) async throws -> JSON {
        let (num, key) = transport.reserveID()
        return try await transport.sendRPC(id: key, object: ["jsonrpc": "2.0", "id": num, "method": method, "params": params])
    }

    private func sendInterruptNotification(threadId: String, turnId: String) {
        let (num, _) = transport.reserveID()
        transport.sendRawJSON(["jsonrpc": "2.0", "id": num, "method": "turn/interrupt", "params": ["threadId": threadId, "turnId": turnId]])
    }

    private func intID(_ raw: Any) -> Int? {
        if let i = raw as? Int { return i }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String { return Int(s) }
        return nil
    }

    @discardableResult
    private func ensureSandboxDir() throws -> URL {
        if let existing = lock.withLock({ sandboxDir }), FileManager.default.fileExists(atPath: existing.path) { return existing }
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("meeting-me-codex-sandbox-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        lock.withLock { sandboxDir = dir }
        return dir
    }

    private func renderUserPrompt(_ prompt: Prompt) -> String {
        guard !prompt.prior.isEmpty else { return prompt.user }
        var sections = ["[CONVERSATION HISTORY — reference only]"]
        for msg in prompt.prior {
            let role = msg.assistant ? "ASSISTANT" : "USER"
            sections.append("<\(role)>\n\(msg.text)\n</\(role)>")
        }
        sections.append("[CURRENT REQUEST]")
        sections.append(prompt.user)
        return sections.joined(separator: "\n\n")
    }
}

/// FIFO async mutex so persistent stdio servers execute one turn/RPC sequence cleanly at a time.
actor AsyncSerialGate {
    private var locked = false
    private var waiters = [CheckedContinuation<Void, Never>]()

    func run<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        if locked { await withCheckedContinuation { waiters.append($0) } }
        locked = true
        defer {
            if let next = waiters.first { waiters.removeFirst(); next.resume() } else { locked = false }
        }
        return try await operation()
    }
}
