import CryptoKit
import Darwin
import Foundation

public enum LocalWorkerSlot: String, Sendable {
    case embedding
    case rerank
    case translation
}

public struct LocalTranslationSpec: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var displayName: String
    public var localFileName: String
    public var downloadURL: String
    public var expectedBytes: Int64
    public var sha256: String

    public init(
        id: String,
        displayName: String,
        localFileName: String,
        downloadURL: String,
        expectedBytes: Int64,
        sha256: String
    ) {
        self.id = id
        self.displayName = displayName
        self.localFileName = localFileName
        self.downloadURL = downloadURL
        self.expectedBytes = expectedBytes
        self.sha256 = sha256
    }

    public static let hyMT3Small = LocalTranslationSpec(
        id: "hy-mt3-1.8b-q4",
        displayName: "Hy-MT3 1.8B (Q4_K_M)",
        localFileName: "Hy-MT3-1.8B-Q4_K_M.gguf",
        downloadURL: "https://huggingface.co/tencent/Hy-MT3-1.8B-GGUF/resolve/main/Hy-MT3-1.8B-Q4_K_M.gguf",
        expectedBytes: 1_348_432_160,
        sha256: "bae6e591103654ff43ef0de7d1492f6e6df1f955505f6bb2cc52e86fc399a942"
    )
}

