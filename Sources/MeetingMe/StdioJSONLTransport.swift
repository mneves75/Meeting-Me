import Darwin
import Foundation

/// Explicit state machine mirroring `specs/tla/StdioTransport.tla`.
enum StdioTransportState: String, Equatable, Sendable {
    case disconnected
    case handshaking
    case ready
    case turnRunning
    case cancelling
    case stopping
}

/// Shared persistent stdio JSONL RPC transport used by `CodexAppServerClient` and `PiRPCClient`.
/// Owns subprocess lifecycle, stdout chunk framing, stderr draining, FIFO writes, cancellation
/// marking, EOF/crash descendant cleanup, and optional trace hooks for formal conformance checks.
final class StdioJSONLTransport: @unchecked Sendable {
    typealias LineHandler = @Sendable (JSON, Process) -> Void
    typealias ExitHandler = @Sendable (String) -> Void
    typealias TraceHook = @Sendable (String, [String: Any]) -> Void

    let label: String
    private let lock = NSLock()
    private let writeQueue: DispatchQueue
    private var process: Process?
    private var processGroupID: Int32 = 0
    private var generation: UInt64 = 0
    private var stdinHandle: FileHandle?
    private var currentKey = ""
    private var state: StdioTransportState = .disconnected
    private var needsRestart = false
    private var nextID: Int = 1
    private var pendingRPC = [String: CheckedContinuation<JSON, Error>]()
    private var onLine: LineHandler?
    private var onExit: ExitHandler?
    var onTrace: TraceHook?

    init(label: String) {
        self.label = label
        self.writeQueue = DispatchQueue(label: "local.meetingme.\(label.lowercased()).write")
    }

    deinit {
        stopSync()
    }

    var activePID: Int32? {
        lock.withLock {
            guard let proc = process, proc.isRunning else { return nil }
            return proc.processIdentifier
        }
    }

    func isReusable(key: String) -> Bool {
        lock.withLock {
            guard let proc = process, proc.isRunning, currentKey == key, !needsRestart else {
                return false
            }
            return state == .ready
        }
    }

    func owns(_ owner: Process) -> Bool {
        lock.withLock { process === owner }
    }

    func reserveID(prefix: String = "") -> (Int, String) {
        lock.withLock {
            let num = nextID
            nextID += 1
            return (num, prefix.isEmpty ? "\(num)" : "\(prefix)\(num)")
        }
    }

    func markNeedsRestart() -> UInt64 {
        lock.withLock {
            needsRestart = true
            if state == .handshaking || state == .turnRunning { state = .cancelling }
            return generation
        }
    }

    func stopIfGenerationMatches(_ expected: UInt64, graceMs: Int = 150) {
        let shouldStop = lock.withLock { generation == expected && process != nil && needsRestart }
        if shouldStop { stopSync(graceMs: graceMs, expectedGeneration: expected) }
    }

    func setTurnState(_ newState: StdioTransportState, action: String? = nil) {
        let snap = lock.withLock { () -> (Bool, Int, Bool)? in
            guard process != nil || newState == .disconnected else { return nil }
            state = newState
            return (process?.isRunning == true, pendingRPC.count, needsRestart)
        }
        if let action, let (alive, pending, restart) = snap {
            emit(action, childAlive: alive, pending: pending, needsRestart: restart, state: newState)
        }
    }

