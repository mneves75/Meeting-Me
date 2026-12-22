import Foundation

public struct RAGCredentials: Sendable {
    public var embeddingAPIKey: String
    public var rerankAPIKey: String
    public var ollamaBaseURL: String
    public var customLocalEmbeddingGGUFPath: String
    public var customLocalRerankGGUFPath: String

    public init(
        embeddingAPIKey: String = "",
        rerankAPIKey: String = "",
        ollamaBaseURL: String = "http://127.0.0.1:11434",
        customLocalEmbeddingGGUFPath: String = "",
        customLocalRerankGGUFPath: String = ""
    ) {
        self.embeddingAPIKey = embeddingAPIKey
        self.rerankAPIKey = rerankAPIKey
        self.ollamaBaseURL = ollamaBaseURL
        self.customLocalEmbeddingGGUFPath = customLocalEmbeddingGGUFPath
        self.customLocalRerankGGUFPath = customLocalRerankGGUFPath
    }
}

public protocol EmbeddingClientProtocol: Sendable {
    func embed(texts: [String], isQuery: Bool, spec: EmbeddingModelSpec, credentials: RAGCredentials) async throws -> [[Float]]
    func probeDimensions(spec: EmbeddingModelSpec, credentials: RAGCredentials) async throws -> Int
}

public struct OllamaModelInfo: Equatable, Identifiable, Sendable {
    public var name: String
    public var sizeBytes: Int64
    public var id: String { name }

    public init(name: String, sizeBytes: Int64) {
        self.name = name
        self.sizeBytes = sizeBytes
    }
}

/// Unified embedding client supporting:
/// - Route A: Local standalone `llama-server --embedding` (GGUF Metal)
/// - Route C: Local Ollama (`/api/embed` with `/api/embeddings` fallback)
/// - Online: OpenAI, Gemini, OpenRouter, NVIDIA NIM, LiteLLM, Sidrune, 9Router, AgentRouter, Compatible
public struct UniversalEmbeddingClient: EmbeddingClientProtocol {
    public let serverHost: LocalServerHost
    private let session: URLSession

    public init(serverHost: LocalServerHost = .shared, session: URLSession = .shared) {
        self.serverHost = serverHost
        self.session = session
    }

    public static let retiredGeminiEmbeddingModels: Set<String> = [
        "text-embedding-004", "embedding-2-preview", "embedding-001", "embedding-gecko-001",
    ]

    public func probeDimensions(spec: EmbeddingModelSpec, credentials: RAGCredentials) async throws -> Int {
        let vectors = try await embed(texts: ["dimension probe"], isQuery: true, spec: spec, credentials: credentials)
        guard let first = vectors.first, !first.isEmpty else {
            throw RAGError.embeddingFailed("Embedding probe returned empty vector.")
        }
        return first.count
    }

    public func embed(
        texts: [String],
        isQuery: Bool,
        spec: EmbeddingModelSpec,
        credentials: RAGCredentials
    ) async throws -> [[Float]] {
        guard !texts.isEmpty else { return [] }
        let prepared = texts.map { raw -> String in
            let prefix = isQuery ? spec.queryPrefix : spec.documentPrefix
            let limit = max(256, spec.maxInputChars)
            let clipped = raw.count > limit ? String(raw.prefix(limit)) : raw
            return prefix + clipped
        }

        let batchSize = spec.backend.isLocal ? 16 : 32
        var allVectors = [[Float]]()
        allVectors.reserveCapacity(prepared.count)

        var idx = 0
        while idx < prepared.count {
            try Task.checkCancellation()
            let end = min(prepared.count, idx + batchSize)
            let batch = Array(prepared[idx..<end])
            let vectors: [[Float]]
            switch spec.backend {
            case .localGGUF:
                vectors = try await embedLocalGGUF(batch: batch, spec: spec, credentials: credentials)
            case .ollama:
                vectors = try await embedOllama(batch: batch, spec: spec, credentials: credentials)
            case .gemini:
                vectors = try await embedGemini(batch: batch, isQuery: isQuery, spec: spec, credentials: credentials)
            case .openai, .openrouter, .nvidia, .litellm, .sidrune, .nineRouter, .agentRouter, .compatible:
                vectors = try await embedOpenAICompatible(batch: batch, isQuery: isQuery, spec: spec, credentials: credentials)
            }
            guard vectors.count == batch.count else {
                throw RAGError.embeddingFailed("Embedding count mismatch: expected \(batch.count), got \(vectors.count).")
            }
            for vec in vectors {
                guard let normalized = VectorMath.normalize(vec) else {
                    throw RAGError.embeddingFailed("Embedding backend returned invalid or zero vector.")
                }
                allVectors.append(normalized)
            }
            idx = end
        }
        return allVectors
    }

