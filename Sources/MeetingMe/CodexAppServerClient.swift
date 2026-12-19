import Darwin
import Foundation

/// Persistent stdio JSON-RPC client for `codex app-server --listen stdio://`.
/// Uses ChatGPT subscription authentication via `CODEX_HOME` (auto-resolved via `~/bin/codex-auto home` by default).
/// Security invariants: ephemeral threads, empty 0700 sandbox cwd, read-only sandboxPolicy,
/// approvalPolicy="never", 0600 temp images deleted immediately after each turn,
/// unconditional denial of any incoming approval ServerRequest, and strict child PID cleanup.
final class CodexAppServerClient: @unchecked Sendable {
    typealias LaunchSpecProvider = @Sendable (Settings) throws -> (spec: CLILaunchSpec, codexHome: String?)

    private let lock = NSLock()
    private let requestGate = AsyncSerialGate()
    private let launchSpecProvider: LaunchSpecProvider
    private let writeQueue = DispatchQueue(label: "local.meetingme.codex.write")

    private var process: Process?
    private var stdinHandle: FileHandle?
    private var currentKey = ""
    private var initialized = false
    private var needsRestartAfterCancel = false
    private var activeCodexHome: String?
    private var sandboxDir: URL?
    private var nextID: Int = 1
    private var pendingRPC = [Int: CheckedContinuation<JSON, Error>]()
    private var activeTurn: ActiveTurn?
    private var cachedModels = [CLIModelInfo]()
    private var _deniedApprovalCount = 0

