import Foundation

public struct ModelManifest: Codable, Equatable, Sendable {
    public var spec: EmbeddingModelSpec
    public var createdAt: Date

    public init(spec: EmbeddingModelSpec, createdAt: Date = Date()) {
        self.spec = spec
        self.createdAt = createdAt
    }
}

/// Manages `~/Documents/Meeting Me/Embedding/` layout:
/// - `projects.json` (model-independent project definitions)
/// - `<spaceKey>/model.json`
/// - `<spaceKey>/projects/<project-uuid>.sqlite`
/// - `<spaceKey>/_meetings.sqlite`
public final class ProjectIndexer {
    public let embeddingRoot: URL
    private let fm = FileManager.default
    private let lock = NSLock()
    private var openStores = [String: VectorStore]()
    private let meetingLock = NSLock()
    private var removedMeetings = Set<String>()

    public init(embeddingRoot: URL) {
        self.embeddingRoot = embeddingRoot
    }

    public var projectsFileURL: URL {
        embeddingRoot.appendingPathComponent("projects.json")
    }

    public func spaceDirectory(for spaceKey: String) -> URL {
        embeddingRoot.appendingPathComponent(spaceKey, isDirectory: true)
    }

    public func modelManifestURL(for spaceKey: String) -> URL {
        spaceDirectory(for: spaceKey).appendingPathComponent("model.json")
    }

    public func projectDatabaseURL(projectId: UUID, spaceKey: String) -> URL {
        spaceDirectory(for: spaceKey)
            .appendingPathComponent("projects", isDirectory: true)
            .appendingPathComponent("\(projectId.uuidString).sqlite")
    }

    public func meetingsDatabaseURL(spaceKey: String) -> URL {
        spaceDirectory(for: spaceKey).appendingPathComponent("_meetings.sqlite")
    }

    public func closeAllStores() {
        lock.lock()
        let stores = Array(openStores.values)
        openStores.removeAll()
        lock.unlock()
        stores.forEach { $0.close() }
    }

    private func closeStoresMatching(_ predicate: (String) -> Bool) {
        lock.lock()
        let matchingKeys = openStores.keys.filter(predicate)
        let closing = matchingKeys.compactMap { openStores.removeValue(forKey: $0) }
        lock.unlock()
        closing.forEach { $0.close() }
    }

    public func store(at url: URL, spaceKey: String, dimensions: Int) throws -> VectorStore {
        lock.lock()
        if let cached = openStores[url.path] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let created = try VectorStore(path: url, spaceKey: spaceKey, dimensions: dimensions)
        lock.lock()
        if let existing = openStores[url.path] {
            lock.unlock()
            created.close()
            return existing
        }
        openStores[url.path] = created
        lock.unlock()
        return created
    }

    // MARK: - Projects CRUD

    /// Every change writes the whole list again, so a file that cannot be read must stop it, not read as empty.
    public func loadProjects() throws -> [RAGProject] {
        guard fm.fileExists(atPath: projectsFileURL.path) else { return [] }
        do {
            return try JSONDecoder().decode([RAGProject].self, from: Data(contentsOf: projectsFileURL))
        } catch {
            throw RAGError.invalidConfiguration(
                "The project list cannot be read, so nothing was changed. Repair or move this file: \(projectsFileURL.path)")
        }
    }

    public func saveProjects(_ projects: [RAGProject]) throws {
        try fm.createDirectory(at: embeddingRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(projects)
        try data.write(to: projectsFileURL, options: .atomic)
    }

    public func createProject(name: String, folderPaths: [String] = []) throws -> RAGProject {
        var list = try loadProjects()
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw RAGError.invalidConfiguration("Project name cannot be empty.") }
        let project = RAGProject(name: cleaned, folderPaths: Array(NSOrderedSet(array: folderPaths).compactMap { $0 as? String }))
        list.append(project)
        try saveProjects(list)
        return project
    }

    public func updateProject(_ project: RAGProject) throws {
        var list = try loadProjects()
        guard let idx = list.firstIndex(where: { $0.id == project.id }) else {
            throw RAGError.invalidConfiguration("Project not found.")
        }
        var updated = project
        updated.updatedAt = Date()
        list[idx] = updated
        try saveProjects(list)
    }

