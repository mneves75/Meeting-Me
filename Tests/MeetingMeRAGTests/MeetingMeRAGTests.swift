import Foundation
import PDFKit
import XCTest
@testable import MeetingMeRAG

private final class MockEmbeddingClient: EmbeddingClientProtocol, @unchecked Sendable {
    private let lock = NSLock()
    var callCount = 0
    var failQueries = false
    var onEmbed: (([String]) throws -> Void)?
    let dim: Int

    init(dim: Int = 16) {
        self.dim = dim
    }

    func probeDimensions(spec: EmbeddingModelSpec, credentials: RAGCredentials) async throws -> Int {
        dim
    }

    func embed(texts: [String], isQuery: Bool, spec: EmbeddingModelSpec, credentials: RAGCredentials) async throws -> [[Float]] {
        let shouldFail: Bool = lock.withLock {
            callCount += 1
            return isQuery && failQueries
        }
        if shouldFail {
            throw RAGError.embeddingFailed("Simulated network outage")
        }
        try onEmbed?(texts)
        return texts.map { Self.deterministicVector(for: $0, dim: dim) }
    }

    /// Bag-of-tokens hashed projection so semantically overlapping texts have high cosine similarity.
    static func deterministicVector(for text: String, dim: Int) -> [Float] {
        var vec = [Float](repeating: 0.01, count: dim)
        let tokens = RAGTokenizer.tokenize(text)
        for token in tokens {
            var h: UInt64 = 14695981039346656037
            for b in token.utf8 {
                h ^= UInt64(b)
                h &*= 1099511628211
            }
            let bucket = Int(h % UInt64(dim))
            vec[bucket] += 1.0
        }
        return VectorMath.normalize(vec) ?? [Float](repeating: 1.0 / sqrt(Float(dim)), count: dim)
    }
}

private struct MockRerankScorer: RerankScorerProtocol {
    var delaySeconds: Double = 0
    var reverseOrder: Bool = false

    func score(
        query: String,
        documents: [String],
        topN: Int,
        config: RerankConfig,
        credentials: RAGCredentials
    ) async throws -> [(index: Int, score: Double)] {
        if delaySeconds > 0 {
            try await Task.sleep(for: .seconds(delaySeconds))
        }
        return documents.indices.map { i in
            let s = reverseOrder ? Double(i + 1) / Double(documents.count) : Double(documents.count - i) / Double(documents.count)
            return (i, s)
        }
    }
}

final class MeetingMeRAGTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MeetingMeRAGTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testEmbeddingSpaceKeyNormalizationAndIsolation() {
        let a = EmbeddingModelSpec(backend: .gemini, modelId: "models/gemini-embedding-001", displayName: "A", dimensions: 768)
        let b = EmbeddingModelSpec(backend: .gemini, modelId: "gemini-embedding-001", displayName: "B", dimensions: 768)
        let c = EmbeddingModelSpec(backend: .gemini, modelId: "gemini-embedding-2", displayName: "C", dimensions: 768)
        let d = EmbeddingModelSpec(backend: .openai, modelId: "text-embedding-3-small", displayName: "D", dimensions: 1536)

