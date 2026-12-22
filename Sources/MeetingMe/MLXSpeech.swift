import Foundation

enum LocalModel: String, CaseIterable, Identifiable {
    case nemotron = "MLX-Nemotron-3.5-8bit"
    case small = "Qwen3-ASR-0.6B-8bit"
    case large = "Qwen3-ASR-1.7B-8bit"
    var id: String { rawValue }
    var folder: URL { Nemo.root.appendingPathComponent(rawValue) }
    var bytes: Int {
        switch self {
        case .nemotron: return 755598923
        case .small: return 1006229426
        case .large: return 2463307541
        }
    }
    var installed: Bool {
        let files =
            self == .nemotron
            ? ["config.json", "tokenizer.model", "vocab.txt"]
            : [
                "config.json", "merges.txt", "vocab.json", "tokenizer_config.json", "preprocessor_config.json",
                "chat_template.json", "generation_config.json", "model.safetensors.index.json",
            ]
        let weights = folder.appendingPathComponent("model.safetensors")
        return FileManager.default.isExecutableFile(atPath: MLXSpeech.python.path)
            && (try? weights.resourceValues(forKeys: [.fileSizeKey]).fileSize) == bytes
            && files.allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }
    var downloadedBytes: Int {
        let partial = folder.appendingPathComponent("model.safetensors.part")
        if let count = try? partial.resourceValues(forKeys: [.fileSizeKey]).fileSize, count > 0 {
            return count
        }
        let finalFile = folder.appendingPathComponent("model.safetensors")
        return (try? finalFile.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }
    var downloadFraction: Double {
        let count = downloadedBytes
        guard count > 0 else { return 0 }
        return min(1, Double(count) / Double(bytes))
    }
}
extension ASR {
    var localModel: LocalModel? {
        switch self {
        case .mlx: return .nemotron
        case .qwenSmall: return .small
        case .qwenLarge: return .large
        default: return nil
        }
    }
}

/// Keep Python and Metal optional. A failed worker cannot terminate the app.
/// Serialize one request and one response per frame across both recognizers.
actor MLXSpeech {
    static let shared = MLXSpeech()
    private static let small = MLXSpeech()
    private static let large = MLXSpeech()
    static func worker(_ model: LocalModel) -> MLXSpeech {
        switch model {
        case .nemotron: return shared
        case .small: return small
        case .large: return large
        }
    }
    static let python = Nemo.root.deletingLastPathComponent().appendingPathComponent("Runtime/mlx/bin/python")
    static var installed: Bool { LocalModel.nemotron.installed }
    private static let syncLock = NSLock()
    private nonisolated(unsafe) static var activeProcesses = [ObjectIdentifier: Process]()

    private nonisolated static func trackProcess(_ p: Process, key: ObjectIdentifier) {
        syncLock.lock()
        activeProcesses[key] = p
        syncLock.unlock()
    }

    private nonisolated static func untrackProcess(key: ObjectIdentifier, matching p: Process? = nil) {
        syncLock.lock()
        if let existing = activeProcesses[key], p == nil || existing === p {
            activeProcesses.removeValue(forKey: key)
        }
        syncLock.unlock()
    }

    /// Synchronously terminates all running `mlx_worker.py` child processes on app quit.
    nonisolated static func unloadAllSync() {
        syncLock.lock()
        let procs = Array(activeProcesses.values)
        activeProcesses.removeAll()
        syncLock.unlock()
        for p in procs where p.isRunning {
            p.terminate()
        }
        let deadline = Date().addingTimeInterval(0.4)
        for p in procs {
            while p.isRunning && Date() < deadline {
                usleep(20_000)
            }
            if p.isRunning {
                kill(p.processIdentifier, SIGKILL)
            }
        }
    }

    private var loaded: LocalModel?
    private var process: Process?
    private var input: FileHandle?, output: FileHandle?

    func unload(_ model: LocalModel? = nil) {
        guard model == nil || model == loaded else { return }
        try? input?.close()
        if let p = process {
            if p.isRunning { p.terminate() }
            Self.untrackProcess(key: ObjectIdentifier(self), matching: p)
        }
        process = nil; input = nil; output = nil; loaded = nil
    }
    func warm(_ model: LocalModel = .nemotron) throws {
        _ = try call("", "ready", model: model)
    }
    private func start(_ model: LocalModel) throws {
        if loaded == model && process?.isRunning == true { return }
        unload()
        guard model.installed else { throw Failure(tr("请在转录设置中下载 ", en: "Download in Speech Settings: ", fr: "Télécharge dans Dictée : ", es: "Descarga en Voz: ", pt: "Baixe nos ajustes de fala: ") + model.rawValue) }
        let p = Process(), stdin = Pipe(), stdout = Pipe()
        let script =
            Bundle.main.url(forResource: "mlx_worker", withExtension: "py")
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
                "Resources/mlx_worker.py")
        p.executableURL = Self.python; p.arguments = ["-u", script.path, model.folder.path]
        p.environment = ProcessInfo.processInfo.environment.merging([
            "HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1", "PYTHONDONTWRITEBYTECODE": "1",
        ]) { _, v in v }
        p.standardInput = stdin; p.standardOutput = stdout; p.standardError = FileHandle.nullDevice
        try p.run()
        Self.trackProcess(p, key: ObjectIdentifier(self))
        input = stdin.fileHandleForWriting; output = stdout.fileHandleForReading
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let fd = stdin.fileHandleForWriting.fileDescriptor
        guard fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) != -1 else {
            p.terminate()
            Self.untrackProcess(key: ObjectIdentifier(self), matching: p)
            throw Failure(tr("无法配置 MLX 通信", en: "Could not configure MLX pipe", fr: "Impossible de configurer la communication MLX", es: "No se pudo configurar la comunicación MLX", pt: "Não foi possível configurar o canal do MLX"))
        }
        process = p; loaded = model
    }
    private func send(_ request: Data, to fd: Int32) throws {
        // An unresponsive worker must not strand both audio tracks on a full pipe.
        let deadline = ProcessInfo.processInfo.systemUptime + 30
        try request.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < raw.count {
                try Task.checkCancellation()
                guard ProcessInfo.processInfo.systemUptime < deadline else { throw Failure(tr("MLX 写入超时", en: "MLX write timed out", fr: "Délai d'écriture MLX dépassé", es: "Tiempo de escritura MLX agotado", pt: "Tempo esgotado ao gravar no MLX")) }
                var ready = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                let result = poll(&ready, 1, 250)
                if result == 0 || (result < 0 && errno == EINTR) { continue }
                guard result > 0, ready.revents & Int16(POLLOUT) != 0 else { throw Failure(tr("MLX 连接中断", en: "MLX pipe disconnected", fr: "Connexion MLX interrompue", es: "Conexión MLX interrumpida", pt: "Canal do MLX desconectado")) }
                let n = Darwin.write(fd, base.advanced(by: sent), raw.count - sent)
                if n < 0 && (errno == EAGAIN || errno == EINTR) { continue }
                guard n > 0 else { throw Failure(tr("无法向 MLX 发送音频", en: "Could not send audio to MLX", fr: "Impossible d'envoyer l'audio à MLX", es: "No se pudo enviar audio a MLX", pt: "Não foi possível enviar o áudio ao MLX")) }
                sent += n
            }
        }
    }
    func call(
        _ id: String, _ action: String, _ value: String = "", model: LocalModel = .nemotron, language: String = ""
    ) throws -> String {
        if action == "discard" && (loaded != model || process?.isRunning != true) { return "" }
        try start(model)
        guard let input, let output else { throw Failure(tr("MLX 未启动", en: "MLX worker not running", fr: "Processus MLX non démarré", es: "Proceso MLX no iniciado", pt: "O processo do MLX não está em execução")) }
        var response = Data()
        do {
            var request = try encoded([
                "id": id, "action": action, "language": action == "open" ? value : language,
                "data": action == "open" ? "" : value,
            ])
            request.append(10)
            try send(request, to: input.fileDescriptor)
            while !response.contains(10) {
                var fd = pollfd(fd: output.fileDescriptor, events: Int16(POLLIN), revents: 0)
                guard poll(&fd, 1, 30000) > 0 else { throw Failure(tr("MLX 响应超时", en: "MLX response timed out", fr: "Délai de réponse MLX dépassé", es: "Tiempo de respuesta MLX agotado", pt: "Tempo esgotado ao aguardar a resposta do MLX")) }
                let part = output.availableData
                guard !part.isEmpty, response.count < 1024 * 1024 else { throw Failure(tr("MLX 进程已停止，请检查运行环境或重新安装", en: "MLX worker stopped. Check the runtime or reinstall.", fr: "Le processus MLX s'est arrêté. Vérifie l'environnement ou réinstalle.", es: "El proceso MLX se detuvo. Revisa el entorno o reinstala.", pt: "O processo do MLX parou. Verifique o ambiente de execução ou reinstale.")) }
                response.append(part)
            }
        } catch {
            unload()
            throw error
        }
        let json = try object(response)
        if let error = json["error"] as? String { throw Failure("MLX · " + error) }
        return json["delta"] as? String ?? ""
    }
    static func run(_ frames: AsyncStream<Frame>, _ language: String, _ emit: @escaping Emit) async throws {
        let id = UUID().uuidString
        defer { Task { _ = try? await shared.call(id, "discard") } }
        var start: Double?, text = "", quiet = 0
        _ = try await shared.call(id, "open", language)
        for await frame in frames {
            try Task.checkCancellation()
            let voiced = frame.data.level > 0.0008
            if start == nil && voiced { start = frame.start }
            guard let time = start else { continue }
            quiet = voiced ? 0 : quiet + frame.data.count
            let delta = try await shared.call(id, "audio", frame.data.base64EncodedString())
            text += delta
            if quiet >= 25600 || frame.end - time >= 25 {
                text += try await shared.call(id, "finish")
                await emit(text, time, true)
                _ = try await shared.call(id, "open", language)
                text = ""; quiet = 0; start = nil
            } else if !delta.isEmpty {
                await emit(text, time, false)
            }
        }
        if let start { text += try await shared.call(id, "finish"); await emit(text, start, true) }
    }
    static func guideURL(in lang: AppLanguage = L10n.current) -> URL {
        let base = "https://github.com/Zonghang-FU/Meeting-Me/blob/main/"
        let file: String
        switch lang.resolved {
        case .zh: file = "GUIDE.md#mlx-uv-troubleshooting"
        case .en, .system: file = "GUIDE.en.md#mlx-uv-troubleshooting"
        case .fr: file = "GUIDE.fr.md#mlx-uv-troubleshooting"
        case .es: file = "GUIDE.es.md#mlx-uv-troubleshooting"
        case .ptBR: file = "GUIDE.en.md#mlx-uv-troubleshooting"
        }
        return URL(string: base + file)!
    }

    static func classifyInstallFailure(status: Int32, stderr: String, in lang: AppLanguage = L10n.current) -> String {
        if stderr.contains("[UV_DOWNLOAD_FAILED]") || status == 2 {
            return tr(
                "自动从 GitHub 下载 uv 失败。请检查网络或代理后重试，或在终端执行 `curl -LsSf https://astral.sh/uv/install.sh | sh`（或 `brew install uv`）手动安装。",
                en: "Failed to auto-download uv from GitHub Releases. Check your network/proxy and retry, or install uv manually via `brew install uv`.",
                fr: "Échec du téléchargement automatique de uv depuis GitHub. Vérifie le réseau ou installe uv via `brew install uv`.",
                es: "No se pudo descargar uv automáticamente desde GitHub. Revisa tu red o instala uv manualmente con `brew install uv`.",
                pt: "Não foi possível baixar o uv automaticamente pelo GitHub Releases. Verifique a rede ou o proxy e tente de novo, ou instale o uv manualmente com `brew install uv`.",
                in: lang)
        }
        if stderr.contains("[CHECKSUM_FAILED]") || status == 3 {
            return tr(
                "下载文件校验失败，可能是网络波动导致传输不完整，请重试下载。",
                en: "Downloaded file checksum verification failed. Please retry.",
                fr: "La vérification SHA-256 du fichier téléchargé a échoué. Réessaie.",
                es: "Falló la verificación SHA-256 del archivo descargado. Inténtalo de nuevo.",
                pt: "Falha na verificação de integridade do arquivo baixado. Tente de novo.",
                in: lang)
        }
        if stderr.contains("[MLX_ENV_FAILED]") || status == 4 {
            return tr(
                "创建本机 Python/MLX 运行环境失败，请检查网络连接（PyPI/GitHub）和磁盘剩余空间后重试。",
                en: "Failed to prepare the local Python/MLX runtime. Check your internet connection and free disk space, then retry.",
                fr: "Échec de la préparation de l'environnement Python/MLX. Vérifie ta connexion et l'espace disque.",
                es: "No se pudo preparar el entorno local Python/MLX. Comprueba tu conexión y el espacio en disco.",
                pt: "Não foi possível preparar o ambiente local do Python e do MLX. Verifique a conexão com a internet e o espaço livre em disco e tente de novo.",
                in: lang)
        }
        if stderr.contains("[MODEL_DOWNLOAD_FAILED]") || status == 5 {
            return tr(
                "从 Hugging Face 下载模型权重失败，请检查网络或代理后重试。",
                en: "Failed to download model weights from Hugging Face. Check your network/proxy and retry.",
                fr: "Échec du téléchargement des poids depuis Hugging Face. Vérifie ta connexion.",
                es: "Error al descargar los pesos del modelo desde Hugging Face. Revisa tu red.",
                pt: "Falha ao baixar os pesos do modelo do Hugging Face. Verifique a rede ou o proxy e tente de novo.",
                in: lang)
        }
        let detail = stderr.split(separator: "\n").last.map { String($0).clean } ?? ""
        let base = tr(
            "模型安装未完成，请检查网络与磁盘空间后重试。",
            en: "Model installation did not complete. Check your network and disk space, then retry.",
            fr: "L'installation du modèle est incomplète. Vérifie le réseau et l'espace disque.",
            es: "La instalación del modelo no se completó. Revisa la red y el espacio en disco.",
            pt: "A instalação do modelo não terminou. Verifique a rede e o espaço livre em disco e tente de novo.",
            in: lang)
        return detail.isEmpty ? base : "\(base) (\(detail.prefix(140)))"
    }

    static func localizedStage(_ token: String, in lang: AppLanguage = L10n.current) -> String {
        switch token {
        case "uv":
            return tr("步骤 1/4：正在从 GitHub 按需下载 uv…", en: "Step 1/4: Downloading uv from GitHub...", fr: "Étape 1/4 : Téléchargement de uv depuis GitHub…", es: "Paso 1/4: Descargando uv desde GitHub…", pt: "Etapa 1/4 · Baixando o uv do GitHub…", in: lang)
        case "python":
            return tr("步骤 2/4：正在配置本机 Python 3.12 环境…", en: "Step 2/4: Preparing local Python 3.12 environment...", fr: "Étape 2/4 : Préparation de Python 3.12…", es: "Paso 2/4: Preparando entorno Python 3.12…", pt: "Etapa 2/4 · Preparando o ambiente local do Python 3.12…", in: lang)
        case "mlx":
            return tr("步骤 3/4：正在安装 MLX 语音运行库（mlx-audio）…", en: "Step 3/4: Installing MLX speech runtime (mlx-audio)...", fr: "Étape 3/4 : Installation de mlx-audio…", es: "Paso 3/4: Instalando mlx-audio…", pt: "Etapa 3/4 · Instalando o ambiente de fala do MLX (mlx-audio)…", in: lang)
        case "model":
            return tr("步骤 4/4：正在连接 Hugging Face 下载模型权重…", en: "Step 4/4: Downloading model weights from Hugging Face...", fr: "Étape 4/4 : Téléchargement des poids…", es: "Paso 4/4: Descargando pesos del modelo…", pt: "Etapa 4/4 · Baixando os pesos do modelo do Hugging Face…", in: lang)
        default:
            if token.hasPrefix("file:") {
                let name = String(token.dropFirst("file:".count))
                return tr("步骤 4/4：正在下载并校验 \(name)…", en: "Step 4/4: Downloading & verifying \(name)...", fr: "Étape 4/4 : Téléchargement de \(name)…", es: "Paso 4/4: Descargando \(name)…", pt: "Etapa 4/4 · Baixando e verificando \(name)…", in: lang)
            }
            return token
        }
    }

    static func install(_ model: LocalModel, onStage: (@Sendable (String) -> Void)? = nil) async throws {
        let fallbackScript = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("scripts/install-mlx.sh")
        guard let script = Bundle.main.url(forResource: "install-mlx", withExtension: "sh")
            ?? (FileManager.default.fileExists(atPath: fallbackScript.path) ? fallbackScript : nil)
        else {
            throw Failure(tr("找不到安装脚本", en: "Install script not found", fr: "Script d'installation introuvable", es: "No se encontró el script de instalación", pt: "Script de instalação não encontrado"))
        }
        let (status, stderr) = try await Task.detached(priority: .utility) { () throws -> (Int32, String) in
            let p = Process()
            let outPipe = Pipe()
            let errPipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = [script.path, model.rawValue]
            p.standardOutput = outPipe
            p.standardError = errPipe

            final class LineAccumulator: @unchecked Sendable {
                private let lock = NSLock()
                private var pending = ""
                func append(_ chunk: String) -> [String] {
                    lock.withLock {
                        pending += chunk
                        var emitted = [String]()
                        while let nl = pending.firstIndex(of: "\n") {
                            emitted.append(String(pending[..<nl]))
                            pending.removeSubrange(...nl)
                        }
                        return emitted
                    }
                }
            }
            let acc = LineAccumulator()
            outPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
                for line in acc.append(chunk) {
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.hasPrefix("[STAGE] ") {
                        let token = String(trimmed.dropFirst("[STAGE] ".count))
                        onStage?(token)
                    }
                }
            }

            try p.run()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            outPipe.fileHandleForReading.readabilityHandler = nil
            return (p.terminationStatus, String(data: errData, encoding: .utf8) ?? "")
        }.value
        guard status == 0, model.installed else {
            throw Failure(classifyInstallFailure(status: status, stderr: stderr))
        }
    }
}
