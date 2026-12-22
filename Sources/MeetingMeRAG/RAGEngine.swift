import Foundation

/// Single entry-point facade for the isolated `MeetingMeRAG` module.
/// The host app only interacts with `RAGEngine` and never reaches into SQLite, chunkers, or workers.
public final class RAGEngine {
    public let indexer: ProjectIndexer
    public let embeddingClient: EmbeddingClientProtocol
    public let reranker: RAGHybridReranker
    public let serverHost: LocalServerHost

    public init(
        embeddingRoot: URL,
        serverHost: LocalServerHost = .shared,
        embeddingClient: EmbeddingClientProtocol? = nil,
        reranker: RAGHybridReranker? = nil
    ) {
        self.indexer = ProjectIndexer(embeddingRoot: embeddingRoot)
        self.serverHost = serverHost
        self.embeddingClient = embeddingClient ?? UniversalEmbeddingClient(serverHost: serverHost)
        self.reranker = reranker ?? RAGHybridReranker(serverHost: serverHost)
    }

    // MARK: - Lifecycle

    public func shutdown() async {
        indexer.closeAllStores()
        await serverHost.shutdownAll()
    }

    public func shutdownSync() {
        indexer.closeAllStores()
        serverHost.shutdownAllSync()
    }

    // MARK: - Projects & Model Spaces

    public func projects() throws -> [RAGProject] { try indexer.loadProjects() }

    public func forgetFolder(_ path: String, projectId: UUID) throws {
        try indexer.forgetFolder(path, projectId: projectId)
    }

    public func hasOnlineConsent(projectId: UUID?, spec: EmbeddingModelSpec) -> Bool {
        indexer.hasOnlineConsent(projectId: projectId, spec: spec)
    }

    public func recordOnlineConsent(projectId: UUID?, spec: EmbeddingModelSpec) throws {
        try indexer.recordOnlineConsent(projectId: projectId, spec: spec)
    }

    public func createProject(name: String, folderPaths: [String] = []) throws -> RAGProject {
        try indexer.createProject(name: name, folderPaths: folderPaths)
    }

    public func updateProject(_ project: RAGProject) throws {
        try indexer.updateProject(project)
    }

    public func deleteProject(id: UUID) throws {
        try indexer.deleteProject(id: id)
    }

    public func projectStatus(projectId: UUID, spec: EmbeddingModelSpec) -> ProjectIndexStatus {
        indexer.projectStatus(projectId: projectId, spaceKey: spec.spaceKey)
    }

    public func meetingsStatus(spec: EmbeddingModelSpec) -> MeetingsIndexStatus {
        indexer.meetingsStatus(spaceKey: spec.spaceKey)
    }

    public func listModelSpaces() -> [ModelSpaceSummary] {
        indexer.listModelSpaces()
    }

    public func deleteModelSpace(spaceKey: String) throws {
        try indexer.deleteModelSpace(spaceKey: spaceKey)
    }

    public func hasModelSpace(_ spaceKey: String) -> Bool {
        indexer.hasModelSpace(spaceKey)
    }

    public func previewFolders(
        paths: [String],
        ignorePatterns: [String] = RAGProject.defaultIgnorePatterns,
        maxFileSizeMB: Int = 20
    ) -> FolderScanPreview {
        DocumentExtractor.previewScan(folders: paths, ignorePatterns: ignorePatterns, maxFileSizeMB: maxFileSizeMB)
    }

    public func probeDimensions(spec: EmbeddingModelSpec, credentials: RAGCredentials) async throws -> Int {
        try await embeddingClient.probeDimensions(spec: spec, credentials: credentials)
    }

    public func detectChanges(
        for project: RAGProject,
        spec: EmbeddingModelSpec,
        chunking: ChunkingConfig = ChunkingConfig()
    ) -> ProjectChangeSummary {
        indexer.detectChanges(for: project, spaceKey: spec.spaceKey, chunking: chunking)
    }

    public func syncProject(
        _ project: RAGProject,
        spec: EmbeddingModelSpec,
        chunking: ChunkingConfig = ChunkingConfig(),
        credentials: RAGCredentials,
        onProgress: (@Sendable (IndexingProgress) -> Void)? = nil
    ) async throws -> ProjectSyncReport {
        try await indexer.syncProject(
            project,
            spec: spec,
            chunking: chunking,
            embeddingClient: embeddingClient,
            credentials: credentials,
            onProgress: onProgress
        )
    }

    public func deleteMeetings(_ ids: Set<String>) throws { try indexer.deleteMeetings(ids) }

    public func syncMeetings(
        _ meetings: [MeetingDocumentInput],
        spec: EmbeddingModelSpec,
        chunking: ChunkingConfig = ChunkingConfig(),
        credentials: RAGCredentials,
        onProgress: (@Sendable (IndexingProgress) -> Void)? = nil
    ) async throws -> MeetingsIndexStatus {
        try await indexer.syncMeetings(
            meetings,
            spec: spec,
            chunking: chunking,
            embeddingClient: embeddingClient,
            credentials: credentials,
            onProgress: onProgress
        )
    }

