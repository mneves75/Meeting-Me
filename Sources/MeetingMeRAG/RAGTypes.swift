import Foundation

public enum EmbeddingBackendKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case localGGUF
    case ollama
    case openai
    case gemini
    case openrouter
    case nvidia
    case litellm
    case sidrune
    case nineRouter
    case agentRouter
    case compatible

    public var id: String { rawValue }

    public var isLocal: Bool {
        self == .localGGUF || self == .ollama
    }

    public var isOnlinePaid: Bool {
        !isLocal
    }

    public var displayName: String {
        switch self {
        case .localGGUF: return "Local GGUF (llama.cpp)"
        case .ollama: return "Ollama (Local)"
        case .openai: return "OpenAI"
        case .gemini: return "Gemini"
        case .openrouter: return "OpenRouter"
        case .nvidia: return "NVIDIA NIM"
        case .litellm: return "LiteLLM"
        case .sidrune: return "Sidrune"
        case .nineRouter: return "9Router"
        case .agentRouter: return "AgentRouter"
        case .compatible: return "OpenAI Compatible"
        }
    }
}

public struct EmbeddingModelSpec: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var backend: EmbeddingBackendKind
    public var modelId: String
    public var displayName: String
    public var dimensions: Int
    public var queryPrefix: String
    public var documentPrefix: String
    public var maxInputChars: Int
    public var endpoint: String
    public var downloadURL: String?
    public var expectedBytes: Int64?
    public var sha256: String?
    public var localFileName: String?

    public init(
        backend: EmbeddingBackendKind,
        modelId: String,
        displayName: String,
        dimensions: Int,
        queryPrefix: String = "",
        documentPrefix: String = "",
        maxInputChars: Int = 16_000,
        endpoint: String = "",
        downloadURL: String? = nil,
        expectedBytes: Int64? = nil,
        sha256: String? = nil,
        localFileName: String? = nil
    ) {
        self.backend = backend
        self.modelId = modelId
        self.displayName = displayName
        self.dimensions = dimensions
        self.queryPrefix = queryPrefix
        self.documentPrefix = documentPrefix
        self.maxInputChars = maxInputChars
        self.endpoint = endpoint
        self.downloadURL = downloadURL
        self.expectedBytes = expectedBytes
        self.sha256 = sha256
        self.localFileName = localFileName
    }

    public var id: String { spaceKey }

    /// Community-benchmarked optimal target chunk size (in mixed CJK/Latin characters) for this model.
    public var recommendedChunkChars: Int {
        let low = modelId.lowercased()
        if low.contains("nomic") { return 1000 }
        if low.contains("nv-embed") || low.contains("embedqa") || low.contains("e5-small") || low.contains("minilm") { return 900 }
        if low.contains("gemini-embedding") { return 1600 }
        if low.contains("text-embedding-3-large") { return 1800 }
        if low.contains("qwen3-embedding") || low.contains("bge-m3") || low.contains("text-embedding-3-small") { return 1400 }
        return 1400
    }

    /// Filesystem-safe canonical vector-space key: `<backend>__<normalized-model>__<dims>`.
    /// Two vectors are only comparable when they share the exact same `spaceKey`.
    public var spaceKey: String {
        let normalized = Self.sanitize(modelId.replacingOccurrences(of: "models/", with: ""))
        return "\(backend.rawValue)__\(normalized)__\(max(0, dimensions))"
    }

    public static func sanitize(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var out = ""
        var prevDash = false
        for scalar in lower.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "." || scalar == "_" {
                out.unicodeScalars.append(scalar)
                prevDash = false
            } else if !prevDash {
                out.append("-")
                prevDash = true
            }
        }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "-._"))
        return trimmed.isEmpty ? "default" : String(trimmed.prefix(80))
    }
}

