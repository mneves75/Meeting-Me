import AppKit
import Foundation
import MeetingMeRAG

/// Thin host-app coordinator bridging `Session` + `Vault` + `Store` to the isolated `MeetingMeRAG` module.
@MainActor final class RAGCoordinator: ObservableObject {
    let engine: RAGEngine

    @Published private(set) var projects = [RAGProject]()
    @Published private(set) var statuses = [UUID: ProjectIndexStatus]()
    @Published private(set) var changes = [UUID: ProjectChangeSummary]()
    @Published private(set) var meetingsStatus = MeetingsIndexStatus(spaceKey: "")
    @Published private(set) var modelSpaces = [ModelSpaceSummary]()

    @Published private(set) var runtimeInstalled = false
    @Published private(set) var installedLocalEmbeddings = Set<String>()
    @Published private(set) var installedLocalRerankers = Set<String>()
    @Published private(set) var ollamaModels = [OllamaModelInfo]()
    @Published private(set) var discoveredModels = [EmbeddingBackendKind: [DiscoveredEmbeddingModel]]()
    @Published private(set) var discoveringBackend: EmbeddingBackendKind?
    @Published var discoveryError = ""

    @Published private(set) var downloadingModelID: String?
    @Published private(set) var busyLabel = ""
    @Published private(set) var progressFraction: Double?
    @Published var notice = ""
    @Published var error = ""

    @Published var testQuery = ""
    @Published private(set) var testSnippets = [RAGSnippet]()
    @Published private(set) var testSummary = ""
    @Published private(set) var testing = false

    enum OnlineIndexRequest {
        case project(RAGProject, FolderScanPreview, EmbeddingModelSpec)
        case pastMeetings(EmbeddingModelSpec)

        var spec: EmbeddingModelSpec {
            switch self {
            case .project(_, _, let spec), .pastMeetings(let spec): spec
            }
        }
    }
    @Published var pendingOnlineConfirmation: OnlineIndexRequest?

    private var activeTask: Task<Void, Never>?

    var isBusy: Bool { !busyLabel.isEmpty }

    init(embeddingRoot: URL = Store.embeddingDirectory) {
        self.engine = RAGEngine(embeddingRoot: embeddingRoot)
    }

    func shutdown() async {
        activeTask?.cancel()
        activeTask = nil
        downloadingModelID = nil
        busyLabel = ""
        progressFraction = nil
        await engine.shutdown()
    }

    func shutdownSync() {
        activeTask?.cancel()
        activeTask = nil
        downloadingModelID = nil
        busyLabel = ""
        progressFraction = nil
        engine.shutdownSync()
    }

    func refresh(settings: Settings, scanChanges: Bool = false) {
        let spec = settings.ragEmbeddingModel
        do { projects = try engine.projects() } catch {
            projects = []
            self.error = error.localizedDescription
        }
        var map = [UUID: ProjectIndexStatus]()
        for p in projects {
            map[p.id] = engine.projectStatus(projectId: p.id, spec: spec)
        }
        statuses = map
        meetingsStatus = engine.meetingsStatus(spec: spec)
        modelSpaces = engine.listModelSpaces()

        if !settings.ragModuleEnabled {
            changes = [:]
        } else if scanChanges {
            scanProjectChanges(settings: settings)
        }

        Task {
            let rt = await engine.serverHost.isRuntimeInstalled()
            var embSet = Set<String>()
            for m in RAGCatalog.localEmbeddingModels {
                if await engine.serverHost.isEmbeddingModelInstalled(m) {
                    embSet.insert(m.modelId)
                }
            }
            var rrSet = Set<String>()
            for r in RAGCatalog.localRerankerModels {
                if await engine.serverHost.isRerankModelInstalled(r) {
                    rrSet.insert(r.id)
                }
            }
            runtimeInstalled = rt
            installedLocalEmbeddings = embSet
            installedLocalRerankers = rrSet
        }
    }

    func scanProjectChanges(settings: Settings) {
        let currentProjects = projects
        let spec = settings.ragEmbeddingModel
        let chunking = settings.ragChunking
        Task.detached(priority: .utility) { [engine, weak self] in
            var result = [UUID: ProjectChangeSummary]()
            for p in currentProjects {
                result[p.id] = engine.detectChanges(for: p, spec: spec, chunking: chunking)
            }
            let finalMap = result
            await MainActor.run { [weak self] in
                self?.changes = finalMap
            }
        }
    }