    func start(
        spec: CLILaunchSpec,
        key: String,
        cwd: URL? = nil,
        onLine: @escaping LineHandler,
        onExit: @escaping ExitHandler
    ) throws {
        let proc = Process()
        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: spec.executablePath)
        proc.arguments = spec.arguments
        proc.environment = spec.environment
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        if let cwd { proc.currentDirectoryURL = cwd }
        // A write to a child that just died must fail, not kill this process.
        _ = fcntl(inPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        proc.terminationHandler = { [weak self, weak proc] finished in
            guard let self, let proc else { return }
            let gen = self.lock.withLock { self.process === proc ? self.generation : 0 }
            if gen > 0 { self.handleProcessExit(proc, generation: gen, status: finished.terminationStatus) }
        }

        try proc.run()
        let pid = proc.processIdentifier
        let pgid: Int32 = (pid > 1 && setpgid(pid, pid) == 0) ? pid : 0

        let spawnedGen = lock.withLock { () -> UInt64 in
            self.generation += 1
            self.process = proc
            self.processGroupID = pgid
            self.stdinHandle = inPipe.fileHandleForWriting
            self.currentKey = key
            self.needsRestart = false
            self.onLine = onLine
            self.onExit = onExit
            self.state = .handshaking
            return self.generation
        }
        emit("StartSpawn", childAlive: true, pending: 0, needsRestart: false, state: .handshaking)

        let outHandle = outPipe.fileHandleForReading
        let errHandle = errPipe.fileHandleForReading
        let outThread = Thread { [weak self, weak proc] in
            var framing = JSONLineFraming()
            while true {
                let chunk = outHandle.availableData
                if chunk.isEmpty { break }
                for line in framing.append(chunk) {
                    guard let self, let proc else { continue }
                    guard let obj = try? JSONSerialization.jsonObject(with: line) as? JSON else {
                        self.onTrace?("NonJSONLine", ["bytes": line.count])
                        continue
                    }
                    let handler = self.lock.withLock { () -> LineHandler? in
                        guard self.process === proc, self.generation == spawnedGen else { return nil }
                        return self.onLine
                    }
                    handler?(obj, proc)
                }
            }
            if let self, let proc {
                self.handleProcessExit(proc, generation: spawnedGen, status: proc.isRunning ? -1 : proc.terminationStatus)
            }
        }
        outThread.name = "local.meetingme.\(label.lowercased()).stdout"
        outThread.qualityOfService = .userInitiated
        outThread.start()

        // Drain stderr continuously so verbose child output never deadlocks on a full pipe.
        DispatchQueue.global(qos: .utility).async {
            while !errHandle.availableData.isEmpty {}
        }
    }

    func markReady() {
        let ok = lock.withLock { () -> Bool in
            guard process != nil else { return false }
            state = .ready
            return true
        }
        if ok {
            emit("HandshakeOK", childAlive: true, pending: 0, needsRestart: false, state: .ready)
        }
    }

    func resolveRPC(id: String, result: Result<JSON, Error>) {
        let cont = lock.withLock { pendingRPC.removeValue(forKey: id) }
        cont?.resume(with: result)
    }