    private func embedLocalGGUF(batch: [String], spec: EmbeddingModelSpec, credentials: RAGCredentials) async throws -> [[Float]] {
        let modelPath: String
        if !credentials.customLocalEmbeddingGGUFPath.isEmpty {
            modelPath = credentials.customLocalEmbeddingGGUFPath
        } else if let url = await serverHost.embeddingModelURL(for: spec) {
            modelPath = url.path
        } else {
            throw RAGError.modelNotInstalled("No local GGUF file configured for \(spec.displayName).")
        }
        let baseURL = try await serverHost.ensureRunning(slot: .embedding, modelPath: modelPath)
        let endpoint = baseURL.appendingPathComponent("v1/embeddings")
        return try await postOpenAIEmbeddings(
            endpoint: endpoint,
            apiKey: serverHost.apiKey,
            model: spec.modelId,
            inputs: batch,
            extraFields: [:]
        )
    }

    private func embedOllama(batch: [String], spec: EmbeddingModelSpec, credentials: RAGCredentials) async throws -> [[Float]] {
        let base = (spec.endpoint.isEmpty ? credentials.ollamaBaseURL : spec.endpoint)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let embedURL = URL(string: base + "/api/embed") else {
            throw RAGError.invalidConfiguration("Invalid Ollama URL: \(base)")
        }

        var req = URLRequest(url: embedURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 60
        let payload: [String: Any] = ["model": spec.modelId, "input": batch]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                let embeddings = json["embeddings"] as? [[NSNumber]]
            {
                return embeddings.map { $0.map(\.floatValue) }
            }
        }
        // Fallback for older Ollama servers that only expose `/api/embeddings` (single prompt).
        guard let legacyURL = URL(string: base + "/api/embeddings") else {
            throw RAGError.embeddingFailed("Ollama /api/embed failed.")
        }
        var out = [[Float]]()
        for item in batch {
            var lReq = URLRequest(url: legacyURL)
            lReq.httpMethod = "POST"
            lReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            lReq.timeoutInterval = 45
            lReq.httpBody = try JSONSerialization.data(withJSONObject: ["model": spec.modelId, "prompt": item])
            let (lData, lResp) = try await session.data(for: lReq)
            guard let lHTTP = lResp as? HTTPURLResponse, (200...299).contains(lHTTP.statusCode),
                let json = try JSONSerialization.jsonObject(with: lData) as? [String: Any],
                let emb = json["embedding"] as? [NSNumber]
            else {
                let errBody = String(data: lData, encoding: .utf8) ?? ""
                throw RAGError.embeddingFailed("Ollama embedding failed: \(errBody.prefix(200))")
            }
            out.append(emb.map(\.floatValue))
        }
        return out
    }

    private func embedGemini(
        batch: [String],
        isQuery: Bool,
        spec: EmbeddingModelSpec,
        credentials: RAGCredentials
    ) async throws -> [[Float]] {
        let key = credentials.embeddingAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw RAGError.invalidConfiguration("Missing Gemini API key.") }
        let normalizedModel = spec.modelId.replacingOccurrences(of: "models/", with: "")
        guard !Self.retiredGeminiEmbeddingModels.contains(normalizedModel.lowercased()) else {
            throw RAGError.invalidConfiguration("Gemini model '\(normalizedModel)' has been retired. Use gemini-embedding-001 or gemini-embedding-2.")
        }
        let base = (spec.endpoint.isEmpty ? "https://generativelanguage.googleapis.com/v1beta" : spec.endpoint)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let urlStr = "\(base)/models/\(normalizedModel):batchEmbedContents"
        guard let url = URL(string: urlStr) else {
            throw RAGError.invalidConfiguration("Invalid Gemini embedding URL.")
        }
        let taskType = isQuery ? "RETRIEVAL_QUERY" : "RETRIEVAL_DOCUMENT"
        let requests: [[String: Any]] = batch.map { text in
            var entry: [String: Any] = [
                "model": "models/\(normalizedModel)",
                "taskType": taskType,
                "content": ["parts": [["text": text]]],
            ]
            if spec.dimensions > 0 {
                entry["outputDimensionality"] = spec.dimensions
            }
            return entry
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        req.timeoutInterval = 45
        req.httpBody = try JSONSerialization.data(withJSONObject: ["requests": requests])

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let errBody = String(data: data, encoding: .utf8) ?? ""
            throw RAGError.embeddingFailed("Gemini embedding error: \(errBody.prefix(260))")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let embeddings = json["embeddings"] as? [[String: Any]]
        else {
            throw RAGError.embeddingFailed("Malformed Gemini batchEmbedContents response.")
        }
        return try embeddings.map { item in
            guard let vals = item["values"] as? [NSNumber] else {
                throw RAGError.embeddingFailed("Missing values array in Gemini embedding.")
            }
            return vals.map(\.floatValue)
        }
    }