public struct LocalRerankerSpec: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var displayName: String
    public var localFileName: String
    public var downloadURL: String
    public var expectedBytes: Int64
    public var sha256: String?
    public var note: String

    public init(
        id: String,
        displayName: String,
        localFileName: String,
        downloadURL: String,
        expectedBytes: Int64,
        sha256: String? = nil,
        note: String = ""
    ) {
        self.id = id
        self.displayName = displayName
        self.localFileName = localFileName
        self.downloadURL = downloadURL
        self.expectedBytes = expectedBytes
        self.sha256 = sha256
        self.note = note
    }
}

public enum RerankMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case builtIn
    case online
    case localGGUF

    public var id: String { rawValue }
}

public enum OnlineRerankProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case openrouter
    case nvidia
    case jina
    case voyage
    case cohere
    case compatible

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openrouter: return "OpenRouter"
        case .nvidia: return "NVIDIA NIM"
        case .jina: return "Jina AI"
        case .voyage: return "Voyage AI"
        case .cohere: return "Cohere"
        case .compatible: return "Compatible / Custom"
        }
    }

    public var defaultEndpoint: String {
        switch self {
        case .openrouter: return "https://openrouter.ai/api/v1/rerank"
        case .nvidia: return "https://ai.api.nvidia.com/v1/retrieval/nvidia/llama-3_2-nv-rerankqa-1b-v2/reranking"
        case .jina: return "https://api.jina.ai/v1/rerank"
        case .voyage: return "https://api.voyageai.com/v1/rerank"
        case .cohere: return "https://api.cohere.com/v2/rerank"
        case .compatible: return ""
        }
    }

    public var defaultModel: String {
        switch self {
        case .openrouter: return "cohere/rerank-v3.5"
        case .nvidia: return "nvidia/llama-3.2-nv-rerankqa-1b-v2"
        case .jina: return "jina-reranker-v2-base-multilingual"
        case .voyage: return "rerank-2.5-lite"
        case .cohere: return "rerank-v3.5"
        case .compatible: return "bge-reranker-v2-m3"
        }
    }
}

public struct RerankConfig: Codable, Equatable, Sendable {
    public var mode: RerankMode = .builtIn
    public var onlineProvider: OnlineRerankProvider = .jina
    public var onlineModel: String = "jina-reranker-v2-base-multilingual"
    public var onlineEndpoint: String = ""
    public var localModelId: String = "bge-reranker-v2-m3-q4"
    public var customLocalGGUFPath: String = ""
    public var timeoutSeconds: Double = 1.2

    public init(
        mode: RerankMode = .builtIn,
        onlineProvider: OnlineRerankProvider = .jina,
        onlineModel: String = "jina-reranker-v2-base-multilingual",
        onlineEndpoint: String = "",
        localModelId: String = "bge-reranker-v2-m3-q4",
        customLocalGGUFPath: String = "",
        timeoutSeconds: Double = 1.2
    ) {
        self.mode = mode
        self.onlineProvider = onlineProvider
        self.onlineModel = onlineModel
        self.onlineEndpoint = onlineEndpoint
        self.localModelId = localModelId
        self.customLocalGGUFPath = customLocalGGUFPath
        self.timeoutSeconds = timeoutSeconds
    }
}

