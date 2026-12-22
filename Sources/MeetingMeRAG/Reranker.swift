import Foundation

public protocol RerankScorerProtocol: Sendable {
    func score(
        query: String,
        documents: [String],
        topN: Int,
        config: RerankConfig,
        credentials: RAGCredentials
    ) async throws -> [(index: Int, score: Double)]
}

/// Three-tier lightweight reranker:
/// - L0 (`builtIn`): Zero-dependency RRF + core-term coverage + recency + per-source diversity (< 1 ms)
/// - L1 (`online`): Unified Cohere/Jina/OpenRouter/Voyage/NVIDIA `/rerank` HTTP API
/// - L2 (`localGGUF`): Reuses `LocalServerHost` `llama-server --reranking` (`/v1/rerank`)
/// L1 & L2 always execute under a strict deadline (`config.timeoutSeconds`, default 1.2s) and
/// fall back seamlessly to L0 if slow or unavailable.
public struct RAGHybridReranker: Sendable {
    public let serverHost: LocalServerHost
    private let session: URLSession
    private let customScorer: RerankScorerProtocol?

    public init(
        serverHost: LocalServerHost = .shared,
        session: URLSession = .shared,
        customScorer: RerankScorerProtocol? = nil
    ) {
        self.serverHost = serverHost
        self.session = session
        self.customScorer = customScorer
    }

    /// Stage 1 / L0: Reciprocal Rank Fusion + exact query-term coverage + recency + source spacing.
    public func fuseAndRankL0(
        query: String,
        dense: [(chunk: RAGChunk, score: Double)],
        lexical: [(chunk: RAGChunk, score: Double)],
        now: Date = Date()
    ) -> [RAGHit] {
        let rrfK = 60.0
        var denseRank = [Int64: (rank: Int, score: Double)]()
        var lexRank = [Int64: (rank: Int, score: Double)]()
        var chunkMap = [Int64: RAGChunk]()

        for (i, item) in dense.enumerated() {
            denseRank[item.chunk.id] = (i + 1, item.score)
            chunkMap[item.chunk.id] = item.chunk
        }
        for (i, item) in lexical.enumerated() {
            lexRank[item.chunk.id] = (i + 1, item.score)
            chunkMap[item.chunk.id] = item.chunk
        }

        let queryTerms = Set(RAGTokenizer.tokenize(query).filter {
            $0.count >= 2 || $0.unicodeScalars.contains(where: { $0.value >= 0x4E00 })
        })

        var hits = [RAGHit]()
        hits.reserveCapacity(chunkMap.count)

        for (id, chunk) in chunkMap {
            let d = denseRank[id]
            let l = lexRank[id]
            var rrf = 0.0
            if let d { rrf += 1.0 / (rrfK + Double(d.rank)) }
            if let l { rrf += 0.9 / (rrfK + Double(l.rank)) }

            // Exact core-term coverage boost reduces semantic drift on acronyms/code symbols.
            var coverageBoost = 0.0
            if !queryTerms.isEmpty {
                let docTokens = Set(RAGTokenizer.tokenize(chunk.sourceName + " " + chunk.text))
                let matched = queryTerms.intersection(docTokens).count
                let ratio = Double(matched) / Double(queryTerms.count)
                coverageBoost = ratio * 0.008
            }

            // Gentle boost for meeting summaries & recent meetings when scores tie.
            var metaBoost = 0.0
            if chunk.sourceKind == .meetingSummary {
                metaBoost += 0.0025
            }
            if let ts = chunk.timestamp {
                let ageDays = max(0, now.timeIntervalSince(ts) / 86400.0)
                metaBoost += 0.002 / (1.0 + ageDays / 30.0)
            }

            let denseScore = d?.score ?? 0
            let lexicalScore = l?.score ?? 0
            let combined = rrf + coverageBoost + metaBoost + max(0, denseScore) * 0.004
            hits.append(RAGHit(
                chunk: chunk,
                denseScore: denseScore,
                lexicalScore: lexicalScore,
                rrfScore: rrf,
                rerankScore: nil,
                finalScore: combined
            ))
        }

        return hits.sorted { $0.finalScore > $1.finalScore }
    }

    public func rerank(
        query: String,
        candidates: [RAGHit],
        topK: Int,
        config: RerankConfig,
        credentials: RAGCredentials
    ) async -> (hits: [RAGHit], usedMode: RerankMode, fellBack: Bool) {
        guard !candidates.isEmpty else { return ([], .builtIn, false) }
        if config.mode == .builtIn {
            return (diversify(candidates, topK: topK), .builtIn, false)
        }

        let pool = Array(candidates.prefix(18))
        let docs = pool.map { item -> String in
            let header = item.chunk.locator.isEmpty ? item.chunk.sourceName : "\(item.chunk.sourceName) (\(item.chunk.locator))"
            return "\(header)\n\(item.chunk.text)"
        }
        let deadline = max(0.3, min(10.0, config.timeoutSeconds))

        do {
            let scored = try await withDeadline(seconds: deadline) {
                if let custom = self.customScorer {
                    return try await custom.score(
                        query: query,
                        documents: docs,
                        topN: min(pool.count, max(topK * 2, topK + 4)),
                        config: config,
                        credentials: credentials
                    )
                }
                switch config.mode {
                case .builtIn:
                    return []
                case .online:
                    return try await self.scoreOnline(
                        query: query,
                        documents: docs,
                        topN: min(pool.count, max(topK * 2, topK + 4)),
                        config: config,
                        credentials: credentials
                    )
                case .localGGUF:
                    return try await self.scoreLocalGGUF(
                        query: query,
                        documents: docs,
                        topN: min(pool.count, max(topK * 2, topK + 4)),
                        config: config,
                        credentials: credentials
                    )
                }
            }

            guard !scored.isEmpty else {
                return (diversify(candidates, topK: topK), .builtIn, true)
            }

            var reranked = [RAGHit]()
            for entry in scored {
                guard entry.index >= 0 && entry.index < pool.count else { continue }
                var hit = pool[entry.index]
                hit.rerankScore = entry.score
                hit.finalScore = entry.score
                reranked.append(hit)
            }
            reranked.sort { $0.finalScore > $1.finalScore }
            return (diversify(reranked, topK: topK), config.mode, false)
        } catch {
            // Strict circuit-breaker fallback: never delay or fail a live meeting answer.
            return (diversify(candidates, topK: topK), .builtIn, true)
        }
    }