/// Downloads and supervises lightweight standalone `llama-server` child processes (Route A)
/// and single-file `.gguf` models under `~/Meeting Me/`. Zero Python or `uv` required.
public actor LocalServerHost {
    public static let shared = LocalServerHost()

    public let runtimeRoot: URL
    public let embeddingModelsRoot: URL
    public let rerankModelsRoot: URL
    public let translationModelsRoot: URL
    public var idleTimeoutSeconds: TimeInterval = 300

    private struct RunningWorker {
        var process: Process
        var errPipe: Pipe
        var modelPath: String
        var port: Int
        var lastUsed: Date
        var idleTask: Task<Void, Never>?
    }

    private var workers = [LocalWorkerSlot: RunningWorker]()
    private var startingTasks = [LocalWorkerSlot: Task<URL, Error>]()

    // Synchronously accessible registry so NSApplication.applicationWillTerminate
    // can guarantee zero orphaned `llama-server` processes even on immediate exit.
    private let syncLock = NSLock()
    private nonisolated(unsafe) var syncTracked = [LocalWorkerSlot: (process: Process, errPipe: Pipe)]()

    private nonisolated func registerSyncProcess(_ process: Process, errPipe: Pipe, for slot: LocalWorkerSlot) {
        syncLock.lock()
        syncTracked[slot] = (process, errPipe)
        syncLock.unlock()
    }

    private nonisolated func unregisterSyncProcess(for slot: LocalWorkerSlot, matching process: Process? = nil) {
        syncLock.lock()
        if let existing = syncTracked[slot], process == nil || existing.process === process {
            syncTracked.removeValue(forKey: slot)
        }
        syncLock.unlock()
    }

    /// Synchronously terminates all active `llama-server` worker processes.
    /// Safe to invoke from `NSApplicationDelegate.applicationWillTerminate`.
    public nonisolated func shutdownAllSync() {
        syncLock.lock()
        let snapshot = Array(syncTracked.values)
        syncTracked.removeAll()
        syncLock.unlock()
        for entry in snapshot {
            entry.errPipe.fileHandleForReading.readabilityHandler = nil
            if entry.process.isRunning {
                entry.process.terminate()
            }
        }
        let deadline = Date().addingTimeInterval(0.4)
        for entry in snapshot {
            while entry.process.isRunning && Date() < deadline {
                usleep(20_000)
            }
            if entry.process.isRunning {
                kill(entry.process.processIdentifier, SIGKILL)
            }
        }
    }

    public init(baseRoot: URL? = nil) {
        let base = baseRoot ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Meeting Me", isDirectory: true)
        self.runtimeRoot = base.appendingPathComponent("Runtime/embedding", isDirectory: true)
        self.embeddingModelsRoot = base.appendingPathComponent("Models/Embedding", isDirectory: true)
        self.rerankModelsRoot = base.appendingPathComponent("Models/Rerank", isDirectory: true)
        self.translationModelsRoot = base.appendingPathComponent("Models/Translation", isDirectory: true)
    }

    public var serverBinaryURL: URL {
        runtimeRoot.appendingPathComponent("llama-server")
    }

    public func isRuntimeInstalled() -> Bool {
        FileManager.default.isExecutableFile(atPath: serverBinaryURL.path)
    }

    public func embeddingModelURL(for spec: EmbeddingModelSpec) -> URL? {
        guard let fileName = spec.localFileName, !fileName.isEmpty else { return nil }
        return embeddingModelsRoot.appendingPathComponent(fileName)
    }

    public func rerankModelURL(for spec: LocalRerankerSpec) -> URL {
        rerankModelsRoot.appendingPathComponent(spec.localFileName)
    }

    public func translationModelURL(for spec: LocalTranslationSpec) -> URL {
        translationModelsRoot.appendingPathComponent(spec.localFileName)
    }

    public func isEmbeddingModelInstalled(_ spec: EmbeddingModelSpec) -> Bool {
        guard let url = embeddingModelURL(for: spec) else { return false }
        return isValidModelFile(at: url, expectedMinBytes: 1_000_000)
    }

    public func isRerankModelInstalled(_ spec: LocalRerankerSpec) -> Bool {
        isValidModelFile(at: rerankModelURL(for: spec), expectedMinBytes: 1_000_000)
    }

    public func isTranslationModelInstalled(_ spec: LocalTranslationSpec) -> Bool {
        isValidModelFile(at: translationModelURL(for: spec), expectedMinBytes: 1_000_000)
    }

    public func isValidModelFile(at url: URL, expectedMinBytes: Int64 = 1_000_000) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return size >= expectedMinBytes
    }

    private func trashOrRemove(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        } catch {
            try FileManager.default.removeItem(at: url)
        }
    }

    public func removeEmbeddingModel(_ spec: EmbeddingModelSpec) throws {
        guard let url = embeddingModelURL(for: spec) else { return }
        if workers[.embedding]?.modelPath == url.path { stop(.embedding) }
        try trashOrRemove(url)
    }

    public func removeRerankModel(_ spec: LocalRerankerSpec) throws {
        let url = rerankModelURL(for: spec)
        if workers[.rerank]?.modelPath == url.path { stop(.rerank) }
        try trashOrRemove(url)
    }

    public func removeTranslationModel(_ spec: LocalTranslationSpec) throws {
        let url = translationModelURL(for: spec)
        if workers[.translation]?.modelPath == url.path { stop(.translation) }
        try trashOrRemove(url)
    }

    public struct ReleaseAssetSelection: Equatable, Sendable {
        public var tagName: String
        public var assetName: String
        public var downloadURL: URL
        public var sizeBytes: Int64
        public var sha256: String?
    }

    /// Scans recent `ggml-org/llama.cpp` releases and selects the first release that carries
    /// a macOS binary archive (skipping non-binary tags such as `v1.1.1`).
    public nonisolated static func selectMacOSReleaseAsset(
        from releasesData: Data,
        archToken: String
    ) throws -> ReleaseAssetSelection {
        let releases: [[String: Any]]
        if let arr = try JSONSerialization.jsonObject(with: releasesData) as? [[String: Any]] {
            releases = arr
        } else if let obj = try JSONSerialization.jsonObject(with: releasesData) as? [String: Any] {
            releases = [obj]
        } else {
            throw RAGError.downloadFailed("Unexpected GitHub releases payload for llama.cpp.")
        }

        for release in releases {
            if (release["draft"] as? Bool) == true { continue }
            let tag = release["tag_name"] as? String ?? "latest"
            guard let assets = release["assets"] as? [[String: Any]] else { continue }
            let match = assets.first(where: { asset in
                guard let name = (asset["name"] as? String)?.lowercased() else { return false }
                let isArchive = name.hasSuffix(".tar.gz") || name.hasSuffix(".zip")
                let isLlama = name.hasPrefix("llama-")
                return isArchive && isLlama && name.contains(archToken)
            }) ?? assets.first(where: { asset in
                guard let name = (asset["name"] as? String)?.lowercased() else { return false }
                return (name.hasSuffix(".tar.gz") || name.hasSuffix(".zip")) && name.contains(archToken)
            })
            if let asset = match,
                let assetName = asset["name"] as? String,
                let dlStr = asset["browser_download_url"] as? String,
                let dlURL = URL(string: dlStr)
            {
                let size = (asset["size"] as? NSNumber)?.int64Value ?? 0
                let rawDigest = asset["digest"] as? String
                let sha = rawDigest?.lowercased().hasPrefix("sha256:") == true
                    ? String(rawDigest!.dropFirst("sha256:".count)).lowercased()
                    : nil
                return ReleaseAssetSelection(
                    tagName: tag,
                    assetName: assetName,
                    downloadURL: dlURL,
                    sizeBytes: size,
                    sha256: sha
                )
            }
        }
        throw RAGError.downloadFailed("No \(archToken) binary archive found in recent ggml-org/llama.cpp releases.")
    }

    /// Downloads the latest official arm64 Metal `llama-server` release from `ggml-org/llama.cpp`.
    public func installRuntime(onProgress: (@Sendable (Double, String) -> Void)? = nil) async throws {
        if isRuntimeInstalled() {
            onProgress?(1.0, "llama-server ready")
            return
        }
        onProgress?(0.02, "Checking latest llama.cpp macOS release...")
        let releasesAPI = URL(string: "https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=15")!
        var req = URLRequest(url: releasesAPI)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("MeetingMe/2.0", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 30

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw RAGError.downloadFailed("Could not query ggml-org/llama.cpp releases from GitHub (HTTP \(code)).")
        }

        let archToken = {
            #if arch(arm64)
                return "macos-arm64"
            #else
                return "macos-x64"
            #endif
        }()
        let selection = try Self.selectMacOSReleaseAsset(from: data, archToken: archToken)

        let stagingDir = FileManager.default.temporaryDirectory.appendingPathComponent("MeetingMeLlama-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        let archiveURL = stagingDir.appendingPathComponent(selection.assetName)
        onProgress?(0.06, "Downloading llama-server (\(selection.tagName))...")
        try await downloadFile(
            from: selection.downloadURL,
            to: archiveURL,
            expectedBytes: selection.sizeBytes,
            expectedSHA256: selection.sha256
        ) { frac, written, total in
            let byteStr = Self.formatBytePair(written, total)
            onProgress?(0.06 + frac * 0.80, "Downloading llama-server (\(selection.tagName)) · \(byteStr)")
        }

        onProgress?(0.88, "Extracting & verifying llama-server...")
        let extractDir = stagingDir.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
        if selection.assetName.lowercased().hasSuffix(".zip") {
            try runShellTool("/usr/bin/ditto", ["-xk", archiveURL.path, extractDir.path])
        } else {
            try runShellTool("/usr/bin/tar", ["-xzf", archiveURL.path, "-C", extractDir.path])
        }

        // Locate extracted `llama-server` and copy it along with its sibling `.dylib` / `.metallib` files.
        guard let foundServer = findFile(named: "llama-server", under: extractDir) else {
            throw RAGError.downloadFailed("Extracted archive did not contain llama-server.")
        }
        let sourceDir = foundServer.deletingLastPathComponent()

        try FileManager.default.createDirectory(at: runtimeRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let siblings = (try? FileManager.default.contentsOfDirectory(at: sourceDir, includingPropertiesForKeys: nil)) ?? []
        for file in siblings {
            let name = file.lastPathComponent
            let shouldKeep = name == "llama-server" || name.hasSuffix(".dylib") || name.hasSuffix(".metallib") || name.hasSuffix(".metal")
            guard shouldKeep else { continue }
            let dst = runtimeRoot.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: dst.path) {
                try? FileManager.default.removeItem(at: dst)
            }
            try FileManager.default.copyItem(at: file, to: dst)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: serverBinaryURL.path)
        _ = try? runShellTool("/usr/bin/xattr", ["-dr", "com.apple.quarantine", runtimeRoot.path])
        guard isRuntimeInstalled() else {
            throw RAGError.runtimeNotInstalled("llama-server installation failed verification.")
        }
        onProgress?(1.0, "llama-server ready")
    }

    public func downloadEmbeddingModel(
        _ spec: EmbeddingModelSpec, onProgress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws {
        try await downloadModel(
            spec.downloadURL, to: embeddingModelURL(for: spec), named: spec.localFileName ?? spec.displayName,
            bytes: spec.expectedBytes ?? 0, sha256: spec.sha256, onProgress)
    }

    public func downloadRerankModel(
        _ spec: LocalRerankerSpec, onProgress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws {
        try await downloadModel(
            spec.downloadURL, to: rerankModelURL(for: spec), named: spec.localFileName, bytes: spec.expectedBytes,
            sha256: spec.sha256, onProgress)
    }

    public func downloadTranslationModel(
        _ spec: LocalTranslationSpec, onProgress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws {
        try await downloadModel(
            spec.downloadURL, to: translationModelURL(for: spec), named: spec.localFileName, bytes: spec.expectedBytes,
            sha256: spec.sha256, isInstalled: isTranslationModelInstalled(spec), onProgress)
    }

    /// Installs the llama-server runtime first when it is missing.
    private func downloadModel(
        _ address: String?, to destination: URL?, named name: String, bytes: Int64, sha256: String?,
        isInstalled: Bool = false, _ onProgress: (@Sendable (Double, String) -> Void)?
    ) async throws {
        guard let url = address.flatMap(URL.init(string:)), let destination else {
            throw RAGError.invalidConfiguration("Invalid download URL for \(name).")
        }
        var start = 0.02, prefix = ""
        if !isRuntimeInstalled() {
            try await installRuntime { fraction, message in onProgress?(fraction * 0.15, "Step 1/2 · \(message)") }
            start = 0.16
            prefix = "Step 2/2 · "
        }
        if !isInstalled {
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            let label = "\(prefix)Downloading \(name)"
            onProgress?(start, label + "...")
            try await downloadFile(from: url, to: destination, expectedBytes: bytes, expectedSHA256: sha256) {
                [start] fraction, written, total in
                onProgress?(start + fraction * (1 - start), "\(label) · \(Self.formatBytePair(written, total))")
            }
        }
        onProgress?(1.0, "Model verified and ready")
    }

    /// Ensures the requested `llama-server` worker slot is running for `modelPath` and returns its base URL.
    public func ensureRunning(slot: LocalWorkerSlot, modelPath: String) async throws -> URL {
        guard isRuntimeInstalled() else {
            throw RAGError.runtimeNotInstalled("Local llama-server runtime is not installed. Download the model in Settings.")
        }
        guard FileManager.default.fileExists(atPath: modelPath) else {
            throw RAGError.modelNotInstalled("Local GGUF model not found at \(modelPath).")
        }

        if var existing = workers[slot],
            existing.modelPath == modelPath,
            existing.process.isRunning
        {
            existing.lastUsed = Date()
            existing.idleTask?.cancel()
            existing.idleTask = scheduleIdleUnload(for: slot)
            workers[slot] = existing
            return URL(string: "http://127.0.0.1:\(existing.port)")!
        }

        // Coalesce concurrent startup calls for the same slot across actor suspension points.
        if let inflight = startingTasks[slot] {
            let url = try await inflight.value
            if let current = workers[slot], current.modelPath == modelPath, current.process.isRunning {
                return url
            }
        }

        stop(slot)

        let startTask = Task<URL, Error> {
            let port = try self.pickFreeLoopbackPort()
            let proc = Process()
            proc.executableURL = self.serverBinaryURL
            proc.currentDirectoryURL = self.runtimeRoot
            var args = [
                "-m", modelPath,
                "--host", "127.0.0.1",
                "--port", String(port),
                "--n-gpu-layers", "99",
                "--no-webui",
            ]
            switch slot {
            case .embedding:
                args += ["--embedding", "--ctx-size", "8192", "--batch-size", "8192", "--ubatch-size", "4096"]
            case .rerank:
                args += ["--reranking", "--ctx-size", "4096", "--batch-size", "4096", "--ubatch-size", "2048"]
            case .translation:
                args += [
                    "--jinja",
                    "--ctx-size", "2048",
                    "--parallel", "1",
                    "--batch-size", "1024",
                    "--ubatch-size", "512",
                ]
            }
            proc.arguments = args
            proc.standardOutput = FileHandle.nullDevice
            let errPipe = Pipe()
            proc.standardError = errPipe

            try proc.run()
            self.registerSyncProcess(proc, errPipe: errPipe, for: slot)

            let baseURL = URL(string: "http://127.0.0.1:\(port)")!
            let deadline = Date().addingTimeInterval(35)
            var ready = false
            do {
                while Date() < deadline {
                    try Task.checkCancellation()
                    if !proc.isRunning {
                        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                        let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        self.unregisterSyncProcess(for: slot, matching: proc)
                        throw RAGError.embeddingFailed("llama-server exited early (\(proc.terminationStatus)): \(errText.suffix(300))")
                    }
                    if await self.checkHealth(baseURL: baseURL) {
                        ready = true
                        break
                    }
                    try await Task.sleep(for: .milliseconds(150))
                }
            } catch {
                errPipe.fileHandleForReading.readabilityHandler = nil
                if proc.isRunning { proc.terminate() }
                self.unregisterSyncProcess(for: slot, matching: proc)
                throw error
            }
            guard ready else {
                errPipe.fileHandleForReading.readabilityHandler = nil
                if proc.isRunning { proc.terminate() }
                self.unregisterSyncProcess(for: slot, matching: proc)
                throw RAGError.embeddingFailed("llama-server timed out while loading model.")
            }

            // Drain stderr asynchronously so pipe buffer never blocks long-running workers.
            errPipe.fileHandleForReading.readabilityHandler = { handle in
                _ = handle.availableData
            }

            self.commitRunningWorker(
                slot: slot,
                worker: RunningWorker(
                    process: proc,
                    errPipe: errPipe,
                    modelPath: modelPath,
                    port: port,
                    lastUsed: Date(),
                    idleTask: self.scheduleIdleUnload(for: slot)
                )
            )
            return baseURL
        }

        startingTasks[slot] = startTask
        defer { startingTasks.removeValue(forKey: slot) }
        return try await startTask.value
    }

    private func commitRunningWorker(slot: LocalWorkerSlot, worker: RunningWorker) {
        if let prev = workers.removeValue(forKey: slot) {
            prev.idleTask?.cancel()
            prev.errPipe.fileHandleForReading.readabilityHandler = nil
            if prev.process.isRunning { prev.process.terminate() }
        }
        workers[slot] = worker
    }

    public func stop(_ slot: LocalWorkerSlot) {
        startingTasks.removeValue(forKey: slot)?.cancel()
        if let worker = workers.removeValue(forKey: slot) {
            worker.idleTask?.cancel()
            worker.errPipe.fileHandleForReading.readabilityHandler = nil
            if worker.process.isRunning {
                worker.process.terminate()
            }
            unregisterSyncProcess(for: slot, matching: worker.process)
        } else {
            unregisterSyncProcess(for: slot)
        }
    }

    public func shutdownAll() {
        stop(.embedding)
        stop(.rerank)
        stop(.translation)
    }

    private func scheduleIdleUnload(for slot: LocalWorkerSlot) -> Task<Void, Never> {
        let timeout = idleTimeoutSeconds
        return Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            await self?.unloadIfIdle(slot: slot)
        }
    }

    private func unloadIfIdle(slot: LocalWorkerSlot) {
        guard let worker = workers[slot] else { return }
        if Date().timeIntervalSince(worker.lastUsed) >= idleTimeoutSeconds - 1 {
            stop(slot)
        }
    }

    private func checkHealth(baseURL: URL) async -> Bool {
        var req = URLRequest(url: baseURL.appendingPathComponent("health"))
        req.timeoutInterval = 1.5
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
            let http = resp as? HTTPURLResponse
        else { return false }
        return http.statusCode == 200
    }

    private func pickFreeLoopbackPort() throws -> Int {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw RAGError.embeddingFailed("Could not allocate local socket") }
        defer { Darwin.close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else { throw RAGError.embeddingFailed("Could not bind loopback port") }
        var assigned = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &assigned) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &len)
            }
        }
        guard nameRes == 0 else { throw RAGError.embeddingFailed("Could not resolve loopback port") }
        return Int(UInt16(bigEndian: assigned.sin_port))
    }

    private func runShellTool(_ path: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        // Drain stderr before waiting to avoid pipe-buffer deadlocks on verbose tools.
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let msg = String(data: errData, encoding: .utf8) ?? ""
            throw RAGError.downloadFailed("\(URL(fileURLWithPath: path).lastPathComponent) failed: \(msg.prefix(200))")
        }
    }

    private func findFile(named target: String, under root: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return nil
        }
        while let url = enumerator.nextObject() as? URL {
            if url.lastPathComponent == target { return url }
        }
        return nil
    }

    private static func formatBytePair(_ written: Int64, _ total: Int64) -> String {
        let w = ByteCountFormatter.string(fromByteCount: written, countStyle: .file)
        guard total > 0 else { return w }
        let t = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
        let pct = Int(min(100, Double(written) / Double(total) * 100.0))
        return "\(w) / \(t) (\(pct)%)"
    }

    private func downloadFile(
        from remoteURL: URL,
        to destination: URL,
        expectedBytes: Int64 = 0,
        expectedSHA256: String?,
        onProgress: (@Sendable (Double, Int64, Int64) -> Void)?
    ) async throws {
        let partURL = destination.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: partURL)
        var movedToFinal = false
        defer {
            if !movedToFinal {
                try? FileManager.default.removeItem(at: partURL)
            }
        }

        var req = URLRequest(url: remoteURL)
        req.setValue("MeetingMe/2.0", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 300

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw RAGError.downloadFailed("Download failed (HTTP \(code)) for \(remoteURL.lastPathComponent).")
        }

        let totalExpected = http.expectedContentLength > 0 ? http.expectedContentLength : expectedBytes
        FileManager.default.createFile(atPath: partURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: partURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        var buffer = Data()
        buffer.reserveCapacity(131_072)
        var totalWritten: Int64 = 0
        var lastReport = Date.distantPast

        for try await byte in bytes {
            try Task.checkCancellation()
            buffer.append(byte)
            if buffer.count >= 65_536 {
                hasher.update(data: buffer)
                try handle.write(contentsOf: buffer)
                totalWritten += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                let now = Date()
                if now.timeIntervalSince(lastReport) >= 0.15 {
                    lastReport = now
                    let frac = totalExpected > 0 ? min(0.99, Double(totalWritten) / Double(totalExpected)) : 0
                    onProgress?(frac, totalWritten, totalExpected)
                }
            }
        }
        if !buffer.isEmpty {
            hasher.update(data: buffer)
            try handle.write(contentsOf: buffer)
            totalWritten += Int64(buffer.count)
        }
        try handle.close()

        let actualHash = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        if let expected = expectedSHA256?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            !expected.isEmpty,
            actualHash != expected
        {
            try? FileManager.default.removeItem(at: partURL)
            throw RAGError.downloadFailed("SHA-256 verification failed for \(destination.lastPathComponent).")
        }

        if FileManager.default.fileExists(atPath: destination.path) {
            try? FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: partURL, to: destination)
        movedToFinal = true
        onProgress?(1.0, totalWritten, totalExpected > 0 ? totalExpected : totalWritten)
    }
}