    /// Deletes the project configuration AND deletes its vector database files across ALL model spaces.
    public func deleteProject(id: UUID) throws {
        var list = try loadProjects()
        list.removeAll { $0.id == id }
        try saveProjects(list)

        let suffix = "\(id.uuidString).sqlite"
        closeStoresMatching { $0.hasSuffix(suffix) }

        guard let entries = try? fm.contentsOfDirectory(at: embeddingRoot, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return
        }
        for dir in entries {
            guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let dbBase = dir.appendingPathComponent("projects", isDirectory: true).appendingPathComponent(suffix)
            removeSQLiteArtifacts(at: dbBase)
        }
    }

    /// Search must not find the files of a folder the user removed, whichever model indexed them.
    public func forgetFolder(_ path: String, projectId: UUID) throws {
        for space in listModelSpaces() {
            let url = projectDatabaseURL(projectId: projectId, spaceKey: space.spaceKey)
            guard fm.fileExists(atPath: url.path) else { continue }
            try store(at: url, spaceKey: space.spaceKey, dimensions: space.spec?.dimensions ?? 0).deleteFiles(inside: path)
        }
    }

    // MARK: - Consent for online services

    /// The index records the address the user agreed to send its documents to. Without that record, as in an index
    /// made before 2.9.0, or for another address, the user is asked. No project means past meetings.
    public func hasOnlineConsent(projectId: UUID?, spec: EmbeddingModelSpec) -> Bool {
        let url = indexURL(projectId: projectId, spaceKey: spec.spaceKey)
        guard fm.fileExists(atPath: url.path) else { return false }
        return (try? store(at: url, spaceKey: spec.spaceKey, dimensions: spec.dimensions))?
            .metaValue(for: "online_consent") == spec.endpoint
    }

    public func recordOnlineConsent(projectId: UUID?, spec: EmbeddingModelSpec) throws {
        try ensureModelSpace(spec: spec)
        let url = indexURL(projectId: projectId, spaceKey: spec.spaceKey)
        try store(at: url, spaceKey: spec.spaceKey, dimensions: spec.dimensions)
            .setMetaValue(spec.endpoint, for: "online_consent")
    }

    private func indexURL(projectId: UUID?, spaceKey: String) -> URL {
        projectId.map { projectDatabaseURL(projectId: $0, spaceKey: spaceKey) } ?? meetingsDatabaseURL(spaceKey: spaceKey)
    }

    // MARK: - Model Spaces

    public func ensureModelSpace(spec: EmbeddingModelSpec) throws {
        let dir = spaceDirectory(for: spec.spaceKey)
        try fm.createDirectory(at: dir.appendingPathComponent("projects", isDirectory: true), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let manifestURL = modelManifestURL(for: spec.spaceKey)
        if !fm.fileExists(atPath: manifestURL.path) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(ModelManifest(spec: spec))
            try data.write(to: manifestURL, options: .atomic)
        }
    }

    public func hasModelSpace(_ spaceKey: String) -> Bool {
        fm.fileExists(atPath: modelManifestURL(for: spaceKey).path)
    }