        XCTAssertEqual(a.spaceKey, b.spaceKey)
        XCTAssertNotEqual(a.spaceKey, c.spaceKey)
        XCTAssertNotEqual(a.spaceKey, d.spaceKey)
        XCTAssertFalse(a.spaceKey.contains("/"))
    }

    func testTokenizerMultilingualAndCodeIdentifiers() {
        let tokens = RAGTokenizer.tokenize("支付系统 fetchPaymentStatus_v2 résumé 架构设计")
        XCTAssertTrue(tokens.contains("fetchpaymentstatus_v2"))
        XCTAssertTrue(tokens.contains("payment"))
        XCTAssertTrue(tokens.contains("status"))
        XCTAssertTrue(tokens.contains("resume"))
        XCTAssertTrue(tokens.contains(where: { $0.contains("支付") || $0.contains("架构") }))
        XCTAssertNotNil(RAGTokenizer.ftsQuery("fetchPaymentStatus_v2 支付架构"))
    }

    func testVectorMathNormalizationAndHealthChecks() {
        XCTAssertNil(VectorMath.normalize([]))
        XCTAssertNil(VectorMath.normalize([0, 0, 0]))
        XCTAssertNil(VectorMath.normalize([1, .nan, 0]))
        XCTAssertNil(VectorMath.normalize([1, .infinity, 0]))
        let unit = VectorMath.normalize([3, 4])!
        XCTAssertEqual(unit[0], 0.6, accuracy: 1e-5)
        XCTAssertEqual(unit[1], 0.8, accuracy: 1e-5)
    }

    func testChunkingMarkdownCodeAndMeetingExchanges() {
        let md = """
            # Architecture Overview
            Meeting Me stores vectors per embedding model so incompatible vector spaces never mix.

            ## Stealth Guarantee
            All floating panels enforce sharingType = .none on macOS 15+.
            """
        let mdChunks = TextChunker.chunkDocument(
            sourceId: "arch.md",
            sourceName: "arch.md",
            sections: [ExtractedSection(locator: "", text: md)],
            isMarkdown: true,
            isCode: false
        )
        XCTAssertEqual(mdChunks.count, 2)
        XCTAssertEqual(mdChunks[0].locator, "Architecture Overview")
        XCTAssertEqual(mdChunks[1].locator, "Stealth Guarantee")

        let code = (1...60).map { "func step\($0)() -> Int { return \($0) }" }.joined(separator: "\n")
        let codeChunks = TextChunker.chunkDocument(
            sourceId: "steps.swift",
            sourceName: "steps.swift",
            sections: [ExtractedSection(locator: "", text: code)],
            isMarkdown: false,
            isCode: true,
            targetChars: 350,
            maxChars: 500
        )
        XCTAssertGreaterThan(codeChunks.count, 2)
        XCTAssertTrue(codeChunks[0].locator.hasPrefix("L1–"))

        // Meeting exchange chunker keeps question + reply together.
        let meeting = MeetingDocumentInput(
            id: "m1",
            title: "Q3 Planning",
            date: Date(),
            summary: "## Decisions\nLaunch 2.0 in Q4.",
            transcript: [
                MeetingTranscriptEntry(time: 10, speaker: "Interviewer", text: String(repeating: "Context discussion about architecture. ", count: 8)),
                MeetingTranscriptEntry(time: 40, speaker: "Interviewer", text: "How big was the engineering team?"),
                MeetingTranscriptEntry(time: 45, speaker: "Me", text: "It was four backend engineers and two designers."),
            ],
            contentHash: "hash1"
        )
        let mChunks = TextChunker.chunkMeeting(meeting, targetChars: 380, maxChars: 650)
        let transcriptChunks = mChunks.filter { $0.sourceKind == .meetingTranscript }
        XCTAssertTrue(transcriptChunks.contains {
            $0.text.contains("How big was the engineering team?") && $0.text.contains("four backend engineers")
        })
    }

    func testScannedPDFDetectedAsOCRRequired() throws {
        let pdfURL = tempDir.appendingPathComponent("scan.pdf")
        let doc = PDFDocument()
        let blankPage = PDFPage()
        doc.insert(blankPage, at: 0)
        XCTAssertTrue(doc.write(to: pdfURL))

        let extracted = try DocumentExtractor.extract(at: pdfURL.path)
        XCTAssertEqual(extracted, .ocrRequired)
    }

    func testProjectIndexerModelIsolationIncrementalAndDelete() async throws {
        let docsDir = tempDir.appendingPathComponent("Docs", isDirectory: true)
        try FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)
        let f1 = docsDir.appendingPathComponent("billing.md")
        let f2 = docsDir.appendingPathComponent("stealth.txt")
        try "# Billing\nStripe webhook latency must stay below 200ms.".write(to: f1, atomically: true, encoding: .utf8)
        try "Stealth mode sets sharingType none for all floating panels.".write(to: f2, atomically: true, encoding: .utf8)

        let embedRoot = tempDir.appendingPathComponent("Embedding", isDirectory: true)
        let mockEmbed = MockEmbeddingClient(dim: 16)
        let engine = RAGEngine(embeddingRoot: embedRoot, embeddingClient: mockEmbed)

        let project = try engine.createProject(name: "Core Docs", folderPaths: [docsDir.path])
        let modelA = EmbeddingModelSpec(backend: .localGGUF, modelId: "model-a", displayName: "Model A", dimensions: 16)
        let modelB = EmbeddingModelSpec(backend: .openai, modelId: "model-b", displayName: "Model B", dimensions: 16)

        // Initial index under Model A.
        let reportA1 = try await engine.syncProject(project, spec: modelA, credentials: RAGCredentials())
        XCTAssertTrue(reportA1.status.exists)
        XCTAssertEqual(reportA1.status.readyFileCount, 2)
        XCTAssertEqual(reportA1.status.chunkCount, 2)
        XCTAssertEqual(reportA1.addedCount, 2)
        XCTAssertEqual(reportA1.deletedCount, 0)
        let callsAfterFirstSync = mockEmbed.callCount
        XCTAssertEqual(callsAfterFirstSync, 2)

        // Second sync with zero changes -> incremental skip (0 new embed calls).
        XCTAssertFalse(engine.detectChanges(for: project, spec: modelA).hasChanges)
        let reportA2 = try await engine.syncProject(project, spec: modelA, credentials: RAGCredentials())
        XCTAssertEqual(reportA2.status.readyFileCount, 2)
        XCTAssertEqual(reportA2.skippedUnchangedCount, 2)
        XCTAssertEqual(mockEmbed.callCount, callsAfterFirstSync)

        // Delete one file and modify the other -> detectChanges spots both BEFORE sync.
        try FileManager.default.removeItem(at: f2)
        try "# Billing\nStripe webhook latency target updated to 120ms with retry queue.".write(to: f1, atomically: true, encoding: .utf8)
        let diff = engine.detectChanges(for: project, spec: modelA)
        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.modifiedCount, 1)
        XCTAssertEqual(diff.deletedCount, 1)

        let reportA3 = try await engine.syncProject(project, spec: modelA, credentials: RAGCredentials())
        XCTAssertEqual(reportA3.status.readyFileCount, 1)
        XCTAssertEqual(reportA3.modifiedCount, 1)
        XCTAssertEqual(reportA3.deletedCount, 1)
        XCTAssertEqual(mockEmbed.callCount, callsAfterFirstSync + 1)

        // Model B has not created a database yet (isolated per model!).
        let statusB0 = engine.projectStatus(projectId: project.id, spec: modelB)
        XCTAssertFalse(statusB0.exists)

        // Sync under Model B -> creates separate directory cleanly.
        let reportB1 = try await engine.syncProject(project, spec: modelB, credentials: RAGCredentials())
        XCTAssertTrue(reportB1.status.exists)
        XCTAssertEqual(engine.listModelSpaces().count, 2)

        // Retrieval under Model A finds the updated billing chunk.
        let res = try await engine.retrieve(
            query: "Stripe webhook latency target",
            projectId: project.id,
            includeMeetings: false,
            spec: modelA,
            rerankConfig: RerankConfig(mode: .builtIn),
            credentials: RAGCredentials()
        )
        XCTAssertEqual(res.snippets.count, 1)
        XCTAssertTrue(res.snippets[0].text.contains("120ms"))

        // Deleting project removes its SQLite DB across ALL model directories.
        let dbA = engine.indexer.projectDatabaseURL(projectId: project.id, spaceKey: modelA.spaceKey)
        let dbB = engine.indexer.projectDatabaseURL(projectId: project.id, spaceKey: modelB.spaceKey)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dbA.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dbB.path))
        try engine.deleteProject(id: project.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dbA.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dbB.path))
        XCTAssertTrue(engine.projects().isEmpty)
    }

    func testMeetingsIndexAndExcludeActiveMeeting() async throws {
        let embedRoot = tempDir.appendingPathComponent("Embedding", isDirectory: true)
        let mockEmbed = MockEmbeddingClient(dim: 16)
        let engine = RAGEngine(embeddingRoot: embedRoot, embeddingClient: mockEmbed)
        let spec = EmbeddingModelSpec(backend: .localGGUF, modelId: "test-m", displayName: "Test", dimensions: 16)

        let past = MeetingDocumentInput(
            id: "meeting-past",
            title: "Architecture Review",
            date: Date().addingTimeInterval(-86400),
            summary: "## Agreement\nAdopt SQLite FTS5 and Accelerate vDSP for Micro-RAG.",
            transcript: [
                MeetingTranscriptEntry(time: 12, speaker: "Alice", text: "Should we avoid sqlite-vec binary dependencies?"),
                MeetingTranscriptEntry(time: 16, speaker: "Bob", text: "Yes, use Accelerate vDSP directly on macOS."),
            ],
            contentHash: "h-past"
        )
        let active = MeetingDocumentInput(
            id: "meeting-live",
            title: "Current Standup",
            date: Date(),
            summary: nil,
            transcript: [
                MeetingTranscriptEntry(time: 5, speaker: "Me", text: "Talking about SQLite FTS5 live right now."),
            ],
            contentHash: "h-live"
        )

        let mStatus = try await engine.syncMeetings([past, active], spec: spec, credentials: RAGCredentials())
        XCTAssertEqual(mStatus.meetingCount, 2)
        XCTAssertGreaterThanOrEqual(mStatus.chunkCount, 2)

        let retrieved = try await engine.retrieve(
            query: "SQLite FTS5 Accelerate",
            projectId: nil,
            includeMeetings: true,
            excludeMeetingId: "meeting-live",
            spec: spec,
            rerankConfig: RerankConfig(mode: .builtIn),
            credentials: RAGCredentials()
        )
        XCTAssertFalse(retrieved.snippets.isEmpty)
        XCTAssertTrue(retrieved.snippets.allSatisfy { $0.sourceName != "Current Standup" })

        // A removed meeting leaves the index of every model, not only the one in use.
        let other = EmbeddingModelSpec(backend: .localGGUF, modelId: "test-n", displayName: "Other", dimensions: 16)
        _ = try await engine.syncMeetings([past, active], spec: other, credentials: RAGCredentials())
        let unreadable = engine.indexer.modelManifestURL(for: spec.spaceKey)
        try Data("{}".utf8).write(to: unreadable)
        let broken = engine.indexer.meetingsDatabaseURL(spaceKey: "broken")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        XCTAssertThrowsError(try engine.deleteMeetings(["meeting-past"]), "a failure must be reported")
        for model in [spec, other] {
            XCTAssertEqual(engine.meetingsStatus(spec: model).meetingCount, 1, model.modelId)
        }
    }

    /// The user removes meetings while a sync waits for the embedding service.
    func testMeetingRemovedDuringSyncStaysOutOfTheIndex() async throws {
        let embed = MockEmbeddingClient()
        let engine = RAGEngine(embeddingRoot: tempDir.appendingPathComponent("Embedding"), embeddingClient: embed)
        let spec = EmbeddingModelSpec(backend: .localGGUF, modelId: "race", displayName: "Race", dimensions: 16)
        let meetings = ["in-flight", "waiting", "kept"].map {
            MeetingDocumentInput(
                id: $0, title: $0, date: Date(), summary: "Notes of \($0)", transcript: [], contentHash: $0
            )
        }
        var sent = [String]()
        embed.onEmbed = { texts in
            if sent.isEmpty { try engine.deleteMeetings(["in-flight", "waiting"]) }
            sent += texts
        }
        let status = try await engine.syncMeetings(meetings, spec: spec, credentials: RAGCredentials())
        XCTAssertEqual(status.meetingCount, 1)
        XCTAssertFalse(sent.contains { $0.contains("waiting") }, "a removed meeting must not reach the service")
        XCTAssertTrue(sent.contains { $0.contains("kept") })
    }

    func testRerankTimeoutCircuitBreakerAndWireParsers() async throws {
        // Wire parsers for Cohere, Voyage/llama-server, and NVIDIA NIM.
        let cohereJSON = Data(#"{"results":[{"index":2,"relevance_score":0.95},{"index":0,"relevance_score":0.42}]}"#.utf8)
        let voyageJSON = Data(#"{"data":[{"index":1,"relevance_score":0.88}]}"#.utf8)
        let nvidiaJSON = Data(#"{"rankings":[{"index":0,"logit":4.2}]}"#.utf8)
        XCTAssertEqual(try RAGHybridReranker.parseRerankResponse(cohereJSON).first?.index, 2)
        XCTAssertEqual(try RAGHybridReranker.parseRerankResponse(voyageJSON).first?.index, 1)
        XCTAssertEqual(try RAGHybridReranker.parseRerankResponse(nvidiaJSON).first?.score ?? 0, 4.2, accuracy: 1e-6)

        // Fast custom scorer reorders candidates cleanly.
        let sampleHits: [RAGHit] = (0..<3).map { (i: Int) -> RAGHit in
            let chunk = RAGChunk(id: Int64(i), sourceKind: .document, sourceId: "f\(i)", sourceName: "f\(i).md", locator: "", chunkIndex: 0, text: "chunk \(i)")
            let score = Double(3 - i) * 0.01
            return RAGHit(chunk: chunk, denseScore: Double(3 - i) * 0.2, lexicalScore: 0.1, rrfScore: score, finalScore: score)
        }
        let fastReranker = RAGHybridReranker(customScorer: MockRerankScorer(delaySeconds: 0.01, reverseOrder: true))
        let fastOut = await fastReranker.rerank(
            query: "test",
            candidates: sampleHits,
            topK: 3,
            config: RerankConfig(mode: .online, timeoutSeconds: 1.0),
            credentials: RAGCredentials()
        )
        XCTAssertFalse(fastOut.fellBack)
        XCTAssertEqual(fastOut.usedMode, .online)
        XCTAssertEqual(fastOut.hits.first?.chunk.sourceId, "f2")

        // Slow scorer triggers deadline circuit breaker and falls back to L0 cleanly.
        let slowReranker = RAGHybridReranker(customScorer: MockRerankScorer(delaySeconds: 0.4, reverseOrder: true))
        let slowOut = await slowReranker.rerank(
            query: "test",
            candidates: sampleHits,
            topK: 3,
            config: RerankConfig(mode: .online, timeoutSeconds: 0.06),
            credentials: RAGCredentials()
        )
        XCTAssertTrue(slowOut.fellBack)
        XCTAssertEqual(slowOut.usedMode, .builtIn)
        XCTAssertEqual(slowOut.hits.first?.chunk.sourceId, "f0")
    }

    func testMeetingQueryBuilderAndLexicalFallback() async throws {
        let qEmpty = RAGEngine.buildMeetingQuery(question: "", recentTranscript: ["We need to verify the SLA for Redis failover."])
        XCTAssertTrue(qEmpty.contains("Redis failover"))

        let qShort = RAGEngine.buildMeetingQuery(question: "这个怎么回复？", recentTranscript: ["Can you confirm Q4 pricing tiers?"])
        XCTAssertTrue(qShort.contains("这个怎么回复"))
        XCTAssertTrue(qShort.contains("Q4 pricing tiers"))

        // Embedding outage gracefully degrades to FTS5 lexical search.
        let docsDir = tempDir.appendingPathComponent("FallbackDocs", isDirectory: true)
        try FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)
        try "Redis Sentinel failover SLA is 30 seconds.".write(
            to: docsDir.appendingPathComponent("sla.md"), atomically: true, encoding: .utf8
        )

        let mockEmbed = MockEmbeddingClient(dim: 16)
        let engine = RAGEngine(embeddingRoot: tempDir.appendingPathComponent("EmbFallback"), embeddingClient: mockEmbed)
        let project = try engine.createProject(name: "Ops", folderPaths: [docsDir.path])
        let spec = EmbeddingModelSpec(backend: .openai, modelId: "emb", displayName: "Emb", dimensions: 16)
        _ = try await engine.syncProject(project, spec: spec, credentials: RAGCredentials())

        mockEmbed.failQueries = true
        let res = try await engine.retrieve(
            query: "Redis Sentinel failover SLA",
            projectId: project.id,
            includeMeetings: false,
            spec: spec,
            rerankConfig: RerankConfig(mode: .builtIn),
            credentials: RAGCredentials()
        )
        XCTAssertTrue(res.fellBackToLexical)
        XCTAssertEqual(res.snippets.count, 1)
        XCTAssertTrue(res.snippets[0].text.contains("30 seconds"))
    }

    func testLlamaReleaseSelectionSkipsNonBinaryTagsAndPicksArm64() throws {
        let json = Data("""
        [
          {
            "tag_name": "v1.1.1",
            "draft": false,
            "assets": []
          },
          {
            "tag_name": "b13077",
            "draft": false,
            "assets": [
              {
                "name": "cudart-llama-b13077-bin-ubuntu-cuda-13.5-arm64.tar.gz",
                "size": 559873910,
                "browser_download_url": "https://example.com/ubuntu.tar.gz"
              },
              {
                "name": "llama-b13077-bin-macos-arm64.tar.gz",
                "size": 17200162,
                "digest": "sha256:c482ded2152632a99384d3e54e59fd961e4c70230b10ecad4bb4b2a5dc65d8a9",
                "browser_download_url": "https://example.com/llama-b13077-bin-macos-arm64.tar.gz"
              }
            ]
          }
        ]
        """.utf8)
        let picked = try LocalServerHost.selectMacOSReleaseAsset(from: json, archToken: "macos-arm64")
        XCTAssertEqual(picked.tagName, "b13077")
        XCTAssertEqual(picked.assetName, "llama-b13077-bin-macos-arm64.tar.gz")
        XCTAssertEqual(picked.sizeBytes, 17200162)
        XCTAssertEqual(picked.sha256, "c482ded2152632a99384d3e54e59fd961e4c70230b10ecad4bb4b2a5dc65d8a9")
    }

    func testChunkSizeChangeTriggersRedetectionAndRechunk() async throws {
        let docsDir = tempDir.appendingPathComponent("ChunkSizeDocs", isDirectory: true)
        try FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)
        let longText = (1...30).map { "Paragraph \($0): Detailed architecture notes for Meeting Me 2.0 local Micro-RAG pipeline and streaming sync." }.joined(separator: "\n\n")
        try longText.write(to: docsDir.appendingPathComponent("spec.txt"), atomically: true, encoding: .utf8)

        let mockEmbed = MockEmbeddingClient(dim: 16)
        let engine = RAGEngine(embeddingRoot: tempDir.appendingPathComponent("EmbChunk"), embeddingClient: mockEmbed)
        let project = try engine.createProject(name: "Spec", folderPaths: [docsDir.path])
        let spec = EmbeddingModelSpec(backend: .localGGUF, modelId: "m", displayName: "M", dimensions: 16)

        let smallReport = try await engine.syncProject(project, spec: spec, chunking: ChunkingConfig(targetChars: 800), credentials: RAGCredentials())
        XCTAssertGreaterThan(smallReport.status.chunkCount, 2)
        XCTAssertFalse(engine.detectChanges(for: project, spec: spec, chunking: ChunkingConfig(targetChars: 800)).hasChanges)

        // Increasing chunk size to 3200 marks file modified and produces fewer, larger chunks on scan.
        let diff = engine.detectChanges(for: project, spec: spec, chunking: ChunkingConfig(targetChars: 3200))
        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.modifiedCount, 1)

        let largeReport = try await engine.syncProject(project, spec: spec, chunking: ChunkingConfig(targetChars: 3200), credentials: RAGCredentials())
        XCTAssertLessThan(largeReport.status.chunkCount, smallReport.status.chunkCount)
    }

    func testDuplicateFolderBasenamesDisambiguatedAndOverlapPreservesFullUnit() throws {
        let dirA = tempDir.appendingPathComponent("work/docs", isDirectory: true)
        let dirB = tempDir.appendingPathComponent("personal/docs", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
        try "Work architecture note.".write(to: dirA.appendingPathComponent("notes.md"), atomically: true, encoding: .utf8)
        try "Personal study note.".write(to: dirB.appendingPathComponent("notes.md"), atomically: true, encoding: .utf8)

        let discovered = DocumentExtractor.discoverFiles(in: [dirA.path, dirB.path])
        XCTAssertEqual(discovered.count, 2)
        XCTAssertEqual(Set(discovered.map(\.relativePath)).count, 2)

        // Ensure an oversized overlap + unit never clips the tail of the unit.
        let p1 = String(repeating: "A", count: 700)
        let p2 = String(repeating: "B", count: 950) + "TAIL_MARKER_END"
        let chunks = TextChunker.splitTextWindowed(p1 + "\n\n" + p2, targetChars: 800, maxChars: 1000, overlapChars: 180)
        XCTAssertTrue(chunks.contains { $0.contains("TAIL_MARKER_END") })
    }

    private func repeatableRandom(_ seed: Int) -> (Range<Int>) -> Int {
        var state = UInt64(seed)
        return { range in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return range.lowerBound + Int((state >> 33) % UInt64(range.count))
        }
    }

    /// Text the index drops cannot be found, and an oversized chunk is cut by the embedding model.
    func testChunksKeepEveryWordInOrderWithinTheLimit() {
        for seed in 1...60 {
            let random = repeatableRandom(seed)
            let separators = [" ", " ", " ", ". ", "\n", "\n\n", "? ", "\n    ", "\n# Heading\n", "\n```\n"]
            let words = (0..<random(1..<400)).map { "w\($0)" + String(repeating: "x", count: random(0..<12)) }
            let text = words.map { $0 + separators[random(0..<separators.count)] }.joined()
            let target = random(80..<300), limit = target + random(20..<200), overlap = random(0..<60)
            for (markdown, code) in [(true, false), (false, true), (false, false)] {
                let chunks = TextChunker.chunkDocument(
                    sourceId: "s", sourceName: "s", sections: [ExtractedSection(locator: "", text: text)],
                    isMarkdown: markdown, isCode: code, targetChars: target, maxChars: limit, overlapChars: overlap)
                let kind = "seed \(seed) markdown \(markdown) code \(code)"
                XCTAssertEqual(chunks.map(\.chunkIndex), Array(chunks.indices), kind)
                for chunk in chunks {
                    XCTAssertLessThanOrEqual(chunk.text.count, limit + chunk.locator.count + 1, kind)
                }
                var next = 0
                for word in chunks.flatMap({ $0.text.split { $0.isWhitespace || ".?".contains($0) } })
                where next < words.count && word == words[next] { next += 1 }
                XCTAssertEqual(next, words.count, "\(kind): lost or cut \(next < words.count ? words[next] : "")")
            }
        }
    }

    func testMeetingChunksKeepEveryLineInOrder() {
        for seed in 1...60 {
            let random = repeatableRandom(seed)
            let lines = (0..<random(1..<80)).map { index in
                MeetingTranscriptEntry(
                    time: Double(index), speaker: random(0..<2) == 0 ? "A" : "B",
                    text: "line\(index)" + String(repeating: " word", count: random(0..<60)) + (random(0..<3) == 0 ? "?" : "."))
            }
            let chunks = TextChunker.chunkMeeting(
                MeetingDocumentInput(
                    id: "m", title: "M", date: Date(timeIntervalSince1970: 0), summary: nil, transcript: lines,
                    contentHash: ""), targetChars: 400, maxChars: 600)
            let kept = chunks.flatMap { $0.text.split(separator: "\n") }.map(String.init)
            var next = 0
            for line in kept where next < lines.count && line.hasSuffix(": " + lines[next].text) { next += 1 }
            XCTAssertEqual(next, lines.count, "seed \(seed) lost line \(next)")
            for (question, answer) in zip(lines, lines.dropFirst())
            where question.text.hasSuffix("?") && question.speaker != answer.speaker
                && question.text.count + answer.text.count < 360 {
                XCTAssertTrue(
                    chunks.contains { $0.text.contains(question.text + "\n") && $0.text.contains(answer.text) },
                    "seed \(seed) split a question from its answer")
            }
        }
    }
}
