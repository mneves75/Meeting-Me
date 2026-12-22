import Darwin
import Foundation

@_silgen_name("proc_listchildpids")
private func darwin_proc_listchildpids(_ ppid: Int32, _ buffer: UnsafeMutableRawPointer?, _ buffersize: Int32) -> Int32

struct CLIModelInfo: Equatable, Sendable, Identifiable {
    let id: String
    let displayName: String
    let supportsVision: Bool
    let isNonZDR: Bool
}

struct InferenceRequestOptions: Sendable {
    var reasoningEffort: String? = nil
    var imageDetail: ImageDetail = .auto
    var outputSchemaJSON: String? = nil
    var isProactiveWatch: Bool = false
}

struct CLILaunchSpec: Sendable, Equatable {
    let executablePath: String
    let arguments: [String]
    let environment: [String: String]
}

enum CLIExecutableResolver {
    static var standardSearchDirectories: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "\(home)/.nvm/current/bin",
            "\(home)/.bun/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/bin",
            "/usr/bin",
            "/bin",
        ]
    }

    static func expandTilde(_ raw: String) -> String {
        let trimmed = raw.clean
        guard !trimmed.isEmpty else { return "" }
        return (trimmed as NSString).expandingTildeInPath
    }

    static func isExecutableFile(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else {
            return false
        }
        return FileManager.default.isExecutableFile(atPath: path)
    }

    static func resolve(
        _ name: String,
        override: String = "",
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        let expandedOverride = expandTilde(override)
        if !expandedOverride.isEmpty {
            return isExecutableFile(expandedOverride) ? expandedOverride : nil
        }
        if name.contains("/") {
            let expanded = expandTilde(name)
            return isExecutableFile(expanded) ? expanded : nil
        }

        let fm = FileManager.default
        var candidates = [String]()
        if let pathEnv = environment["PATH"], !pathEnv.isEmpty {
            candidates.append(contentsOf: pathEnv.split(separator: ":").map(String.init))
        }
        for dir in standardSearchDirectories where !candidates.contains(dir) {
            candidates.append(dir)
        }
        for dir in candidates where !dir.isEmpty {
            let full = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: full), isExecutableFile(full) {
                return full
            }
        }
        return nil
    }

    static func enrichedEnvironment(
        base: [String: String] = ProcessInfo.processInfo.environment,
        extraEnv: [String: String] = [:]
    ) -> [String: String] {
        var env = base
        var parts = [String]()
        for dir in standardSearchDirectories {
            if !parts.contains(dir) { parts.append(dir) }
        }
        if let existing = base["PATH"], !existing.isEmpty {
            for item in existing.split(separator: ":").map(String.init) where !item.isEmpty && !parts.contains(item) {
                parts.append(item)
            }
        }
        env["PATH"] = parts.joined(separator: ":")
        for (k, v) in extraEnv {
            env[k] = v
        }
        return env
    }
}

enum CodexHomeResolver {
    struct Resolution: Equatable, Sendable {
        let path: String?
        let source: String
    }