    public func listModelSpaces() -> [ModelSpaceSummary] {
        guard let entries = try? fm.contentsOfDirectory(at: embeddingRoot, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return []
        }
        var summaries = [ModelSpaceSummary]()
        for dir in entries {
            guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let spaceKey = dir.lastPathComponent
            let manifest = (try? Data(contentsOf: dir.appendingPathComponent("model.json")))
                .flatMap { try? JSONDecoder().decode(ModelManifest.self, from: $0) }
            let projectsDir = dir.appendingPathComponent("projects", isDirectory: true)
            let projectDBs = ((try? fm.contentsOfDirectory(at: projectsDir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "sqlite" }
            let hasMeetings = fm.fileExists(atPath: dir.appendingPathComponent("_meetings.sqlite").path)
            let bytes = directoryBytes(at: dir)
            summaries.append(ModelSpaceSummary(
                spaceKey: spaceKey,
                spec: manifest?.spec,
                projectCount: projectDBs.count,
                hasMeetingsIndex: hasMeetings,
                totalBytes: bytes,
                createdAt: manifest?.createdAt
            ))
        }
        return summaries.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    }

    public func deleteModelSpace(spaceKey: String) throws {
        let dir = spaceDirectory(for: spaceKey).standardizedFileURL
        guard dir.deletingLastPathComponent().path == embeddingRoot.standardizedFileURL.path else {
            throw RAGError.invalidConfiguration("Refused to delete path outside Embedding directory.")
        }
        closeStoresMatching { $0.hasPrefix(dir.path) }
        if fm.fileExists(atPath: dir.path) {
            try fm.removeItem(at: dir)
        }
    }

    public func projectStatus(projectId: UUID, spaceKey: String) -> ProjectIndexStatus {
        let url = projectDatabaseURL(projectId: projectId, spaceKey: spaceKey)
        guard fm.fileExists(atPath: url.path) else {
            return ProjectIndexStatus(projectId: projectId, spaceKey: spaceKey, exists: false)
        }
        guard let vs = try? store(at: url, spaceKey: spaceKey, dimensions: 0),
            let stats = try? vs.stats()
        else {
            return ProjectIndexStatus(projectId: projectId, spaceKey: spaceKey, exists: true)
        }
        return ProjectIndexStatus(
            projectId: projectId,
            spaceKey: spaceKey,
            exists: true,
            fileCount: stats.fileCount,
            readyFileCount: stats.readyFileCount,
            ocrRequiredCount: stats.ocrRequiredCount,
            failedCount: stats.failedCount,
            chunkCount: stats.chunkCount,
            lastIndexedAt: stats.lastIndexedAt,
            databaseBytes: stats.databaseBytes
        )
    }

    public func meetingsStatus(spaceKey: String) -> MeetingsIndexStatus {
        let url = meetingsDatabaseURL(spaceKey: spaceKey)
        guard fm.fileExists(atPath: url.path) else {
            return MeetingsIndexStatus(spaceKey: spaceKey, exists: false)
        }
        guard let vs = try? store(at: url, spaceKey: spaceKey, dimensions: 0),
            let stats = try? vs.stats()
        else {
            return MeetingsIndexStatus(spaceKey: spaceKey, exists: true)
        }
        return MeetingsIndexStatus(
            spaceKey: spaceKey,
            exists: true,
            meetingCount: stats.readyFileCount,
            chunkCount: stats.chunkCount,
            lastIndexedAt: stats.lastIndexedAt,
            databaseBytes: stats.databaseBytes
        )
    }

    /// Fast metadata-only diff comparing current folder contents against stored index records.
    /// Also detects when the user changed the configured chunk size so a scan re-chunks cleanly.
    public func detectChanges(
        for project: RAGProject,
        spaceKey: String,
        chunking: ChunkingConfig = ChunkingConfig()
    ) -> ProjectChangeSummary {
        let discovered = DocumentExtractor.discoverFiles(
            in: project.folderPaths,
            ignorePatterns: project.ignorePatterns,
            maxFileSizeMB: project.maxFileSizeMB
        )
        let missingFolders = unreadableFolders(of: project)
        let dbURL = projectDatabaseURL(projectId: project.id, spaceKey: spaceKey)
        guard fm.fileExists(atPath: dbURL.path),
            let vs = try? store(at: dbURL, spaceKey: spaceKey, dimensions: 0),
            let existingList = try? vs.allFiles()
        else {
            return ProjectChangeSummary(
                addedCount: discovered.count,
                modifiedCount: 0,
                deletedCount: 0,
                unchangedCount: 0,
                missingFolders: missingFolders
            )
        }
        let storedChunkTarget = vs.metaValue(for: "chunk_target_chars").flatMap(Int.init)
        let chunkSizeChanged = storedChunkTarget != nil && storedChunkTarget != chunking.clampedTarget

        var existingByRel = [String: IndexedFileRecord]()
        for rec in existingList { existingByRel[rec.relativePath] = rec }
        let currentSet = Set(discovered.map(\.relativePath))

        var added = 0, modified = 0, unchanged = 0
        for file in discovered {
            if let prev = existingByRel[file.relativePath] {
                if !chunkSizeChanged
                    && abs(prev.mtime - file.mtime) < 0.001 && prev.size == file.size
                    && (prev.status == .ready || prev.status == .ocrRequired)
                {
                    unchanged += 1
                } else {
                    modified += 1
                }
            } else {
                added += 1
            }
        }
        let deleted = existingList.filter {
            !currentSet.contains($0.relativePath) && !Self.isInside($0, missingFolders)
        }.count
        return ProjectChangeSummary(
            addedCount: added,
            modifiedCount: modified,
            deletedCount: deleted,
            unchangedCount: unchanged,
            missingFolders: missingFolders
        )
    }

    /// An unmounted disk or a missing permission says nothing about the files in a folder.
    private func unreadableFolders(of project: RAGProject) -> [String] {
        project.folderPaths.filter { (try? fm.contentsOfDirectory(atPath: $0)) == nil }
    }

    private static func isInside(_ file: IndexedFileRecord, _ folders: [String]) -> Bool {
        folders.contains { file.absolutePath.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
    }

    // MARK: - Incremental Indexing (File-Change Scan)

    public func syncProject(
        _ project: RAGProject,
        spec: EmbeddingModelSpec,
        chunking: ChunkingConfig = ChunkingConfig(),
        embeddingClient: EmbeddingClientProtocol,
        credentials: RAGCredentials,
        onProgress: (@Sendable (IndexingProgress) -> Void)? = nil
    ) async throws -> ProjectSyncReport {
        try ensureModelSpace(spec: spec)
        let dbURL = projectDatabaseURL(projectId: project.id, spaceKey: spec.spaceKey)
        let vs = try store(at: dbURL, spaceKey: spec.spaceKey, dimensions: spec.dimensions)

        let storedChunkTarget = vs.metaValue(for: "chunk_target_chars").flatMap(Int.init)
        let forceRechunk = storedChunkTarget != nil && storedChunkTarget != chunking.clampedTarget

        onProgress?(IndexingProgress(phase: "Scanning file changes..."))
        let discovered = DocumentExtractor.discoverFiles(
            in: project.folderPaths,
            ignorePatterns: project.ignorePatterns,
            maxFileSizeMB: project.maxFileSizeMB
        )
        let existingList = try vs.allFiles()
        var existingByRel = [String: IndexedFileRecord]()
        for rec in existingList { existingByRel[rec.relativePath] = rec }

        let currentSet = Set(discovered.map(\.relativePath))
        let unreadable = unreadableFolders(of: project)
        var deletedCount = 0
        for old in existingList where !currentSet.contains(old.relativePath) && !Self.isInside(old, unreadable) {
            try vs.deleteFile(relPath: old.relativePath)
            deletedCount += 1
        }

        let totalFiles = discovered.count
        var completedFiles = 0
        var addedCount = 0
        var modifiedCount = 0
        var unchangedCount = 0

        for file in discovered {
            try Task.checkCancellation()
            onProgress?(IndexingProgress(
                phase: "Scanning file changes",
                completedFiles: completedFiles,
                totalFiles: totalFiles,
                currentFile: file.relativePath
            ))

            let prev = existingByRel[file.relativePath]
            if !forceRechunk,
                let prev,
                abs(prev.mtime - file.mtime) < 0.001,
                prev.size == file.size,
                prev.status == .ready || prev.status == .ocrRequired
            {
                unchangedCount += 1
                completedFiles += 1
                continue
            }

            let sha: String
            do {
                sha = try DocumentExtractor.sha256File(at: file.absolutePath)
            } catch {
                let failRec = IndexedFileRecord(
                    relativePath: file.relativePath,
                    absolutePath: file.absolutePath,
                    mtime: file.mtime,
                    size: file.size,
                    sha256: "",
                    status: .failed,
                    chunkCount: 0,
                    errorMessage: error.localizedDescription
                )
                try vs.upsertFile(failRec, chunks: [])
                completedFiles += 1
                continue
            }

            if !forceRechunk,
                let prev,
                prev.sha256 == sha,
                prev.status == .ready || prev.status == .ocrRequired
            {
                if abs(prev.mtime - file.mtime) >= 0.001 || prev.size != file.size {
                    try? vs.updateFileMtime(relPath: file.relativePath, mtime: file.mtime, size: file.size)
                }
                unchangedCount += 1
                completedFiles += 1
                continue
            }

            do {
                let extraction = try DocumentExtractor.extract(at: file.absolutePath)
                switch extraction {
                case .ocrRequired:
                    let rec = IndexedFileRecord(
                        relativePath: file.relativePath,
                        absolutePath: file.absolutePath,
                        mtime: file.mtime,
                        size: file.size,
                        sha256: sha,
                        status: .ocrRequired,
                        chunkCount: 0,
                        errorMessage: "Scanned PDF with no selectable text"
                    )
                    try vs.upsertFile(rec, chunks: [])
                case .skipped(let reason):
                    let rec = IndexedFileRecord(
                        relativePath: file.relativePath,
                        absolutePath: file.absolutePath,
                        mtime: file.mtime,
                        size: file.size,
                        sha256: sha,
                        status: .skipped,
                        chunkCount: 0,
                        errorMessage: reason
                    )
                    try vs.upsertFile(rec, chunks: [])
                case .text(let sections, let isMarkdown, let isCode):
                    let drafts = TextChunker.chunkDocument(
                        sourceId: file.relativePath,
                        sourceName: URL(fileURLWithPath: file.relativePath).lastPathComponent,
                        sections: sections,
                        isMarkdown: isMarkdown,
                        isCode: isCode,
                        targetChars: chunking.clampedTarget,
                        maxChars: chunking.maxChars,
                        overlapChars: chunking.overlapChars
                    )
                    guard !drafts.isEmpty else {
                        let rec = IndexedFileRecord(
                            relativePath: file.relativePath,
                            absolutePath: file.absolutePath,
                            mtime: file.mtime,
                            size: file.size,
                            sha256: sha,
                            status: .skipped,
                            chunkCount: 0,
                            errorMessage: "No chunks extracted"
                        )
                        try vs.upsertFile(rec, chunks: [])
                        break
                    }
                    let vectors = try await embeddingClient.embed(
                        texts: drafts.map(\.text),
                        isQuery: false,
                        spec: spec,
                        credentials: credentials
                    )
                    let pairs = Array(zip(drafts, vectors))
                    let rec = IndexedFileRecord(
                        relativePath: file.relativePath,
                        absolutePath: file.absolutePath,
                        mtime: file.mtime,
                        size: file.size,
                        sha256: sha,
                        status: .ready,
                        chunkCount: pairs.count
                    )
                    try vs.upsertFile(rec, chunks: pairs)
                }
                if prev == nil { addedCount += 1 } else { modifiedCount += 1 }
            } catch {
                // A cancelled request throws URLError. The file keeps the entry it had.
                if Task.isCancelled || error is CancellationError { throw CancellationError() }
                let failRec = IndexedFileRecord(
                    relativePath: file.relativePath,
                    absolutePath: file.absolutePath,
                    mtime: file.mtime,
                    size: file.size,
                    sha256: sha,
                    status: .failed,
                    chunkCount: 0,
                    errorMessage: error.localizedDescription
                )
                try vs.upsertFile(failRec, chunks: [])
            }
            completedFiles += 1
        }

        try vs.setMetaValue(String(chunking.clampedTarget), for: "chunk_target_chars")
        onProgress?(IndexingProgress(phase: "Done", completedFiles: totalFiles, totalFiles: totalFiles))
        let status = projectStatus(projectId: project.id, spaceKey: spec.spaceKey)
        return ProjectSyncReport(
            status: status,
            addedCount: addedCount,
            modifiedCount: modifiedCount,
            deletedCount: deletedCount,
            skippedUnchangedCount: unchangedCount
        )
    }

    /// Search must not find a meeting the user removed, whichever model indexed it.
    /// A sync that is already running skips these from here on, so it cannot write them back.
    public func deleteMeetings(_ ids: Set<String>) throws {
        meetingLock.withLock { removedMeetings.formUnion(ids) }
        // One damaged index must not keep the meeting in the others.
        var failure: Error?
        for space in listModelSpaces() where space.hasMeetingsIndex {
            do {
                let url = meetingsDatabaseURL(spaceKey: space.spaceKey)
                let vs = try store(at: url, spaceKey: space.spaceKey, dimensions: space.spec?.dimensions ?? 0)
                for id in ids { try vs.deleteFile(relPath: id) }
            } catch { failure = error }
        }
        if let failure { throw failure }
    }

    public func syncMeetings(
        _ meetings: [MeetingDocumentInput],
        spec: EmbeddingModelSpec,
        chunking: ChunkingConfig = ChunkingConfig(),
        embeddingClient: EmbeddingClientProtocol,
        credentials: RAGCredentials,
        onProgress: (@Sendable (IndexingProgress) -> Void)? = nil
    ) async throws -> MeetingsIndexStatus {
        try ensureModelSpace(spec: spec)
        let dbURL = meetingsDatabaseURL(spaceKey: spec.spaceKey)
        let vs = try store(at: dbURL, spaceKey: spec.spaceKey, dimensions: spec.dimensions)

        let storedChunkTarget = vs.metaValue(for: "chunk_target_chars").flatMap(Int.init)
        let forceRechunk = storedChunkTarget != nil && storedChunkTarget != chunking.clampedTarget

        let existingList = try vs.allFiles()
        var existingById = [String: IndexedFileRecord]()
        for rec in existingList { existingById[rec.relativePath] = rec }

        let validIds = Set(meetings.map(\.id))
        for old in existingList where !validIds.contains(old.relativePath) {
            try vs.deleteFile(relPath: old.relativePath)
        }

        let total = meetings.count
        var completed = 0
        for meeting in meetings {
            try Task.checkCancellation()
            guard !meetingLock.withLock({ removedMeetings.contains(meeting.id) }) else { continue }
            onProgress?(IndexingProgress(
                phase: "Indexing meetings",
                completedFiles: completed,
                totalFiles: total,
                currentFile: meeting.title
            ))

            if !forceRechunk,
                let prev = existingById[meeting.id],
                prev.sha256 == meeting.contentHash,
                prev.status == .ready
            {
                completed += 1
                continue
            }

            let drafts = TextChunker.chunkMeeting(
                meeting,
                targetChars: chunking.meetingTargetChars,
                maxChars: chunking.meetingMaxChars
            )
            if drafts.isEmpty {
                let rec = IndexedFileRecord(
                    relativePath: meeting.id,
                    absolutePath: meeting.id,
                    mtime: meeting.date.timeIntervalSince1970,
                    size: 0,
                    sha256: meeting.contentHash,
                    status: .skipped,
                    chunkCount: 0
                )
                try writeMeeting(rec, chunks: [], to: vs)
                completed += 1
                continue
            }

            let vectors = try await embeddingClient.embed(
                texts: drafts.map(\.text),
                isQuery: false,
                spec: spec,
                credentials: credentials
            )
            let pairs = Array(zip(drafts, vectors))
            let rec = IndexedFileRecord(
                relativePath: meeting.id,
                absolutePath: meeting.id,
                mtime: meeting.date.timeIntervalSince1970,
                size: Int64(drafts.reduce(0) { $0 + $1.text.utf8.count }),
                sha256: meeting.contentHash,
                status: .ready,
                chunkCount: pairs.count
            )
            try writeMeeting(rec, chunks: pairs, to: vs)
            completed += 1
        }

        try vs.setMetaValue(String(chunking.clampedTarget), for: "chunk_target_chars")
        onProgress?(IndexingProgress(phase: "Done", completedFiles: total, totalFiles: total))
        return meetingsStatus(spaceKey: spec.spaceKey)
    }

    private func writeMeeting(_ rec: IndexedFileRecord, chunks: [(ChunkDraft, [Float])], to vs: VectorStore) throws {
        try meetingLock.withLock {
            guard !removedMeetings.contains(rec.relativePath) else { return }
            try vs.upsertFile(rec, chunks: chunks)
        }
    }

    private func removeSQLiteArtifacts(at dbURL: URL) {
        let base = dbURL.path
        for path in [base, base + "-wal", base + "-shm"] {
            if fm.fileExists(atPath: path) {
                try? fm.removeItem(atPath: path)
            }
        }
    }

    private func directoryBytes(at root: URL) -> Int64 {
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        while let url = enumerator.nextObject() as? URL {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}