    func sendRPC(
        id: String,
        object: JSON,
        errorMessage: String? = nil
    ) async throws -> JSON {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                let status = lock.withLock { () -> Int in
                    if Task.isCancelled { return -1 }
                    guard let proc = process, proc.isRunning else { return 0 }
                    pendingRPC[id] = cont
                    return 1
                }
                if status == -1 {
                    cont.resume(throwing: CancellationError())
                    return
                }
                guard status == 1 else {
                    cont.resume(throwing: Failure(errorMessage ?? "\(label) is not running."))
                    return
                }
                sendRawJSON(object)
            }
        } onCancel: {
            let cont = lock.withLock { () -> CheckedContinuation<JSON, Error>? in
                needsRestart = true
                if state == .handshaking || state == .turnRunning {
                    state = .cancelling
                }
                return pendingRPC.removeValue(forKey: id)
            }
            cont?.resume(throwing: CancellationError())
        }
    }

    func sendRawJSON(_ object: JSON) {
        guard JSONSerialization.isValidJSONObject(object),
            var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
        else { return }
        data.append(0x0A)
        let handle = lock.withLock { stdinHandle }
        guard let handle else { return }
        writeQueue.async {
            try? handle.write(contentsOf: data)
        }
    }

    func stopSync(graceMs: Int = 400, expectedGeneration: UInt64? = nil, cleanup: (() -> Void)? = nil) {
        let (proc, pgid, stoppedGen, handle, rpcs, exitCB) = lock.withLock {
            () -> (Process?, Int32, UInt64, FileHandle?, [String: CheckedContinuation<JSON, Error>], ExitHandler?) in
            if let expectedGeneration, generation != expectedGeneration {
                return (nil, 0, generation, nil, [:], nil)
            }
            let p = process
            let g = processGroupID
            let gen = generation
            let h = stdinHandle
            let pending = pendingRPC
            let cb = onExit
            generation += 1
            process = nil
            processGroupID = 0
            stdinHandle = nil
            currentKey = ""
            needsRestart = false
            pendingRPC.removeAll()
            onLine = nil
            onExit = nil
            state = p == nil ? .disconnected : .stopping
            return (p, g, gen + 1, h, pending, cb)
        }
        if expectedGeneration != nil && proc == nil && rpcs.isEmpty { return }
        try? handle?.close()
        Self.terminateProcessTree(proc, pgid: pgid, graceMs: graceMs)
        cleanup?()
        lock.withLock {
            if process == nil && generation == stoppedGen { state = .disconnected }
        }
        let msg = "\(label) stopped."
        let err = Failure(msg)
        for (_, cont) in rpcs {
            cont.resume(throwing: err)
        }
        exitCB?(msg)
        emit("CompleteStop", childAlive: false, pending: 0, needsRestart: false, state: .disconnected)
    }

    private func handleProcessExit(_ exited: Process, generation expectedGen: UInt64, status: Int32) {
        let (owned, pgid, exitedGen, handle, rpcs, exitCB) = lock.withLock {
            () -> (Bool, Int32, UInt64, FileHandle?, [String: CheckedContinuation<JSON, Error>], ExitHandler?) in
            guard self.process === exited, self.generation == expectedGen else { return (false, 0, 0, nil, [:], nil) }
            let g = self.processGroupID
            self.generation += 1
            let newGen = self.generation
            self.process = nil
            self.processGroupID = 0
            let h = self.stdinHandle
            self.stdinHandle = nil
            self.currentKey = ""
            self.needsRestart = false
            let pending = self.pendingRPC
            self.pendingRPC.removeAll()
            let cb = self.onExit
            self.onLine = nil
            self.onExit = nil
            self.state = .stopping
            return (true, g, newGen, h, pending, cb)
        }
        guard owned else { return }
        try? handle?.close()
        Self.terminateProcessTree(exited, pgid: pgid, graceMs: 250)
        lock.withLock {
            if self.process == nil && self.generation == exitedGen { self.state = .disconnected }
        }
        let msg = "\(label) exited unexpectedly (code \(status))."
        let err = Failure(msg)
        for (_, cont) in rpcs {
            cont.resume(throwing: err)
        }
        exitCB?(msg)
        emit("StdoutEOF", childAlive: false, pending: 0, needsRestart: false, state: .disconnected)
    }

    private static func terminateProcessTree(_ proc: Process?, pgid: Int32, graceMs: Int) {
        let selfPGID = getpgrp()
        if pgid > 1 && pgid != selfPGID {
            _ = kill(-pgid, SIGTERM)
        }
        if let proc {
            CLIProcessTermination.terminateSync(proc, graceMs: graceMs)
        }
        if pgid > 1 && pgid != selfPGID && kill(-pgid, 0) == 0 {
            _ = kill(-pgid, SIGKILL)
        }
    }

    private func emit(
        _ action: String,
        childAlive: Bool,
        pending: Int,
        needsRestart: Bool,
        state: StdioTransportState
    ) {
        guard let onTrace else { return }
        onTrace(action, [
            "state": state.rawValue,
            "childAlive": childAlive,
            "pendingRPCs": min(pending, 2),
            "needsRestart": needsRestart,
        ])
    }
}