public struct RAGProject: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var folderPaths: [String]
    public var ignorePatterns: [String]
    public var maxFileSizeMB: Int
    public var createdAt: Date
    public var updatedAt: Date

    public static let defaultIgnorePatterns: [String] = [
        ".git", ".svn", ".hg", ".DS_Store", "node_modules", "dist", "build",
        ".build", "DerivedData", "__pycache__", ".venv", "venv", "target", ".next", "Pods",
    ]

    public init(
        id: UUID = UUID(),
        name: String,
        folderPaths: [String] = [],
        ignorePatterns: [String] = defaultIgnorePatterns,
        maxFileSizeMB: Int = 20,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.folderPaths = folderPaths
        self.ignorePatterns = ignorePatterns
        self.maxFileSizeMB = maxFileSizeMB
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public enum IndexedFileStatus: String, Codable, Sendable {
    case ready
    case ocrRequired = "ocr_required"
    case failed
    case skipped
}

public struct IndexedFileRecord: Codable, Equatable, Sendable {
    public var relativePath: String
    public var absolutePath: String
    public var mtime: Double
    public var size: Int64
    public var sha256: String
    public var status: IndexedFileStatus
    public var chunkCount: Int
    public var errorMessage: String?

    public init(
        relativePath: String,
        absolutePath: String,
        mtime: Double,
        size: Int64,
        sha256: String,
        status: IndexedFileStatus,
        chunkCount: Int,
        errorMessage: String? = nil
    ) {
        self.relativePath = relativePath
        self.absolutePath = absolutePath
        self.mtime = mtime
        self.size = size
        self.sha256 = sha256
        self.status = status
        self.chunkCount = chunkCount
        self.errorMessage = errorMessage
    }
}

public struct ProjectIndexStatus: Equatable, Sendable {
    public var projectId: UUID
    public var spaceKey: String
    public var exists: Bool
    public var fileCount: Int
    public var readyFileCount: Int
    public var ocrRequiredCount: Int
    public var failedCount: Int
    public var chunkCount: Int
    public var lastIndexedAt: Date?
    public var databaseBytes: Int64

    public init(
        projectId: UUID,
        spaceKey: String,
        exists: Bool = false,
        fileCount: Int = 0,
        readyFileCount: Int = 0,
        ocrRequiredCount: Int = 0,
        failedCount: Int = 0,
        chunkCount: Int = 0,
        lastIndexedAt: Date? = nil,
        databaseBytes: Int64 = 0
    ) {
        self.projectId = projectId
        self.spaceKey = spaceKey
        self.exists = exists
        self.fileCount = fileCount
        self.readyFileCount = readyFileCount
        self.ocrRequiredCount = ocrRequiredCount
        self.failedCount = failedCount
        self.chunkCount = chunkCount
        self.lastIndexedAt = lastIndexedAt
        self.databaseBytes = databaseBytes
    }
}

public struct MeetingsIndexStatus: Equatable, Sendable {
    public var spaceKey: String
    public var exists: Bool
    public var meetingCount: Int
    public var chunkCount: Int
    public var lastIndexedAt: Date?
    public var databaseBytes: Int64

    public init(
        spaceKey: String,
        exists: Bool = false,
        meetingCount: Int = 0,
        chunkCount: Int = 0,
        lastIndexedAt: Date? = nil,
        databaseBytes: Int64 = 0
    ) {
        self.spaceKey = spaceKey
        self.exists = exists
        self.meetingCount = meetingCount
        self.chunkCount = chunkCount
        self.lastIndexedAt = lastIndexedAt
        self.databaseBytes = databaseBytes
    }
}

public struct ModelSpaceSummary: Identifiable, Equatable, Sendable {
    public var spaceKey: String
    public var spec: EmbeddingModelSpec?
    public var projectCount: Int
    public var hasMeetingsIndex: Bool
    public var totalBytes: Int64
    public var createdAt: Date?

    public var id: String { spaceKey }

    public init(
        spaceKey: String,
        spec: EmbeddingModelSpec?,
        projectCount: Int,
        hasMeetingsIndex: Bool,
        totalBytes: Int64,
        createdAt: Date?
    ) {
        self.spaceKey = spaceKey
        self.spec = spec
        self.projectCount = projectCount
        self.hasMeetingsIndex = hasMeetingsIndex
        self.totalBytes = totalBytes
        self.createdAt = createdAt
    }
}

public enum ChunkSourceKind: String, Codable, Sendable {
    case document
    case meetingSummary = "meeting_summary"
    case meetingTranscript = "meeting_transcript"
}

public struct RAGChunk: Codable, Equatable, Sendable {
    public var id: Int64
    public var sourceKind: ChunkSourceKind
    public var sourceId: String
    public var sourceName: String
    public var locator: String
    public var chunkIndex: Int
    public var text: String
    public var timestamp: Date?

    public init(
        id: Int64 = 0,
        sourceKind: ChunkSourceKind,
        sourceId: String,
        sourceName: String,
        locator: String,
        chunkIndex: Int,
        text: String,
        timestamp: Date? = nil
    ) {
        self.id = id
        self.sourceKind = sourceKind
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.locator = locator
        self.chunkIndex = chunkIndex
        self.text = text
        self.timestamp = timestamp
    }
}

public struct RAGHit: Equatable, Sendable {
    public var chunk: RAGChunk
    public var denseScore: Double
    public var lexicalScore: Double
    public var rrfScore: Double
    public var rerankScore: Double?
    public var finalScore: Double

    public init(
        chunk: RAGChunk,
        denseScore: Double,
        lexicalScore: Double,
        rrfScore: Double,
        rerankScore: Double? = nil,
        finalScore: Double
    ) {
        self.chunk = chunk
        self.denseScore = denseScore
        self.lexicalScore = lexicalScore
        self.rrfScore = rrfScore
        self.rerankScore = rerankScore
        self.finalScore = finalScore
    }
}

public struct RAGSnippet: Codable, Equatable, Hashable, Sendable {
    public var sourceName: String
    public var locator: String
    public var sourceKind: ChunkSourceKind
    public var text: String
    public var score: Double

    public init(
        sourceName: String,
        locator: String,
        sourceKind: ChunkSourceKind,
        text: String,
        score: Double
    ) {
        self.sourceName = sourceName
        self.locator = locator
        self.sourceKind = sourceKind
        self.text = text
        self.score = score
    }

    public var citationLabel: String {
        locator.isEmpty ? sourceName : "\(sourceName) (\(locator))"
    }
}

public struct RAGRetrievalResult: Equatable, Sendable {
    public var snippets: [RAGSnippet]
    public var usedRerankMode: RerankMode
    public var fellBackToLexical: Bool
    public var fellBackFromRerank: Bool
    public var elapsedMs: Int

    public init(
        snippets: [RAGSnippet],
        usedRerankMode: RerankMode,
        fellBackToLexical: Bool = false,
        fellBackFromRerank: Bool = false,
        elapsedMs: Int = 0
    ) {
        self.snippets = snippets
        self.usedRerankMode = usedRerankMode
        self.fellBackToLexical = fellBackToLexical
        self.fellBackFromRerank = fellBackFromRerank
        self.elapsedMs = elapsedMs
    }
}

public struct FolderScanPreview: Equatable, Sendable {
    public var totalFiles: Int
    public var readableFiles: Int
    public var skippedFiles: Int
    public var estimatedChars: Int
    public var estimatedTokens: Int { max(1, estimatedChars / 3) }

    public init(totalFiles: Int, readableFiles: Int, skippedFiles: Int, estimatedChars: Int) {
        self.totalFiles = totalFiles
        self.readableFiles = readableFiles
        self.skippedFiles = skippedFiles
        self.estimatedChars = estimatedChars
    }
}

public struct IndexingProgress: Equatable, Sendable {
    public var phase: String
    public var completedFiles: Int
    public var totalFiles: Int
    public var currentFile: String
    public var completedChunks: Int
    public var totalChunks: Int

    public var fraction: Double {
        if totalChunks > 0 { return min(1, max(0, Double(completedChunks) / Double(totalChunks))) }
        if totalFiles > 0 { return min(1, max(0, Double(completedFiles) / Double(totalFiles))) }
        return 0
    }

    public init(
        phase: String,
        completedFiles: Int = 0,
        totalFiles: Int = 0,
        currentFile: String = "",
        completedChunks: Int = 0,
        totalChunks: Int = 0
    ) {
        self.phase = phase
        self.completedFiles = completedFiles
        self.totalFiles = totalFiles
        self.currentFile = currentFile
        self.completedChunks = completedChunks
        self.totalChunks = totalChunks
    }
}

public struct MeetingTranscriptEntry: Codable, Equatable, Sendable {
    public var time: Double
    public var speaker: String
    public var text: String

    public init(time: Double, speaker: String, text: String) {
        self.time = time
        self.speaker = speaker
        self.text = text
    }
}

public struct MeetingDocumentInput: Equatable, Sendable {
    public var id: String
    public var title: String
    public var date: Date
    public var summary: String?
    public var transcript: [MeetingTranscriptEntry]
    public var contentHash: String

    public init(
        id: String,
        title: String,
        date: Date,
        summary: String?,
        transcript: [MeetingTranscriptEntry],
        contentHash: String
    ) {
        self.id = id
        self.title = title
        self.date = date
        self.summary = summary
        self.transcript = transcript
        self.contentHash = contentHash
    }
}

public struct ChunkingConfig: Codable, Equatable, Sendable {
    public var targetChars: Int

    public static let presets: [Int] = [800, 1400, 2400, 4000]

    public init(targetChars: Int = 1400) {
        self.targetChars = max(400, min(8000, targetChars))
    }

    public var clampedTarget: Int { max(400, min(8000, targetChars)) }
    public var maxChars: Int { min(12_000, Int(Double(clampedTarget) * 1.45)) }
    public var overlapChars: Int { max(80, min(600, clampedTarget / 7)) }
    public var meetingTargetChars: Int { max(800, min(2800, Int(Double(clampedTarget) * 0.85))) }
    public var meetingMaxChars: Int { min(4200, Int(Double(meetingTargetChars) * 1.45)) }
    public var retrievalMaxChars: Int { max(6000, min(28_000, clampedTarget * 5)) }
}

public struct ProjectChangeSummary: Equatable, Sendable {
    public var addedCount: Int
    public var modifiedCount: Int
    public var deletedCount: Int
    public var unchangedCount: Int
    public var missingFolders: [String]

    public var hasChanges: Bool {
        addedCount > 0 || modifiedCount > 0 || deletedCount > 0
    }

    public init(
        addedCount: Int = 0,
        modifiedCount: Int = 0,
        deletedCount: Int = 0,
        unchangedCount: Int = 0,
        missingFolders: [String] = []
    ) {
        self.addedCount = addedCount
        self.modifiedCount = modifiedCount
        self.deletedCount = deletedCount
        self.unchangedCount = unchangedCount
        self.missingFolders = missingFolders
    }
}

public struct ProjectSyncReport: Equatable, Sendable {
    public var status: ProjectIndexStatus
    public var addedCount: Int
    public var modifiedCount: Int
    public var deletedCount: Int
    public var skippedUnchangedCount: Int

    public init(
        status: ProjectIndexStatus,
        addedCount: Int,
        modifiedCount: Int,
        deletedCount: Int,
        skippedUnchangedCount: Int
    ) {
        self.status = status
        self.addedCount = addedCount
        self.modifiedCount = modifiedCount
        self.deletedCount = deletedCount
        self.skippedUnchangedCount = skippedUnchangedCount
    }
}

public struct DiscoveredEmbeddingModel: Equatable, Identifiable, Sendable {
    public var id: String
    public var displayName: String
    public var dimensionsHint: Int?
    public var contextLength: Int?
    public var note: String

    public init(
        id: String,
        displayName: String? = nil,
        dimensionsHint: Int? = nil,
        contextLength: Int? = nil,
        note: String = ""
    ) {
        self.id = id
        self.displayName = displayName ?? id
        self.dimensionsHint = dimensionsHint
        self.contextLength = contextLength
        self.note = note
    }
}

public enum RAGError: LocalizedError, Sendable {
    case invalidConfiguration(String)
    case runtimeNotInstalled(String)
    case modelNotInstalled(String)
    case databaseError(String)
    case embeddingFailed(String)
    case rerankFailed(String)
    case indexNotReady(String)
    case downloadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let m),
            .runtimeNotInstalled(let m),
            .modelNotInstalled(let m),
            .databaseError(let m),
            .embeddingFailed(let m),
            .rerankFailed(let m),
            .indexNotReady(let m),
            .downloadFailed(let m):
            return m
        }
    }
}