    func hasReadyTarget(settings: Settings) -> Bool {
        let spec = settings.ragEmbeddingModel
        if let pid = settings.ragSelectedProjectID,
            engine.projectStatus(projectId: pid, spec: spec).chunkCount > 0
        {
            return true
        }
        if settings.ragIncludePastMeetings,
            engine.meetingsStatus(spec: spec).chunkCount > 0
        {
            return true
        }
        return false
    }

    func activeTargetSummary(settings: Settings, in lang: AppLanguage) -> String {
        var parts = [String]()
        if let pid = settings.ragSelectedProjectID,
            let proj = projects.first(where: { $0.id == pid })
        {
            parts.append(proj.name)
        }
        if settings.ragIncludePastMeetings {
            parts.append(tr("历史会议", en: "Past Meetings", fr: "Réunions passées", es: "Reuniones pasadas", pt: "Reuniões anteriores", in: lang))
        }
        return parts.joined(separator: " + ")
    }

    // MARK: - Credentials Mapping (Reuses existing Vault keys)

    static func rerankVaultKey(for provider: OnlineRerankProvider) -> String {
        switch provider {
        case .openrouter: return Provider.openrouter.rawValue
        case .nvidia: return Provider.nvidia.rawValue
        case .jina: return "RAG Rerank · Jina"
        case .voyage: return "RAG Rerank · Voyage"
        case .cohere: return "RAG Rerank · Cohere"
        case .compatible: return "RAG Rerank · Compatible"
        }
    }

    func credentials(for settings: Settings) -> RAGCredentials {
        let embKey: String
        switch settings.ragEmbeddingModel.backend {
        case .localGGUF, .ollama: embKey = ""
        case .openai: embKey = Vault.read(Provider.openai.rawValue)
        case .gemini: embKey = Vault.read(Provider.gemini.rawValue)
        case .openrouter: embKey = Vault.read(Provider.openrouter.rawValue)
        case .nvidia: embKey = Vault.read(Provider.nvidia.rawValue)
        case .litellm: embKey = Vault.read(Provider.litellm.rawValue)
        case .sidrune: embKey = Vault.read(Provider.sidrune.rawValue)
        case .nineRouter: embKey = Vault.read(Provider.nineRouter.rawValue)
        case .agentRouter: embKey = Vault.read(Provider.agentRouter.rawValue)
        case .compatible: embKey = Vault.read(Provider.custom.rawValue)
        }

        let rerankKey = Vault.read(Self.rerankVaultKey(for: settings.ragRerank.onlineProvider))
        return RAGCredentials(
            embeddingAPIKey: embKey,
            rerankAPIKey: rerankKey,
            ollamaBaseURL: settings.ollama,
            customLocalEmbeddingGGUFPath: settings.ragCustomLocalEmbeddingPath,
            customLocalRerankGGUFPath: settings.ragRerank.customLocalGGUFPath
        )
    }

    func resolvedSpec(for settings: Settings) -> EmbeddingModelSpec {
        var spec = settings.ragEmbeddingModel
        if spec.endpoint.clean.isEmpty {
            spec.endpoint = defaultBaseURL(for: spec.backend, settings: settings)
        }
        return spec
    }

    func defaultBaseURL(for backend: EmbeddingBackendKind, settings: Settings) -> String {
        switch backend {
        case .ollama: return settings.ollama
        case .openai: return Provider.openai.base(settings)
        case .gemini: return Provider.gemini.base(settings)
        case .openrouter: return Provider.openrouter.base(settings)
        case .nvidia: return Provider.nvidia.base(settings)
        case .litellm: return Provider.litellm.base(settings)
        case .sidrune: return Provider.sidrune.base(settings)
        case .nineRouter: return Provider.nineRouter.base(settings)
        case .agentRouter: return Provider.agentRouter.base(settings)
        case .compatible: return Provider.custom.base(settings)
        case .localGGUF: return ""
        }
    }