    // MARK: - Meeting-Aware Query Construction & Retrieval

    /// Builds an effective retrieval query even when the user taps a preset action
    /// (such as "What Should I Say" or "Current Topic") with an empty question box.
    public static func buildMeetingQuery(
        question: String,
        recentTranscript: [String],
        maxRecentLines: Int = 6
    ) -> String {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let recent = recentTranscript
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .suffix(maxRecentLines)
            .joined(separator: "\n")

        if q.isEmpty {
            return String(recent.suffix(800))
        }
        // If question is short or likely refers to ongoing speech, append a compact tail of live speech.
        if q.count < 28 && !recent.isEmpty {
            return q + "\n" + String(recent.suffix(360))
        }
        return q
    }

    public func retrieve(
        query: String,
        projectId: UUID?,
        includeMeetings: Bool,
        excludeMeetingId: String? = nil,
        spec: EmbeddingModelSpec,
        rerankConfig: RerankConfig,
        credentials: RAGCredentials,
        topK: Int = 6,
        maxTotalChars: Int = 9000
    ) async throws -> RAGRetrievalResult {
        let start = Date()
        let cleanedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedQuery.isEmpty else {
            return RAGRetrievalResult(snippets: [], usedRerankMode: .builtIn)
        }

        var targetStores = [VectorStore]()
        if let projectId {
            let url = indexer.projectDatabaseURL(projectId: projectId, spaceKey: spec.spaceKey)
            if FileManager.default.fileExists(atPath: url.path) {
                targetStores.append(try indexer.store(at: url, spaceKey: spec.spaceKey, dimensions: spec.dimensions))
            }
        }
        if includeMeetings {
            let url = indexer.meetingsDatabaseURL(spaceKey: spec.spaceKey)
            if FileManager.default.fileExists(atPath: url.path) {
                targetStores.append(try indexer.store(at: url, spaceKey: spec.spaceKey, dimensions: spec.dimensions))
            }
        }
        guard !targetStores.isEmpty else {
            throw RAGError.indexNotReady("No vector database exists for the active model and selection.")
        }

        var queryVector: [Float]?
        var fellBackToLexical = false
        do {
            let embedded = try await embeddingClient.embed(
                texts: [cleanedQuery],
                isQuery: true,
                spec: spec,
                credentials: credentials
            )
            queryVector = embedded.first
        } catch {
            // Graceful fallback: keep answering via FTS5 BM25 if embedding API transiently fails.
            fellBackToLexical = true
        }

        var denseAll = [(chunk: RAGChunk, score: Double)]()
        var lexicalAll = [(chunk: RAGChunk, score: Double)]()
        let perStoreLimit = max(16, topK * 3)

        // Ensure globally unique chunk IDs across project + meetings stores during fusion.
        var storeOffset: Int64 = 0
        for vs in targetStores {
            let offset = storeOffset
            storeOffset += 1_000_000_000
            if let qv = queryVector {
                let dense = (try? vs.searchDense(queryVector: qv, limit: perStoreLimit, excludeSourceId: excludeMeetingId)) ?? []
                denseAll.append(contentsOf: dense.map { item in
                    var c = item.chunk
                    c.id += offset
                    return (c, item.score)
                })
            }
            let lex = (try? vs.searchLexical(query: cleanedQuery, limit: perStoreLimit, excludeSourceId: excludeMeetingId)) ?? []
            lexicalAll.append(contentsOf: lex.map { item in
                var c = item.chunk
                c.id += offset
                return (c, item.score)
            })
        }

        denseAll.sort { $0.score > $1.score }
        lexicalAll.sort { $0.score > $1.score }

        let fused = reranker.fuseAndRankL0(query: cleanedQuery, dense: denseAll, lexical: lexicalAll)
        let reranked = await reranker.rerank(
            query: cleanedQuery,
            candidates: fused,
            topK: topK,
            config: rerankConfig,
            credentials: credentials
        )

        var snippets = [RAGSnippet]()
        var totalChars = 0
        for hit in reranked.hits {
            let text = hit.chunk.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let remaining = maxTotalChars - totalChars
            if remaining < 160 && !snippets.isEmpty { break }
            let clipped = text.count > remaining ? String(text.prefix(remaining)) + "…" : text
            snippets.append(RAGSnippet(
                sourceName: hit.chunk.sourceName,
                locator: hit.chunk.locator,
                sourceKind: hit.chunk.sourceKind,
                text: clipped,
                score: hit.finalScore
            ))
            totalChars += clipped.count
            if snippets.count >= topK { break }
        }

        let elapsed = Int(Date().timeIntervalSince(start) * 1000)
        return RAGRetrievalResult(
            snippets: snippets,
            usedRerankMode: reranked.usedMode,
            fellBackToLexical: fellBackToLexical,
            fellBackFromRerank: reranked.fellBack,
            elapsedMs: elapsed
        )
    }
}