    private func embedOpenAICompatible(
        batch: [String],
        isQuery: Bool,
        spec: EmbeddingModelSpec,
        credentials: RAGCredentials
    ) async throws -> [[Float]] {
        let endpointStr = normalizedEmbeddingsEndpoint(spec.endpoint, backend: spec.backend)
        guard let endpoint = URL(string: endpointStr) else {
            throw RAGError.invalidConfiguration("Invalid embedding endpoint URL: \(endpointStr)")
        }
        let key = credentials.embeddingAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if spec.backend != .compatible && spec.backend != .litellm && key.isEmpty {
            throw RAGError.invalidConfiguration("Missing API key for \(spec.backend.displayName).")
        }
        var extra = [String: Any]()
        if spec.backend == .nvidia {
            extra["input_type"] = isQuery ? "query" : "passage"
            extra["truncate"] = "END"
        }
        return try await postOpenAIEmbeddings(
            endpoint: endpoint,
            apiKey: key,
            model: spec.modelId,
            inputs: batch,
            extraFields: extra
        )
    }

    private func postOpenAIEmbeddings(
        endpoint: URL,
        apiKey: String,
        model: String,
        inputs: [String],
        extraFields: [String: Any]
    ) async throws -> [[Float]] {
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        req.timeoutInterval = 60

        var body: [String: Any] = ["model": model, "input": inputs]
        for (k, v) in extraFields { body[k] = v }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            let errBody = String(data: data, encoding: .utf8) ?? ""
            throw RAGError.embeddingFailed("Embedding HTTP \(code): \(errBody.prefix(260))")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let rows = json["data"] as? [[String: Any]]
        else {
            throw RAGError.embeddingFailed("Malformed /v1/embeddings response.")
        }
        let sorted = rows.sorted { ($0["index"] as? Int ?? 0) < ($1["index"] as? Int ?? 0) }
        return try sorted.map { row in
            guard let vec = row["embedding"] as? [NSNumber] else {
                throw RAGError.embeddingFailed("Missing embedding array in response row.")
            }
            return vec.map(\.floatValue)
        }
    }