    static func resolve(
        settings: Settings,
        timeoutSeconds: Double = 3.0,
        autoBinaryOverride: String? = nil,
        defaultHomeOverride: String? = nil
    ) -> Resolution {
        let custom = CLIExecutableResolver.expandTilde(settings.codexCustomHome)
        if !custom.isEmpty {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: custom, isDirectory: &isDir), isDir.boolValue {
                return Resolution(path: custom, source: "custom")
            }
            return Resolution(path: nil, source: "custom-missing")
        }
        if settings.codexUseAutoHome {
            let autoPath = autoBinaryOverride.map(CLIExecutableResolver.expandTilde)
                ?? CLIExecutableResolver.expandTilde("~/bin/codex-auto")
            if CLIExecutableResolver.isExecutableFile(autoPath),
                let resolved = runQuickCommand(executable: autoPath, arguments: ["home"], timeoutSeconds: timeoutSeconds)
            {
                let expanded = CLIExecutableResolver.expandTilde(resolved)
                var isDir: ObjCBool = false
                if !expanded.isEmpty, FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir),
                    isDir.boolValue
                {
                    return Resolution(path: expanded, source: "codex-auto")
                }
            }
        }
        let fallback = defaultHomeOverride.map(CLIExecutableResolver.expandTilde)
            ?? CLIExecutableResolver.expandTilde("~/.codex")
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: fallback, isDirectory: &isDir), isDir.boolValue {
            return Resolution(path: fallback, source: "default")
        }
        return Resolution(path: nil, source: "unset")
    }

    static func displayLabel(_ path: String?, in lang: AppLanguage = L10n.current) -> String {
        guard let path, !path.isEmpty else {
            return tr("默认", en: "default", fr: "défaut", es: "predeterminado", pt: "padrão", in: lang)
        }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    private static func runQuickCommand(executable: String, arguments: [String], timeoutSeconds: Double) -> String? {
        let proc = Process()
        let outPipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        proc.environment = CLIExecutableResolver.enrichedEnvironment()
        proc.standardOutput = outPipe
        // Discard stderr so verbose diagnostics can never fill the pipe buffer and deadlock.
        proc.standardError = FileHandle.nullDevice
        proc.standardInput = FileHandle.nullDevice

        final class OutBox: @unchecked Sendable {
            private let lock = NSLock()
            private var data = Data()
            func append(_ chunk: Data) {
                lock.lock()
                data.append(chunk)
                lock.unlock()
            }
            func string() -> String {
                lock.lock()
                defer { lock.unlock() }
                return String(decoding: data, as: UTF8.self)
            }
        }

        let box = OutBox()
        let done = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in done.signal() }
        do {
            try proc.run()
        } catch {
            return nil
        }

        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let chunk = outPipe.fileHandleForReading.readDataToEndOfFile()
            box.append(chunk)
            readGroup.leave()
        }

        let waitResult = done.wait(timeout: .now() + timeoutSeconds)
        if waitResult == .timedOut {
            CLIProcessTermination.terminateSync(proc, graceMs: 150)
            return nil
        }
        _ = readGroup.wait(timeout: .now() + 0.5)
        guard proc.terminationStatus == 0 else { return nil }
        let trimmed = box.string()
            .split(whereSeparator: \.isNewline)
            .map { String($0).clean }
            .last(where: { !$0.isEmpty })
        return trimmed
    }
}

enum PiModelPolicy {
    /// Splits `"provider/modelId"` on the FIRST `"/"` only so OpenRouter IDs like
    /// `"openrouter/~anthropic/claude-sonnet-latest"` stay intact.
    static func splitModelID(_ composite: String) -> (provider: String, modelId: String)? {
        let trimmed = composite.clean
        guard let slash = trimmed.firstIndex(of: "/") else { return nil }
        let provider = String(trimmed[..<slash]).clean
        let modelId = String(trimmed[trimmed.index(after: slash)...]).clean
        guard !provider.isEmpty, !modelId.isEmpty else { return nil }
        return (provider, modelId)
    }

    static func normalizedComposite(_ composite: String) -> String {
        guard let split = splitModelID(composite) else { return composite.clean }
        return "\(split.provider)/\(split.modelId)"
    }

    /// Names what is blocked: nothing here checks how long other providers keep data.
    static func blockLabel(in l: AppLanguage) -> String {
        tr("阻止 DeepSeek 和 OpenCode Go（non-ZDR）。不检查其他服务商", en: "Block DeepSeek and OpenCode Go (non-ZDR). Other providers are not checked", fr: "Bloquer DeepSeek et OpenCode Go (non-ZDR). Les autres fournisseurs ne sont pas vérifiés", es: "Bloquear DeepSeek y OpenCode Go (non-ZDR). Los demás proveedores no se comprueban", pt: "Bloquear DeepSeek e OpenCode Go (non-ZDR). Os outros provedores não são verificados", in: l)
    }

    static func isNonZDR(provider: String, modelId: String) -> Bool {
        let p = provider.lowercased()
        let m = modelId.lowercased()
        if p == "opencode-go" || p == "deepseek" {
            return true
        }
        if m.hasPrefix("deepseek/") || m.contains("deepseek-") {
            return p != "ollama" && p != "local" && p != "lmstudio"
        }
        return false
    }
}

enum CLIProcessTermination {
    static func childPIDs(of ppid: Int32) -> [Int32] {
        guard ppid > 0 else { return [] }
        let estimated = darwin_proc_listchildpids(ppid, nil, 0)
        guard estimated > 0 else { return [] }
        let capacity = Int(estimated) + 16
        var buf = [Int32](repeating: 0, count: capacity)
        let bytes = Int32(capacity * MemoryLayout<Int32>.stride)
        let actualCount = buf.withUnsafeMutableBytes { raw in
            darwin_proc_listchildpids(ppid, raw.baseAddress, bytes)
        }
        guard actualCount > 0 else { return [] }
        let count = min(Int(actualCount), capacity)
        return buf.prefix(count).filter { $0 > 0 }
    }