    private final class ActiveTurn {
        let token = UUID()
        var threadId: String = ""
        var turnId: String = ""
        var deltas = ""
        var onDelta: (@MainActor (String) -> Void)?
        var continuation: CheckedContinuation<String, Error>?
        var cancelled = false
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
            if let home = homeResolution.path {
                extraEnv["CODEX_HOME"] = home
            }
            let env = CLIExecutableResolver.enrichedEnvironment(extraEnv: extraEnv)
            return (
                spec: CLILaunchSpec(
                    executablePath: binary,
                    arguments: ["app-server", "--listen", "stdio://"],
                    environment: env
                ),
                codexHome: homeResolution.path
            )
        }
    }

    deinit {
        stopSync()
    }

    var deniedApprovalCount: Int {
        lock.withLock { _deniedApprovalCount }
    }

    var currentCodexHome: String? {
        lock.withLock { activeCodexHome }
    }

    var activePID: Int32? {
        lock.withLock {
            guard let proc = process, proc.isRunning else { return nil }
            return proc.processIdentifier
        }
    }

    var cachedModelList: [CLIModelInfo] {
        lock.withLock { cachedModels }
    }

    func listModels(settings: Settings) async throws -> [CLIModelInfo] {
        try await requestGate.run {
            try await self.ensureConnected(settings: settings)
            let result = try await self.sendRPC(method: "model/list", params: [:])
            let rows = (result["data"] as? [JSON]) ?? (result["models"] as? [JSON]) ?? []
            var parsed = [CLIModelInfo]()
            for row in rows {
                if row["hidden"] as? Bool == true { continue }
                let id = ((row["model"] as? String) ?? (row["id"] as? String) ?? "").clean
                guard !id.isEmpty else { continue }
                let display = ((row["displayName"] as? String) ?? id).clean
                let modalities = (row["inputModalities"] as? [String] ?? []).map { $0.lowercased() }
                let supportsVision = modalities.contains("image")
                parsed.append(
                    CLIModelInfo(
                        id: id,
                        displayName: display.isEmpty ? id : display,
                        supportsVision: supportsVision,
                        isNonZDR: false
                    )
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
        try await requestGate.run {
            try Task.checkCancellation()
            try await self.ensureConnected(settings: settings)
            let cleanModel = model.clean
            guard !cleanModel.isEmpty else {
                throw Failure("Codex App Server: empty model ID.")
            }

            if let jpeg, !jpeg.isEmpty,
                let meta = self.lock.withLock({ self.cachedModels.first(where: { $0.id == cleanModel }) }),
                !meta.supportsVision
            {
                throw Failure("Codex model \(cleanModel) does not support image input.")
            }

            let sandbox = try self.ensureSandboxDir()
            let threadParams: JSON = [
                "approvalPolicy": "never",
                "baseInstructions": prompt.system,
                "cwd": sandbox.path,
                "ephemeral": options.ephemeral,
                "model": cleanModel,
                "sandbox": "read-only",
            ]
            let threadResult = try await self.sendRPC(method: "thread/start", params: threadParams)
            try Task.checkCancellation()
            let threadObj = threadResult["thread"] as? JSON
            let threadId = ((threadObj?["id"] as? String) ?? (threadResult["threadId"] as? String) ?? "").clean
            guard !threadId.isEmpty else {
                throw Failure("Codex App Server returned no thread ID.")
            }

            var tempImageURL: URL?
            defer {
                if let tempImageURL {
                    try? FileManager.default.removeItem(at: tempImageURL)
                }
            }
            if let jpeg, !jpeg.isEmpty {
                let url = sandbox.appendingPathComponent("frame-\(UUID().uuidString).jpg")
                try self.writePrivateFile(jpeg, to: url)
                tempImageURL = url
            }

            var inputItems: [JSON] = [
                ["type": "text", "text": self.renderUserPrompt(prompt)]
            ]
            if let tempImageURL {
                var imgItem: JSON = [
                    "type": "localImage",
                    "path": tempImageURL.path,
                ]
                if options.imageDetail != .auto {
                    imgItem["detail"] = options.imageDetail.rawValue
                }
                inputItems.append(imgItem)
            }

            let effectiveEffort = (options.reasoningEffort?.clean).flatMap { $0.isEmpty ? nil : $0 }
                ?? (options.isProactiveWatch ? settings.codexWatchEffort : settings.codexReasoningEffort)
            var turnParams: JSON = [
                "threadId": threadId,
                "approvalPolicy": "never",
                "sandboxPolicy": ["type": "readOnly", "networkAccess": false],
                "input": inputItems,
            ]
            if !effectiveEffort.clean.isEmpty {
                turnParams["effort"] = effectiveEffort.clean
            }
            if let schemaStr = options.outputSchemaJSON,
                let schemaData = schemaStr.data(using: .utf8),
                let schemaObj = try? JSONSerialization.jsonObject(with: schemaData) as? JSON
            {
                turnParams["outputSchema"] = schemaObj
            }

            let turn = ActiveTurn()
            turn.threadId = threadId
            turn.onDelta = onDelta

            self.lock.withLock {
                self.activeTurn = turn
            }

            return try await withTaskCancellationHandler {
                do {
                    let text = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
                        let alreadyCancelled = self.lock.withLock { () -> Bool in
                            if turn.cancelled { return true }
                            turn.continuation = cont
                            return false
                        }
                        if alreadyCancelled {
                            cont.resume(throwing: CancellationError())
                            return
                        }
                        Task {
                            do {
                                let startResp = try await self.sendRPC(method: "turn/start", params: turnParams)
                                let startedTurnID = ((startResp["turn"] as? JSON)?["id"] as? String)
                                    ?? (startResp["turnId"] as? String)
                                    ?? ""
                                var shouldInterrupt = false
                                self.lock.withLock {
                                    turn.turnId = startedTurnID
                                    if turn.cancelled && !startedTurnID.isEmpty {
                                        shouldInterrupt = true
                                    }
                                }
                                if shouldInterrupt {
                                    self.sendInterruptNotification(threadId: threadId, turnId: startedTurnID)
                                }
                            } catch {
                                self.finishActiveTurn(expectedToken: turn.token, result: .failure(error))
                            }
                        }
                    }
                    return text
                } catch {
                    self.lock.withLock {
                        if self.activeTurn?.token == turn.token {
                            self.activeTurn = nil
                        }
                    }
                    throw error
                }
            } onCancel: {
                let interruptTarget: (String, String)? = self.lock.withLock {
                    turn.cancelled = true
                    if !turn.threadId.isEmpty && !turn.turnId.isEmpty {
                        return (turn.threadId, turn.turnId)
                    }
                    return nil
                }
                if let (tid, turnId) = interruptTarget {
                    self.sendInterruptNotification(threadId: tid, turnId: turnId)
                }
                self.finishActiveTurn(expectedToken: turn.token, result: .failure(CancellationError()))
            }
        }
    }

    func stop() async {
        stopSync()
    }

    func stopSync() {
        let (proc, handle, dir, rpcs, turn) = lock.withLock {
            let p = process
            let h = stdinHandle
            let d = sandboxDir
            let pending = pendingRPC
            let currentTurn = activeTurn
            process = nil
            stdinHandle = nil
            sandboxDir = nil
            initialized = false
            needsRestartAfterCancel = false
            currentKey = ""
            pendingRPC.removeAll()
            activeTurn = nil
            return (p, h, d, pending, currentTurn)
        }
        try? handle?.close()
        if let proc {
            CLIProcessTermination.terminateSync(proc, graceMs: 400)
        }
        if let dir {
            try? FileManager.default.removeItem(at: dir)
        }
        let err = Failure("Codex App Server stopped.")
        for (_, cont) in rpcs {
            cont.resume(throwing: err)
        }
        if let cont = turn?.continuation {
            turn?.continuation = nil
            cont.resume(throwing: CancellationError())
        }
    }

    private func ensureConnected(settings: Settings) async throws {
        let resolved = try launchSpecProvider(settings)
        let key = "\(resolved.spec.executablePath)|\(resolved.spec.arguments.joined(separator: " "))|\(resolved.codexHome ?? "")"
        let reusable: Bool = lock.withLock {
            guard let proc = process, proc.isRunning, initialized, !needsRestartAfterCancel, currentKey == key else {
                return false
            }
            return true
        }
        if reusable { return }

        stopSync()
        try ensureSandboxDir()

        let proc = Process()
        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: resolved.spec.executablePath)
        proc.arguments = resolved.spec.arguments
        proc.environment = resolved.spec.environment
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        if let sandboxDir = lock.withLock({ self.sandboxDir }) {
            proc.currentDirectoryURL = sandboxDir
        }

        proc.terminationHandler = { [weak self, weak proc] finished in
            guard let self, let proc else { return }
            self.handleProcessExit(proc, status: finished.terminationStatus)
        }

        try proc.run()

        lock.withLock {
            self.process = proc
            self.stdinHandle = inPipe.fileHandleForWriting
            self.currentKey = key
            self.activeCodexHome = resolved.codexHome
            self.initialized = false
        }

        startReaders(outPipe: outPipe, errPipe: errPipe, owner: proc)

        do {
            _ = try await sendRPC(
                method: "initialize",
                params: [
                    "clientInfo": [
                        "name": "meeting-me",
                        "version": "2.4.0",
                    ]
                ]
            )
            sendRawJSON(["jsonrpc": "2.0", "method": "initialized", "params": JSON()])
            lock.withLock {
                if self.process === proc {
                    self.initialized = true
                }
            }
        } catch {
            stopSync()
            throw error
        }
    }

    private func startReaders(outPipe: Pipe, errPipe: Pipe, owner: Process) {
        let outHandle = outPipe.fileHandleForReading
        let errHandle = errPipe.fileHandleForReading
        let outThread = Thread { [weak self, weak owner] in
            var framing = JSONLineFraming()
            while true {
                let chunk = outHandle.availableData
                if chunk.isEmpty { break }
                let lines = framing.append(chunk)
                for line in lines {
                    guard let self, let owner else { return }
                    self.handleIncomingLine(line, owner: owner)
                }
            }
            if let self, let owner {
                self.handleProcessExit(owner, status: owner.isRunning ? -1 : owner.terminationStatus)
            }
        }
        outThread.name = "local.meetingme.codex.stdout"
        outThread.qualityOfService = .userInitiated
        outThread.start()

        // Drain stderr so child never blocks on a full pipe buffer; never log secrets.
        DispatchQueue.global(qos: .utility).async {
            while !errHandle.availableData.isEmpty {}
        }
    }

    private func handleIncomingLine(_ data: Data, owner: Process) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? JSON else { return }
        let belongsToCurrent = lock.withLock { self.process === owner }
        guard belongsToCurrent else { return }

        let method = obj["method"] as? String
        let rawID = obj["id"]

        // Incoming ServerRequest (both id and method present) — unconditionally deny tool/approval requests.
        if let method, let rawID, !(rawID is NSNull) {
            lock.withLock { _deniedApprovalCount += 1 }
            let reply: JSON = [
                "jsonrpc": "2.0",
                "id": rawID,
                "error": [
                    "code": -32000,
                    "message": "Tool and file approvals are disabled in Meeting Me (\(method)).",
                ],
            ]
            sendRawJSON(reply)
            return
        }

        // JSON-RPC response (id present, no method).
        if let rawID, !(rawID is NSNull), let id = intID(rawID) {
            let cont = lock.withLock { pendingRPC.removeValue(forKey: id) }
            guard let cont else { return }
            if let err = obj["error"] as? JSON {
                let msg = CLIErrorSanitizer.sanitize(err["message"] as? String, fallback: "Codex RPC error")
                cont.resume(throwing: Failure(msg))
            } else {
                cont.resume(returning: (obj["result"] as? JSON) ?? [:])
            }
            return
        }

        // Notification (method present, no id).
        guard let method else { return }
        let params = (obj["params"] as? JSON) ?? [:]
        switch method {
        case "item/agentMessage/delta":
            let delta = (params["delta"] as? String) ?? ""
            guard !delta.isEmpty else { return }
            let callback: (@MainActor (String) -> Void)? = lock.withLock {
                guard let turn = activeTurn, !turn.cancelled else { return nil }
                if let notifThread = params["threadId"] as? String, !notifThread.isEmpty,
                    notifThread != turn.threadId
                {
                    return nil
                }
                if !turn.turnId.isEmpty, let notifTurn = params["turnId"] as? String, !notifTurn.isEmpty,
                    notifTurn != turn.turnId
                {
                    return nil
                }
                turn.deltas += delta
                return turn.onDelta
            }
            if let callback {
                Task { @MainActor in callback(delta) }
            }
        case "turn/completed":
            let turnObj = (params["turn"] as? JSON) ?? [:]
            let notifThreadID = (params["threadId"] as? String) ?? ""
            let notifTurnID = (turnObj["id"] as? String) ?? (params["turnId"] as? String) ?? ""
            let status = (turnObj["status"] as? String) ?? "completed"
            let errObj = turnObj["error"] as? JSON
            let errMsg = (errObj?["message"] as? String) ?? (turnObj["errorMessage"] as? String)
            let snapshot: (token: UUID, accumulated: String, matches: Bool)? = lock.withLock {
                guard let turn = activeTurn else { return nil }
                if !notifThreadID.isEmpty && notifThreadID != turn.threadId {
                    return (turn.token, "", false)
                }
                if !turn.turnId.isEmpty && !notifTurnID.isEmpty && turn.turnId != notifTurnID {
                    return (turn.token, "", false)
                }
                return (turn.token, turn.deltas, true)
            }
            guard let snapshot, snapshot.matches else { return }
            if status == "interrupted" {
                finishActiveTurn(expectedToken: snapshot.token, result: .failure(CancellationError()))
            } else if status == "failed" || errObj != nil {
                let clean = CLIErrorSanitizer.sanitize(errMsg, fallback: "Codex turn failed.")
                finishActiveTurn(expectedToken: snapshot.token, result: .failure(Failure(clean)))
            } else {
                var finalText = snapshot.accumulated
                if finalText.isEmpty, let items = turnObj["items"] as? [JSON] {
                    finalText = Self.extractAgentMessageText(from: items)
                }
                finishActiveTurn(expectedToken: snapshot.token, result: .success(finalText))
            }
        case "error":
            if params["willRetry"] as? Bool == true {
                return
            }
            let notifThread = (params["threadId"] as? String) ?? ""
            let msg = CLIErrorSanitizer.sanitize(
                (params["message"] as? String) ?? ((params["error"] as? JSON)?["message"] as? String),
                fallback: "Codex App Server error."
            )
            let token: UUID? = lock.withLock {
                guard let turn = activeTurn else { return nil }
                if !notifThread.isEmpty && notifThread != turn.threadId {
                    return nil
                }
                return turn.token
            }
            if let token {
                finishActiveTurn(expectedToken: token, result: .failure(Failure(msg)))
            }
        default:
            break
        }
    }

    private static func extractAgentMessageText(from items: [JSON]) -> String {
        var chunks = [String]()
        for item in items where (item["type"] as? String) == "agentMessage" {
            if let text = item["text"] as? String, !text.isEmpty {
                chunks.append(text)
            } else if let content = item["content"] as? [JSON] {
                for block in content {
                    if let t = block["text"] as? String, !t.isEmpty { chunks.append(t) }
                }
            }
        }
        return chunks.joined()
    }

    private func finishActiveTurn(expectedToken: UUID, result: Result<String, Error>) {
        let entry: (CheckedContinuation<String, Error>, Bool)? = lock.withLock {
            guard let turn = activeTurn, turn.token == expectedToken else { return nil }
            activeTurn = nil
            guard let c = turn.continuation else { return nil }
            turn.continuation = nil
            return (c, turn.onDelta != nil)
        }
        guard let (cont, flushOnMain) = entry else { return }
        if flushOnMain {
            Task { @MainActor in cont.resume(with: result) }
        } else {
            cont.resume(with: result)
        }
    }

    private func handleProcessExit(_ exited: Process, status: Int32) {
        let (owned, handle, rpcs, turn) = lock.withLock {
            () -> (Bool, FileHandle?, [Int: CheckedContinuation<JSON, Error>], ActiveTurn?) in
            guard self.process === exited else { return (false, nil, [:], nil) }
            self.process = nil
            let h = self.stdinHandle
            self.stdinHandle = nil
            self.initialized = false
            self.currentKey = ""
            let pending = self.pendingRPC
            self.pendingRPC.removeAll()
            let t = self.activeTurn
            self.activeTurn = nil
            return (true, h, pending, t)
        }
        guard owned else { return }
        try? handle?.close()
        if exited.isRunning || !CLIProcessTermination.descendantPIDs(of: exited.processIdentifier).isEmpty {
            CLIProcessTermination.terminateSync(exited, graceMs: 250)
        }
        let err = Failure("Codex App Server exited unexpectedly (code \(status)).")
        for (_, cont) in rpcs {
            cont.resume(throwing: err)
        }
        if let cont = turn?.continuation {
            turn?.continuation = nil
            cont.resume(throwing: turn?.cancelled == true ? CancellationError() : err)
        }
    }

    private func sendRPC(method: String, params: JSON) async throws -> JSON {
        try Task.checkCancellation()
        let id = lock.withLock { () -> Int in
            let current = nextID
            nextID += 1
            return current
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                let state = lock.withLock { () -> Int in
                    if Task.isCancelled { return -1 }
                    guard let proc = process, proc.isRunning else { return 0 }
                    pendingRPC[id] = cont
                    return 1
                }
                if state == -1 {
                    cont.resume(throwing: CancellationError())
                    return
                }
                guard state == 1 else {
                    cont.resume(throwing: Failure("Codex App Server is not running."))
                    return
                }
                sendRawJSON([
                    "jsonrpc": "2.0",
                    "id": id,
                    "method": method,
                    "params": params,
                ])
            }
        } onCancel: {
            let cont = lock.withLock { () -> CheckedContinuation<JSON, Error>? in
                needsRestartAfterCancel = true
                return pendingRPC.removeValue(forKey: id)
            }
            cont?.resume(throwing: CancellationError())
        }
    }

    private func sendInterruptNotification(threadId: String, turnId: String) {
        let id = lock.withLock { () -> Int in
            let current = nextID
            nextID += 1
            return current
        }
        sendRawJSON([
            "jsonrpc": "2.0",
            "id": id,
            "method": "turn/interrupt",
            "params": ["threadId": threadId, "turnId": turnId],
        ])
    }

    private func sendRawJSON(_ object: JSON) {
        guard JSONSerialization.isValidJSONObject(object),
            var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
        else { return }
        data.append(0x0A)
        let handle = lock.withLock { self.stdinHandle }
        guard let handle else { return }
        writeQueue.async {
            do {
                try handle.write(contentsOf: data)
            } catch {
                // Broken pipe will trigger process exit cleanup.
            }
        }
    }

    private func intID(_ raw: Any) -> Int? {
        if let i = raw as? Int { return i }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String { return Int(s) }
        return nil
    }

    @discardableResult
    private func ensureSandboxDir() throws -> URL {
        if let existing = lock.withLock({ self.sandboxDir }),
            FileManager.default.fileExists(atPath: existing.path)
        {
            return existing
        }
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("meeting-me-codex-sandbox-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        lock.withLock { self.sandboxDir = dir }
        return dir
    }

    private func writePrivateFile(_ data: Data, to url: URL) throws {
        guard FileManager.default.createFile(
            atPath: url.path,
            contents: data,
            attributes: [.posixPermissions: 0o600]
        ) else {
            throw Failure("Could not write private temporary image file.")
        }
    }

    private func renderUserPrompt(_ prompt: Prompt) -> String {
        guard !prompt.prior.isEmpty else { return prompt.user }
        var sections = [String]()
        sections.append("[CONVERSATION HISTORY — reference only]")
        for msg in prompt.prior {
            let role = msg.assistant ? "ASSISTANT" : "USER"
            sections.append("<\(role)>\n\(msg.text)\n</\(role)>")
        }
        sections.append("[CURRENT REQUEST]")
        sections.append(prompt.user)
        return sections.joined(separator: "\n\n")
    }
}

/// Simple FIFO async mutex so persistent stdio servers execute one turn/RPC sequence cleanly at a time.
actor AsyncSerialGate {
    private var locked = false
    private var waiters = [CheckedContinuation<Void, Never>]()

    func run<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        if locked {
            await withCheckedContinuation { waiters.append($0) }
        }
        locked = true
        defer {
            if let next = waiters.first {
                waiters.removeFirst()
                next.resume()
            } else {
                locked = false
            }
        }
        return try await operation()
    }
}