    func apiKey(for backend: EmbeddingBackendKind) -> String {
        switch backend {
        case .localGGUF, .ollama: return ""
        case .openai: return Vault.read(Provider.openai.rawValue)
        case .gemini: return Vault.read(Provider.gemini.rawValue)
        case .openrouter: return Vault.read(Provider.openrouter.rawValue)
        case .nvidia: return Vault.read(Provider.nvidia.rawValue)
        case .litellm: return Vault.read(Provider.litellm.rawValue)
        case .sidrune: return Vault.read(Provider.sidrune.rawValue)
        case .nineRouter: return Vault.read(Provider.nineRouter.rawValue)
        case .agentRouter: return Vault.read(Provider.agentRouter.rawValue)
        case .compatible: return Vault.read(Provider.custom.rawValue)
        }
    }

    /// Returns only online embedding backends that are already configured in Settings → Keys.
    func configuredOnlineBackends(settings: Settings) -> [EmbeddingBackendKind] {
        let onlineOrder: [EmbeddingBackendKind] = [
            .openai, .gemini, .openrouter, .nvidia, .litellm, .sidrune, .nineRouter, .agentRouter, .compatible,
        ]
        return onlineOrder.filter { backend in
            if !apiKey(for: backend).clean.isEmpty { return true }
            if backend == .compatible && !settings.endpoint.clean.isEmpty && settings.endpoint.clean != Provider.custom.defaultBaseURL {
                return true
            }
            if backend == .litellm, let ep = settings.providerEndpoints[Provider.litellm.rawValue]?.clean, !ep.isEmpty {
                return true
            }
            if backend == .nineRouter, let ep = settings.providerEndpoints[Provider.nineRouter.rawValue]?.clean, !ep.isEmpty {
                return true
            }
            return false
        }
    }

    func scanModels(for backend: EmbeddingBackendKind, settings: Settings) async {
        discoveringBackend = backend
        discoveryError = ""
        let base = defaultBaseURL(for: backend, settings: settings)
        let key = apiKey(for: backend)
        do {
            let list = try await UniversalEmbeddingClient.discoverEmbeddingModels(
                backend: backend,
                baseURL: base,
                apiKey: key
            )
            discoveredModels[backend] = list
            if backend == .ollama {
                ollamaModels = (try? await UniversalEmbeddingClient.listOllamaModels(baseURL: base)) ?? []
            }
        } catch {
            discoveryError = error.localizedDescription
        }
        if discoveringBackend == backend { discoveringBackend = nil }
    }

    // MARK: - Project Management