    static func descendantPIDs(of rootPID: Int32) -> [Int32] {
        var visited = Set<Int32>()
        var ordered = [Int32]()
        func walk(_ pid: Int32) {
            for child in childPIDs(of: pid) where visited.insert(child).inserted {
                walk(child)
                ordered.append(child)
            }
        }
        walk(rootPID)
        return ordered
    }

    static func terminateSync(_ process: Process, graceMs: Int = 400) {
        let rootPID = process.processIdentifier
        let descendants = rootPID > 0 ? descendantPIDs(of: rootPID) : []
        for pid in descendants {
            _ = kill(pid, SIGTERM)
        }
        if process.isRunning, rootPID > 0 {
            _ = kill(rootPID, SIGTERM)
        }
        let deadline = Date().addingTimeInterval(Double(graceMs) / 1000.0)
        while Date() < deadline {
            let rootAlive = process.isRunning
            let anyChildAlive = descendants.contains { kill($0, 0) == 0 }
            if !rootAlive && !anyChildAlive { break }
            usleep(2_000)
        }
        let remaining = Set(descendants + (rootPID > 0 ? descendantPIDs(of: rootPID) : []))
        for pid in remaining where kill(pid, 0) == 0 {
            _ = kill(pid, SIGKILL)
        }
        if process.isRunning, rootPID > 0 {
            _ = kill(rootPID, SIGKILL)
            let killDeadline = Date().addingTimeInterval(0.3)
            while process.isRunning && Date() < killDeadline {
                usleep(2_000)
            }
        }
    }
}

/// Thread-safe byte buffer that yields complete newline-delimited UTF-8 JSON lines
/// across arbitrary pipe chunk boundaries without losing multi-byte sequences.
struct JSONLineFraming: Sendable {
    private var buffer = Data()

    mutating func append(_ chunk: Data) -> [Data] {
        guard !chunk.isEmpty else { return [] }
        buffer.append(chunk)
        var lines = [Data]()
        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
            var line = buffer.subdata(in: buffer.startIndex..<newlineIndex)
            buffer.removeSubrange(buffer.startIndex...newlineIndex)
            if line.last == 0x0D {
                line.removeLast()
            }
            if !line.isEmpty {
                lines.append(line)
            }
        }
        return lines
    }

    mutating func reset() {
        buffer.removeAll(keepingCapacity: false)
    }
}

/// Shared tolerant JSON object extractor used by ConceptWatchGate and ScreenInsightCandidate.
enum JSONObjectExtractor {
    static func extract(from raw: String) -> String {
        var text = raw.clean
        if text.hasPrefix("```") {
            let lines = text.components(separatedBy: "\n")
            if lines.count >= 2 {
                let inner = lines.dropFirst().prefix(while: { !$0.clean.hasPrefix("```") })
                text = inner.joined(separator: "\n").clean
            }
        }
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start <= end else {
            return text
        }
        return String(text[start...end])
    }
}

/// Shared error text sanitizer so upstream stack traces or credentials never pollute UI banners.
enum CLIErrorSanitizer {
    static func sanitize(_ raw: String?, fallback: String) -> String {
        guard let raw else { return fallback }
        var text = raw.clean
        guard !text.isEmpty else { return fallback }
        if let stackIdx = text.range(of: "\n    at ") {
            text = String(text[..<stackIdx.lowerBound]).clean
        }
        text = text.replacingOccurrences(
            of: #"(?i)(bearer\s+)[^\s;,"']+"#,
            with: "$1[redacted]",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: #"(?i)((?:x-api-key|x-goog-api-key|api[_-]?key)\s*[:=]\s*)[^\s;,"']+"#,
            with: "$1[redacted]",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: #"(sk-[^\s;,"']{12,})"#,
            with: "[redacted]",
            options: .regularExpression
        )
        if text.count > 360 {
            text = String(text.prefix(360)) + "…"
        }
        return text
    }
}

@MainActor final class CLIRuntimeManager {
    static let shared = CLIRuntimeManager()

    let codex = CodexAppServerClient()
    let pi = PiRPCClient()

    private init() {}

    func shutdownAll() async {
        await codex.stop()
        await pi.stop()
    }

    func shutdownAllSync() {
        codex.stopSync()
        pi.stopSync()
    }
}