    private func normalizedEmbeddingsEndpoint(_ raw: String, backend: EmbeddingBackendKind) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            if trimmed.hasSuffix("/embeddings") { return trimmed }
            let clean = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if clean.hasSuffix("/chat/completions") {
                return clean.replacingOccurrences(of: "/chat/completions", with: "/embeddings")
            }
            return clean + "/embeddings"
        }
        switch backend {
        case .openai: return "https://api.openai.com/v1/embeddings"
        case .openrouter: return "https://openrouter.ai/api/v1/embeddings"
        case .nvidia: return "https://integrate.api.nvidia.com/v1/embeddings"
        case .litellm: return "http://127.0.0.1:4000/v1/embeddings"
        case .sidrune: return "https://global.sidrune.ai/v1/embeddings"
        case .nineRouter: return "http://127.0.0.1:20128/v1/embeddings"
        case .agentRouter: return "https://agentrouter.org/v1/embeddings"
        default: return "http://127.0.0.1:11434/v1/embeddings"
        }
    }

    /// Queries a local Ollama server for installed models (Route C discovery).
    public static func listOllamaModels(baseURL: String = "http://127.0.0.1:11434") async throws -> [OllamaModelInfo] {
        let clean = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: clean + "/api/tags") else {
            throw RAGError.invalidConfiguration("Invalid Ollama URL.")
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 4
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let models = json["models"] as? [[String: Any]]
        else {
            throw RAGError.embeddingFailed("Could not reach Ollama at \(clean).")
        }
        let mapped = models.compactMap { row -> OllamaModelInfo? in
            guard let name = row["name"] as? String else { return nil }
            let size = (row["size"] as? NSNumber)?.int64Value ?? 0
            return OllamaModelInfo(name: name, sizeBytes: size)
        }
        // Sort obvious embedding models to the top for instant discovery.
        return mapped.sorted { a, b in
            let ae = Self.looksLikeEmbeddingModelID(a.name)
            let be = Self.looksLikeEmbeddingModelID(b.name)
            if ae != be { return ae }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    public static func looksLikeEmbeddingModelID(_ id: String) -> Bool {
        let low = id.lowercased()
        let hints = ["embed", "bge-", "bge_", "e5-", "nomic", "mxbai", "gte-", "jina-embed", "snowflake-arctic-embed", "voyage", "text-embedding", "nv-embed"]
        return hints.contains { low.contains($0) }
    }

    public static func knownDimensionsHint(for modelId: String) -> Int? {
        let low = modelId.lowercased()
        if low.contains("text-embedding-3-small") || low.contains("ada-002") { return 1536 }
        if low.contains("text-embedding-3-large") { return 3072 }
        if low.contains("gemini-embedding-001") || low.contains("gemini-embedding-2") { return 3072 }
        if low.contains("nv-embedqa-1b") || low.contains("embedqa") { return 2048 }
        if low.contains("qwen3-embedding-0.6b") || low.contains("qwen3-embedding:0.6b") || low.contains("bge-m3") || low.contains("bge-large") || low.contains("mxbai-embed-large") { return 1024 }
        if low.contains("nomic-embed") || low.contains("bge-base") || low.contains("embeddinggemma") { return 768 }
        if low.contains("e5-small") || low.contains("minilm") || low.contains("bge-small") { return 384 }
        return nil
    }

    /// Scans live available embedding models from the configured provider API.
    /// Returns only verified embedding-capable models (excluding retired Gemini models).
    public static func discoverEmbeddingModels(
        backend: EmbeddingBackendKind,
        baseURL: String,
        apiKey: String
    ) async throws -> [DiscoveredEmbeddingModel] {
        switch backend {
        case .localGGUF:
            return RAGCatalog.localEmbeddingModels.map {
                DiscoveredEmbeddingModel(id: $0.modelId, displayName: $0.displayName, dimensionsHint: $0.dimensions)
            }
        case .ollama:
            let models = try await listOllamaModels(baseURL: baseURL)
            return models.map { m in
                let sizeText = ByteCountFormatter.string(fromByteCount: m.sizeBytes, countStyle: .file)
                return DiscoveredEmbeddingModel(
                    id: m.name,
                    displayName: m.name,
                    dimensionsHint: knownDimensionsHint(for: m.name),
                    note: looksLikeEmbeddingModelID(m.name) ? "Embedding · \(sizeText)" : sizeText
                )
            }
        case .gemini:
            return try await discoverGeminiEmbeddingModels(baseURL: baseURL, apiKey: apiKey)
        case .openrouter:
            return try await discoverOpenRouterEmbeddingModels(apiKey: apiKey)
        case .openai, .nvidia, .litellm, .sidrune, .nineRouter, .agentRouter, .compatible:
            return try await discoverOpenAICompatibleEmbeddingModels(backend: backend, baseURL: baseURL, apiKey: apiKey)
        }
    }

    private static func discoverGeminiEmbeddingModels(baseURL: String, apiKey: String) async throws -> [DiscoveredEmbeddingModel] {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw RAGError.invalidConfiguration("Missing Gemini API key.") }
        let base = (baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "https://generativelanguage.googleapis.com/v1beta"
            : baseURL.trimmingCharacters(in: .whitespacesAndNewlines))
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/models?pageSize=200") else {
            throw RAGError.invalidConfiguration("Invalid Gemini base URL.")
        }
        var req = URLRequest(url: url)
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        req.timeoutInterval = 15
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let rows = json["models"] as? [[String: Any]]
        else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw RAGError.embeddingFailed("Failed to list Gemini models (HTTP \(code)).")
        }
        var out = [DiscoveredEmbeddingModel]()
        for row in rows {
            guard let rawName = row["name"] as? String else { continue }
            let methods = row["supportedGenerationMethods"] as? [String] ?? []
            guard methods.contains("embedContent") || methods.contains("batchEmbedContents") else { continue }
            let short = rawName.replacingOccurrences(of: "models/", with: "")
            guard !retiredGeminiEmbeddingModels.contains(short.lowercased()) else { continue }
            let ctx = (row["inputTokenLimit"] as? NSNumber)?.intValue
            let label = (row["displayName"] as? String) ?? short
            out.append(DiscoveredEmbeddingModel(
                id: short,
                displayName: label == short ? short : "\(short) · \(label)",
                dimensionsHint: knownDimensionsHint(for: short),
                contextLength: ctx
            ))
        }
        return out.sorted { $0.id < $1.id }
    }

    private static func discoverOpenRouterEmbeddingModels(apiKey: String) async throws -> [DiscoveredEmbeddingModel] {
        // OpenRouter publishes a dedicated embeddings catalog endpoint.
        let url = URL(string: "https://openrouter.ai/api/v1/embeddings/models")!
        var req = URLRequest(url: url)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        req.timeoutInterval = 15
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let rows = json["data"] as? [[String: Any]]
        else {
            return try await discoverOpenAICompatibleEmbeddingModels(
                backend: .openrouter, baseURL: "https://openrouter.ai/api/v1", apiKey: apiKey
            )
        }
        return rows.compactMap { row -> DiscoveredEmbeddingModel? in
            guard let id = row["id"] as? String else { return nil }
            let ctx = (row["context_length"] as? NSNumber)?.intValue
            let name = row["name"] as? String
            return DiscoveredEmbeddingModel(
                id: id,
                displayName: name ?? id,
                dimensionsHint: knownDimensionsHint(for: id),
                contextLength: ctx
            )
        }.sorted { $0.id < $1.id }
    }

    private static func discoverOpenAICompatibleEmbeddingModels(
        backend: EmbeddingBackendKind,
        baseURL: String,
        apiKey: String
    ) async throws -> [DiscoveredEmbeddingModel] {
        var clean = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if clean.hasSuffix("/embeddings") {
            clean = String(clean.dropLast("/embeddings".count))
        } else if clean.hasSuffix("/chat/completions") {
            clean = String(clean.dropLast("/chat/completions".count))
        }
        if clean.isEmpty {
            switch backend {
            case .openai: clean = "https://api.openai.com/v1"
            case .openrouter: clean = "https://openrouter.ai/api/v1"
            case .nvidia: clean = "https://integrate.api.nvidia.com/v1"
            case .litellm: clean = "http://127.0.0.1:4000/v1"
            case .sidrune: clean = "https://global.sidrune.ai/v1"
            case .nineRouter: clean = "http://localhost:20128/v1"
            case .agentRouter: clean = "https://agentrouter.org/v1"
            default: clean = "http://127.0.0.1:11434/v1"
            }
        }
        guard let url = URL(string: clean + "/models") else {
            throw RAGError.invalidConfiguration("Invalid models URL: \(clean)/models")
        }
        var req = URLRequest(url: url)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        req.timeoutInterval = 15

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw RAGError.embeddingFailed("Failed to list models from \(backend.displayName) (HTTP \(code)).")
        }
        let json = try JSONSerialization.jsonObject(with: data)
        let rows: [[String: Any]]
        if let dict = json as? [String: Any], let arr = dict["data"] as? [[String: Any]] {
            rows = arr
        } else if let arr = json as? [[String: Any]] {
            rows = arr
        } else {
            throw RAGError.embeddingFailed("Unexpected /models payload.")
        }
        let allIDs = rows.compactMap { $0["id"] as? String }.sorted()
        let embeddingIDs = allIDs.filter { looksLikeEmbeddingModelID($0) }
        let chosen = embeddingIDs.isEmpty ? allIDs : embeddingIDs
        let fallbackNote = embeddingIDs.isEmpty ? "Server did not filter embedding capability" : ""
        return chosen.map { id in
            DiscoveredEmbeddingModel(
                id: id,
                displayName: id,
                dimensionsHint: knownDimensionsHint(for: id),
                note: fallbackNote
            )
        }
    }
}