    private func diversify(_ sorted: [RAGHit], topK: Int) -> [RAGHit] {
        let distinctSources = Set(sorted.map(\.chunk.sourceId)).count
        let maxPerSource = distinctSources >= 3 ? 3 : topK
        var perSource = [String: Int]()
        var selected = [RAGHit]()
        var overflow = [RAGHit]()

        for hit in sorted {
            let used = perSource[hit.chunk.sourceId] ?? 0
            if used < maxPerSource {
                selected.append(hit)
                perSource[hit.chunk.sourceId] = used + 1
                if selected.count >= topK { break }
            } else {
                overflow.append(hit)
            }
        }
        if selected.count < topK {
            for hit in overflow {
                selected.append(hit)
                if selected.count >= topK { break }
            }
        }
        return selected
    }

    private func scoreOnline(
        query: String,
        documents: [String],
        topN: Int,
        config: RerankConfig,
        credentials: RAGCredentials
    ) async throws -> [(index: Int, score: Double)] {
        let endpointRaw = config.onlineEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpointStr = endpointRaw.isEmpty ? config.onlineProvider.defaultEndpoint : endpointRaw
        guard let url = URL(string: endpointStr) else {
            throw RAGError.invalidConfiguration("Invalid online rerank endpoint.")
        }
        let key = credentials.rerankAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.onlineProvider != .compatible && key.isEmpty {
            throw RAGError.invalidConfiguration("Missing API key for \(config.onlineProvider.displayName) rerank.")
        }
        let model = config.onlineModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? config.onlineProvider.defaultModel : config.onlineModel

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        req.timeoutInterval = max(1.0, config.timeoutSeconds + 0.5)

        let body: [String: Any]
        switch config.onlineProvider {
        case .voyage:
            body = ["model": model, "query": query, "documents": documents, "top_k": topN]
        case .nvidia:
            body = [
                "model": model,
                "query": ["text": query],
                "passages": documents.map { ["text": $0] },
                "truncate": "END",
            ]
        case .openrouter, .jina, .cohere, .compatible:
            body = ["model": model, "query": query, "documents": documents, "top_n": topN]
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw RAGError.rerankFailed("Online rerank failed with HTTP \(code)")
        }
        return try Self.parseRerankResponse(data)
    }

    private func scoreLocalGGUF(
        query: String,
        documents: [String],
        topN: Int,
        config: RerankConfig,
        credentials: RAGCredentials
    ) async throws -> [(index: Int, score: Double)] {
        let modelPath: String
        if !credentials.customLocalRerankGGUFPath.isEmpty {
            modelPath = credentials.customLocalRerankGGUFPath
        } else if !config.customLocalGGUFPath.isEmpty {
            modelPath = config.customLocalGGUFPath
        } else if let spec = RAGCatalog.localRerankerModels.first(where: { $0.id == config.localModelId })
            ?? RAGCatalog.localRerankerModels.first
        {
            modelPath = await serverHost.rerankModelURL(for: spec).path
        } else {
            throw RAGError.modelNotInstalled("No local rerank GGUF model selected.")
        }

        let baseURL = try await serverHost.ensureRunning(slot: .rerank, modelPath: modelPath)
        var req = URLRequest(url: baseURL.appendingPathComponent("v1/rerank"))
        req.httpMethod = "POST"
        req.setValue("Bearer \(serverHost.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = max(1.0, config.timeoutSeconds + 0.5)
        let body: [String: Any] = [
            "model": config.localModelId,
            "query": query,
            "documents": documents,
            "top_n": topN,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw RAGError.rerankFailed("Local rerank failed with HTTP \(code)")
        }
        return try Self.parseRerankResponse(data)
    }

    /// Parses Cohere (`results`), Voyage/llama.cpp (`data`), and NVIDIA NIM (`rankings`) shapes uniformly.
    public static func parseRerankResponse(_ data: Data) throws -> [(index: Int, score: Double)] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw RAGError.rerankFailed("Invalid JSON in rerank response.")
        }
        let rows = (json["results"] as? [[String: Any]])
            ?? (json["data"] as? [[String: Any]])
            ?? (json["rankings"] as? [[String: Any]])
        guard let rows else {
            throw RAGError.rerankFailed("Rerank response missing results/data/rankings array.")
        }
        return rows.compactMap { row in
            guard let idx = row["index"] as? Int else { return nil }
            let score = (row["relevance_score"] as? NSNumber)?.doubleValue
                ?? (row["score"] as? NSNumber)?.doubleValue
                ?? (row["logit"] as? NSNumber)?.doubleValue
            guard let score, score.isFinite else { return nil }
            return (idx, score)
        }
    }
}

private func withDeadline<T: Sendable>(
    seconds: Double,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask {
            try await operation()
        }
        group.addTask {
            try await Task.sleep(for: .seconds(seconds))
            throw RAGError.rerankFailed("Rerank timed out after \(seconds)s")
        }
        guard let first = try await group.next() else {
            throw RAGError.rerankFailed("Rerank produced no result")
        }
        group.cancelAll()
        return first
    }
}