public enum RAGCatalog {
    public static let localEmbeddingModels: [EmbeddingModelSpec] = [
        EmbeddingModelSpec(
            backend: .localGGUF,
            modelId: "qwen3-embedding-0.6b-q4",
            displayName: "Qwen3-Embedding-0.6B (Q4_K_M)",
            dimensions: 1024,
            queryPrefix: "Instruct: Given a query, retrieve relevant passages that answer the query\nQuery:",
            documentPrefix: "",
            maxInputChars: 16_000,
            downloadURL: "https://huggingface.co/mradermacher/Qwen3-Embedding-0.6B-GGUF/resolve/8c605f43dcb0b43cf6e4afc7203888d912a67ace/Qwen3-Embedding-0.6B.Q4_K_M.gguf",
            expectedBytes: 396_475_040,
            sha256: "793cb15c8e0da4fe29f32ae0b3d604a92a9b1ecf5048cbfd65107faa38108b83",
            localFileName: "Qwen3-Embedding-0.6B.Q4_K_M.gguf"
        ),
        EmbeddingModelSpec(
            backend: .localGGUF,
            modelId: "bge-m3-q4",
            displayName: "BGE-M3 (Q4_K_M)",
            dimensions: 1024,
            queryPrefix: "",
            documentPrefix: "",
            maxInputChars: 12_000,
            downloadURL: "https://huggingface.co/gpustack/bge-m3-GGUF/resolve/2d48f1737679ad900d5c26c5aad5410e9c70fdca/bge-m3-Q4_K_M.gguf",
            expectedBytes: 437_778_496,
            sha256: "6d39681b26c61279ac1f82db35a04a05009e94c415b51c858ff571489a82fc06",
            localFileName: "bge-m3-Q4_K_M.gguf"
        ),
        EmbeddingModelSpec(
            backend: .localGGUF,
            modelId: "nomic-embed-text-v1.5-q4",
            displayName: "Nomic Embed Text v1.5 (Q4_K_M)",
            dimensions: 768,
            queryPrefix: "search_query: ",
            documentPrefix: "search_document: ",
            maxInputChars: 8000,
            downloadURL: "https://huggingface.co/nomic-ai/nomic-embed-text-v1.5-GGUF/resolve/0188c9bf409793f810680a5a431e7b899c46104c/nomic-embed-text-v1.5.Q4_K_M.gguf",
            expectedBytes: 84_106_624,
            sha256: "d4e388894e09cf3816e8b0896d81d265b55e7a9fff9ab03fe8bf4ef5e11295ac",
            localFileName: "nomic-embed-text-v1.5.Q4_K_M.gguf"
        ),
    ]

    public static let localRerankerModels: [LocalRerankerSpec] = [
        LocalRerankerSpec(
            id: "bge-reranker-v2-m3-q4",
            displayName: "BGE Reranker v2 M3 (Q4_K_M)",
            localFileName: "bge-reranker-v2-m3-Q4_K_M.gguf",
            downloadURL: "https://huggingface.co/gpustack/bge-reranker-v2-m3-GGUF/resolve/3093af03b1a635e67b084b1d8c03c5f5e020fd05/bge-reranker-v2-m3-Q4_K_M.gguf",
            expectedBytes: 438_376_864,
            sha256: "e186a244ed455b4ab66ec64339ce7427a6ae13f5c0b5e544de96e50f0f8b3673",
            note: "MIT licensed, multilingual cross-encoder for llama-server --reranking."
        ),
    ]

    public static var defaultLocalEmbedding: EmbeddingModelSpec {
        localEmbeddingModels[0]
    }
}