    @discardableResult
    func createProject(name: String, folders: [String], settings: Settings) -> RAGProject? {
        error = ""
        do {
            let created = try engine.createProject(name: name, folderPaths: folders)
            refresh(settings: settings)
            return created
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    func addFolders(_ urls: [URL], to project: RAGProject, settings: Settings) {
        error = ""
        var updated = project
        for url in urls {
            let path = url.standardizedFileURL.path
            if !updated.folderPaths.contains(path) {
                updated.folderPaths.append(path)
            }
        }
        do {
            try engine.updateProject(updated)
            refresh(settings: settings)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func removeFolder(_ path: String, from project: RAGProject, settings: Settings) {
        guard !isBusy else { return }
        error = ""
        var updated = project
        updated.folderPaths.removeAll { $0 == path }
        do { try engine.updateProject(updated) } catch {
            self.error = error.localizedDescription
            return
        }
        busyLabel = tr("正在移除 ", en: "Removing ", fr: "Suppression de ", es: "Eliminando ", pt: "Removendo ", in: settings.resolvedLanguage) + path
        Task {
            // A large index takes seconds.
            let removal = Task.detached { [engine] in try engine.forgetFolder(path, projectId: project.id) }
            do { try await removal.value } catch { self.error = error.localizedDescription }
            busyLabel = ""
            refresh(settings: settings)
        }
    }

    func deleteProject(_ project: RAGProject, settings: inout Settings) {
        error = ""
        do {
            try engine.deleteProject(id: project.id)
            if settings.ragSelectedProjectID == project.id {
                settings.ragSelectedProjectID = nil
            }
            refresh(settings: settings)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func deleteModelSpace(_ spaceKey: String, settings: Settings) {
        error = ""
        do {
            try engine.deleteModelSpace(spaceKey: spaceKey)
            refresh(settings: settings)
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: - Sync & Downloads

    func requestSyncProject(_ project: RAGProject, settings: Settings) {
        guard !isBusy else { return }
        error = ""
        notice = ""
        let spec = resolvedSpec(for: settings)
        if needsConsent(projectId: project.id, spec: spec) {
            let preview = engine.previewFolders(
                paths: project.folderPaths,
                ignorePatterns: project.ignorePatterns,
                maxFileSizeMB: project.maxFileSizeMB
            )
            pendingOnlineConfirmation = .project(project, preview, spec)
            return
        }

        let creds = credentials(for: settings)
        let lang = settings.resolvedLanguage
        busyLabel = tr("正在扫描文件变动 · ", en: "Scanning file changes · ", fr: "Analyse des modifications · ", es: "Escaneando cambios · ", pt: "Verificando alterações nos arquivos · ", in: lang) + project.name
        progressFraction = 0
        activeTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.busyLabel = ""
                self.progressFraction = nil
                self.activeTask = nil
                self.refresh(settings: settings)
            }
            do {
                let report = try await self.engine.syncProject(project, spec: spec, chunking: settings.ragChunking, credentials: creds) { [weak self] prog in
                    Task { @MainActor in
                        self?.progressFraction = prog.fraction
                        if !prog.currentFile.isEmpty {
                            self?.busyLabel = "\(project.name) · \(prog.completedFiles)/\(prog.totalFiles) · \(URL(fileURLWithPath: prog.currentFile).lastPathComponent)"
                        }
                    }
                }
                if report.addedCount == 0 && report.modifiedCount == 0 && report.deletedCount == 0 {
                    self.notice = tr(
                        "\(project.name)：无文件变动（共 \(report.status.readyFileCount) 个文件，\(report.status.chunkCount) 片段）。",
                        en: "\(project.name): No file changes (\(report.status.readyFileCount) files, \(report.status.chunkCount) chunks).",
                        fr: "\(project.name) : aucune modification (\(report.status.readyFileCount) fichiers).",
                        es: "\(project.name): sin cambios (\(report.status.readyFileCount) archivos).",
                        pt: "\(project.name) · Nenhum arquivo alterado (\(report.status.readyFileCount) arquivos, \(report.status.chunkCount) trechos).",
                        in: lang
                    )
                } else {
                    self.notice = tr(
                        "\(project.name) 变动扫描完成：新增 \(report.addedCount)、更新 \(report.modifiedCount)、清理已删除 \(report.deletedCount)（共 \(report.status.chunkCount) 片段）。",
                        en: "\(project.name) updated: +\(report.addedCount) added, \(report.modifiedCount) modified, \(report.deletedCount) removed (\(report.status.chunkCount) chunks).",
                        fr: "\(project.name) mis à jour : +\(report.addedCount), \(report.modifiedCount) modifiés, \(report.deletedCount) supprimés.",
                        es: "\(project.name) actualizado: +\(report.addedCount), \(report.modifiedCount) modificados, \(report.deletedCount) eliminados.",
                        pt: "\(project.name) atualizado · +\(report.addedCount) adicionados, \(report.modifiedCount) alterados, \(report.deletedCount) removidos (\(report.status.chunkCount) trechos).",
                        in: lang
                    )
                }
            } catch is CancellationError {
                self.notice = tr("已取消扫描", en: "Scan cancelled", fr: "Analyse annulée", es: "Escaneo cancelado", pt: "Verificação cancelada", in: lang)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func forgetMeetings(_ ids: Set<UUID>) {
        do { try engine.deleteMeetings(Set(ids.map(\.uuidString))) } catch { self.error = error.localizedDescription }
    }

    /// Documents and transcripts go to an online address only after the user agreed to that address.
    private func needsConsent(projectId: UUID?, spec: EmbeddingModelSpec) -> Bool {
        if spec.backend == .localGGUF { return false }
        if spec.backend == .ollama, let host = URL(string: spec.endpoint)?.host?.lowercased(),
            ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)
        { return false }
        return !engine.hasOnlineConsent(projectId: projectId, spec: spec)
    }

    func pastMeetingsNeedConsent(settings: Settings) -> Bool {
        needsConsent(projectId: nil, spec: resolvedSpec(for: settings))
    }

    func confirmOnlineIndex(settings: Settings, activeMeetingID: UUID?) {
        guard !isBusy, let request = pendingOnlineConfirmation else { return }
        pendingOnlineConfirmation = nil
        let spec = resolvedSpec(for: settings)
        guard spec == request.spec else { return }
        do {
            switch request {
            case .project(let project, _, _):
                guard try engine.projects().contains(project) else { return }
                try engine.recordOnlineConsent(projectId: project.id, spec: spec)
                requestSyncProject(project, settings: settings)
            case .pastMeetings:
                try engine.recordOnlineConsent(projectId: nil, spec: spec)
                syncPastMeetings(settings: settings, activeMeetingID: activeMeetingID)
            }
        } catch { self.error = error.localizedDescription }
    }

    /// Returns nil when nothing was started.
    @discardableResult func syncPastMeetings(
        settings: Settings, activeMeetingID: UUID? = nil, quiet: Bool = false
    ) -> Task<Void, Never>? {
        guard !isBusy || quiet else { return nil }
        let spec = resolvedSpec(for: settings)
        if needsConsent(projectId: nil, spec: spec) {
            if !quiet { pendingOnlineConfirmation = .pastMeetings(spec) }
            return nil
        }
        if !quiet {
            error = ""
            notice = ""
            busyLabel = tr("正在同步历史会议索引…", en: "Syncing past meetings index...", fr: "Synchronisation des réunions passées…", es: "Sincronizando reuniones pasadas…", pt: "Sincronizando índice de reuniões anteriores…", in: settings.resolvedLanguage)
            progressFraction = 0
        }
        let creds = credentials(for: settings)
        let lang = settings.resolvedLanguage

        let task = Task.detached(priority: .utility) { [engine, weak self] in
            let onProgress: @Sendable (IndexingProgress) -> Void = { [weak self] prog in
                guard !quiet else { return }
                Task { @MainActor in
                    self?.progressFraction = prog.fraction
                    self?.busyLabel = tr("历史会议 ", en: "Meetings ", fr: "Réunions ", es: "Reuniones ", pt: "Reuniões ", in: lang) + "\(prog.completedFiles)/\(prog.totalFiles)"
                }
            }
            do {
                let inputs = try Self.collectMeetingDocuments(excluding: activeMeetingID)
                let status = try await engine.syncMeetings(inputs, spec: spec, chunking: settings.ragChunking, credentials: creds, onProgress: onProgress)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if !quiet {
                        self.busyLabel = ""
                        self.progressFraction = nil
                        self.activeTask = nil
                        self.notice = tr(
                            "历史会议同步完成：\(status.meetingCount) 场会议，\(status.chunkCount) 个片段。",
                            en: "Past meetings synced: \(status.meetingCount) meetings, \(status.chunkCount) chunks.",
                            fr: "Réunions synchronisées : \(status.meetingCount) réunions, \(status.chunkCount) segments.",
                            es: "Reuniones sincronizadas: \(status.meetingCount) reuniones, \(status.chunkCount) fragmentos.",
                            pt: "Reuniões anteriores sincronizadas · \(status.meetingCount) reuniões, \(status.chunkCount) trechos.",
                            in: lang
                        )
                    }
                    self.refresh(settings: settings)
                }
            } catch {
                let cancelled = Task.isCancelled
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if !quiet {
                        self.busyLabel = ""
                        self.progressFraction = nil
                        self.activeTask = nil
                        if !cancelled { self.error = error.localizedDescription }
                    }
                    self.refresh(settings: settings)
                }
            }
        }
        if !quiet { activeTask = task }
        return task
    }

    func cancelActiveTask() {
        activeTask?.cancel()
        activeTask = nil
    }

    func downloadLocalEmbedding(_ spec: EmbeddingModelSpec, settings: Settings) {
        let done = tr("本地模型已校验并安装完成", en: "Local model verified and installed", fr: "Modèle local vérifié et installé", es: "Modelo local verificado e instalado", pt: "Modelo local verificado e instalado", in: settings.resolvedLanguage)
        download(spec.modelId, spec.displayName, done: done, settings) { [engine] progress in
            try await engine.serverHost.downloadEmbeddingModel(spec, onProgress: progress)
        }
    }

    private func download(
        _ id: String, _ name: String, done: String, _ settings: Settings,
        _ work: @escaping (@escaping @Sendable (Double, String) -> Void) async throws -> Void
    ) {
        guard !isBusy else { return }
        error = ""
        notice = ""
        downloadingModelID = id
        busyLabel = tr("正在准备下载 ", en: "Preparing download: ", fr: "Préparation : ", es: "Preparando descarga: ", pt: "Preparando download: ", in: settings.resolvedLanguage) + name
        progressFraction = 0
        activeTask = Task { [weak self] in
            guard let self else { return }
            defer {
                downloadingModelID = nil
                busyLabel = ""
                progressFraction = nil
                activeTask = nil
                refresh(settings: settings)
            }
            do {
                try await work { [weak self] fraction, message in
                    Task { @MainActor in
                        self?.progressFraction = fraction
                        self?.busyLabel = message
                    }
                }
                notice = done
            } catch is CancellationError {
                notice = tr("已取消下载", en: "Download cancelled", fr: "Téléchargement annulé", es: "Descarga cancelada", pt: "Download cancelado", in: settings.resolvedLanguage)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func removeLocalEmbedding(_ spec: EmbeddingModelSpec, settings: Settings) {
        error = ""
        Task {
            do {
                try await engine.serverHost.removeEmbeddingModel(spec)
                refresh(settings: settings)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func downloadLocalReranker(_ spec: LocalRerankerSpec, settings: Settings) {
        let done = tr("本地精排模型已安装完成", en: "Local reranker installed", fr: "Reranker local installé", es: "Reranker local instalado", pt: "Reordenador local instalado", in: settings.resolvedLanguage)
        download(spec.id, spec.displayName, done: done, settings) { [engine] progress in
            try await engine.serverHost.downloadRerankModel(spec, onProgress: progress)
        }
    }

    func removeLocalReranker(_ spec: LocalRerankerSpec, settings: Settings) {
        error = ""
        Task {
            do {
                try await engine.serverHost.removeRerankModel(spec)
                refresh(settings: settings)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func probeModelDimensions(spec: EmbeddingModelSpec, settings: Settings) async throws -> Int {
        var tempSettings = settings
        tempSettings.ragEmbeddingModel = spec
        return try await engine.probeDimensions(spec: resolvedSpec(for: tempSettings), credentials: credentials(for: tempSettings))
    }

    // MARK: - Live Meeting Retrieval & Sandbox Test

    func retrieveForChat(question: String, projectID: UUID, settings: Settings) async throws -> RAGRetrievalResult {
        guard settings.ragEmbeddingModel.backend == .localGGUF else {
            throw Failure(tr(
                "聊天 RAG 仅使用本地 GGUF 嵌入（内置 llama-server）。请在「设置 → 文档」中选择本地嵌入模型。",
                en: "Chat RAG uses only Local GGUF embeddings (built-in llama-server). Choose a Local GGUF embedding model in Settings → Documents.",
                fr: "Le RAG du chat utilise uniquement les embeddings Local GGUF (llama-server intégré). Choisis un modèle d'embedding Local GGUF dans Réglages → Documents.",
                es: "El RAG del chat usa solo embeddings Local GGUF (llama-server integrado). Elige un modelo de embedding Local GGUF en Ajustes → Documentos.",
                pt: "O RAG do chat usa apenas embeddings Local GGUF (llama-server embutido). Escolha um modelo de embedding Local GGUF em Configurações → Documentos.",
                in: settings.resolvedLanguage))
        }
        var scoped = settings
        scoped.ragSelectedProjectID = projectID
        scoped.ragIncludePastMeetings = false
        scoped.ragRerank.mode = .builtIn
        return try await retrieveForMeeting(
            question: question, recentLines: [], activeMeetingID: nil, settings: scoped)
    }

    func retrieveForMeeting(
        question: String,
        recentLines: [Line],
        activeMeetingID: UUID?,
        settings: Settings
    ) async throws -> RAGRetrievalResult {
        let query = RAGEngine.buildMeetingQuery(
            question: question,
            recentTranscript: recentLines.suffix(8).map { "\(SpeakerLabel.display($0.speaker)): \($0.text)" }
        )
        guard !query.clean.isEmpty else {
            return RAGRetrievalResult(snippets: [], usedRerankMode: .builtIn)
        }
        return try await engine.retrieve(
            query: query,
            projectId: settings.ragSelectedProjectID,
            includeMeetings: settings.ragIncludePastMeetings,
            excludeMeetingId: activeMeetingID?.uuidString,
            spec: resolvedSpec(for: settings),
            rerankConfig: settings.ragRerank,
            credentials: credentials(for: settings),
            maxTotalChars: settings.ragChunking.retrievalMaxChars
        )
    }

    func runTestSearch(settings: Settings) {
        let q = testQuery.clean
        guard !q.isEmpty, !testing else { return }
        testing = true
        error = ""
        let spec = resolvedSpec(for: settings)
        let creds = credentials(for: settings)
        let rerank = settings.ragRerank
        let pid = settings.ragSelectedProjectID
        let incMeetings = settings.ragIncludePastMeetings
        let lang = settings.resolvedLanguage

        Task {
            defer { testing = false }
            do {
                let res = try await engine.retrieve(
                    query: q,
                    projectId: pid,
                    includeMeetings: incMeetings,
                    spec: spec,
                    rerankConfig: rerank,
                    credentials: creds,
                    maxTotalChars: max(settings.ragChunking.retrievalMaxChars, settings.ragChunking.maxChars * 8)
                )
                testSnippets = res.snippets
                let modeText: String
                switch res.usedRerankMode {
                case .builtIn: modeText = "L0 RRF"
                case .online: modeText = "L1 Online Rerank"
                case .localGGUF: modeText = "L2 Local Rerank"
                }
                var notes = ["\(res.snippets.count) " + tr("条命中", en: "hits", fr: "résultats", es: "resultados", pt: "resultados", in: lang), modeText, "\(res.elapsedMs) ms"]
                if res.fellBackToLexical { notes.append(tr("词法降级", en: "lexical fallback", fr: "repli lexical", es: "respaldo léxico", pt: "busca lexical alternativa", in: lang)) }
                if res.fellBackFromRerank { notes.append(tr("精排超时回退", en: "rerank fallback", fr: "repli rerank", es: "respaldo rerank", pt: "reclassificação alternativa", in: lang)) }
                testSummary = notes.joined(separator: " · ")
            } catch {
                testSnippets = []
                testSummary = ""
                self.error = error.localizedDescription
            }
        }
    }

    /// Throws when the folder cannot be read: an empty list would remove every meeting from the index.
    nonisolated private static func collectMeetingDocuments(excluding activeMeetingID: UUID?) throws -> [MeetingDocumentInput] {
        var out = [MeetingDocumentInput]()
        for m in try Store.meetings() {
            if let activeMeetingID, m.id == activeMeetingID { continue }
            let summaryPath = m.folder.appendingPathComponent("summary.md")
            let summary = (try? String(contentsOf: summaryPath, encoding: .utf8)) ?? (m.summary.isEmpty ? nil : m.summary)
            let lines = Store.transcript(m).filter { !$0.partial && !$0.text.clean.isEmpty }
            let entries = lines.map { MeetingTranscriptEntry(time: $0.time, speaker: SpeakerLabel.display($0.speaker), text: $0.text) }
            guard (summary?.clean.isEmpty == false) || !entries.isEmpty else { continue }
            let transcriptDigest = entries.map { "\($0.speaker):\($0.text)" }.joined(separator: "\n")
            let hashInput = "\(m.id.uuidString)|\(m.displayTitle)|\(summary ?? "")|\(transcriptDigest)"
            out.append(MeetingDocumentInput(
                id: m.id.uuidString,
                title: m.displayTitle,
                date: m.start,
                summary: summary,
                transcript: entries,
                contentHash: DocumentExtractor.sha256String(hashInput)
            ))
        }
        return out
    }
}
