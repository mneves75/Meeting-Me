import Accelerate
import Foundation
import NaturalLanguage
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum RAGTokenizer {
    /// Produces space-separated lowercase lexical tokens across CJK, Latin, French/Spanish,
    /// and code identifiers (snake_case / camelCase) for SQLite FTS5 indexing & querying.
    public static func tokenize(_ text: String) -> [String] {
        var tokens = [String]()
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let raw = String(text[range])
            let lowered = raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !lowered.isEmpty else { return true }
            tokens.append(lowered)

            // Also split camelCase / snake_case identifiers into sub-tokens so both
            // exact identifier and partial word queries match BM25 cleanly.
            if raw.contains("_") || raw.contains(where: { $0.isUppercase }) {
                for sub in splitIdentifier(raw) where sub != lowered && sub.count >= 2 {
                    tokens.append(sub)
                }
            }
            return true
        }
        // Preserve full snake_case identifiers (NLTokenizer splits on underscores).
        if text.contains("_"),
            let regex = try? NSRegularExpression(pattern: "[A-Za-z][A-Za-z0-9]*_[A-Za-z0-9_]+")
        {
            let ns = text as NSString
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let raw = ns.substring(with: match.range)
                let lowered = raw.lowercased()
                tokens.append(lowered)
                for sub in splitIdentifier(raw) where sub != lowered && sub.count >= 2 {
                    tokens.append(sub)
                }
            }
        }
        return tokens
    }

    public static func ftsDocumentText(_ text: String) -> String {
        tokenize(text).joined(separator: " ")
    }

    /// Builds a safe FTS5 OR-query from user text (never throws syntax errors on punctuation).
    public static func ftsQuery(_ query: String, maxTerms: Int = 24) -> String? {
        var seen = Set<String>()
        var terms = [String]()
        for token in tokenize(query) {
            guard token.count >= 2 || token.unicodeScalars.contains(where: { $0.value >= 0x4E00 }) else { continue }
            let clean = token.replacingOccurrences(of: "\"", with: "")
            guard !clean.isEmpty, seen.insert(clean).inserted else { continue }
            terms.append("\"\(clean)\"")
            if terms.count >= maxTerms { break }
        }
        return terms.isEmpty ? nil : terms.joined(separator: " OR ")
    }

    private static func splitIdentifier(_ raw: String) -> [String] {
        var parts = [String]()
        var current = ""
        var prevLower = false
        for ch in raw {
            if ch == "_" || ch == "-" || ch == "." || ch == "/" {
                if !current.isEmpty {
                    parts.append(current.lowercased())
                    current = ""
                }
                prevLower = false
            } else if ch.isUppercase && prevLower && !current.isEmpty {
                parts.append(current.lowercased())
                current = String(ch)
                prevLower = false
            } else {
                current.append(ch)
                prevLower = ch.isLowercase
            }
        }
        if !current.isEmpty { parts.append(current.lowercased()) }
        return parts
    }
}

public enum VectorMath {
    /// Returns a unit-norm Float32 vector, or nil if invalid (empty, NaN, Inf, or zero norm).
    public static func normalize(_ vector: [Float]) -> [Float]? {
        guard !vector.isEmpty else { return nil }
        for v in vector {
            if !v.isFinite { return nil }
        }
        var sumSq: Float = 0
        vDSP_svesq(vector, 1, &sumSq, vDSP_Length(vector.count))
        let norm = sqrt(sumSq)
        guard norm.isFinite && norm > 1e-8 else { return nil }
        var scale = 1.0 / norm
        var out = [Float](repeating: 0, count: vector.count)
        vDSP_vsmul(vector, 1, &scale, &out, 1, vDSP_Length(vector.count))
        return out
    }

    public static func encodeFloat32(_ vector: [Float]) -> Data {
        vector.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}

public struct StoreStats: Equatable, Sendable {
    public var fileCount: Int
    public var readyFileCount: Int
    public var ocrRequiredCount: Int
    public var failedCount: Int
    public var chunkCount: Int
    public var lastIndexedAt: Date?
    public var databaseBytes: Int64
}

/// Self-contained per-project / per-meetings SQLite vector + FTS5 store.
/// Uses macOS system `libsqlite3` + `Accelerate` (`vDSP`) with zero external dependencies.
public final class VectorStore {
    public let path: URL
    private let lock = NSLock()
    private var db: OpaquePointer?

    // In-memory normalized matrix cache for ultra-fast exact SIMD cosine search.
    private var cacheValid = false
    private var cachedDim = 0
    private var cachedChunkIDs = [Int64]()
    private var cachedMatrix = [Float]()

    public init(path: URL, spaceKey: String, dimensions: Int) throws {
        self.path = path
        try FileManager.default.createDirectory(
            at: path.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(
            path.path,
            &handle,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard rc == SQLITE_OK, let handle else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open failed (\(rc))"
            if let handle { sqlite3_close(handle) }
            throw RAGError.databaseError(msg)
        }
        self.db = handle
        try configureAndMigrate(spaceKey: spaceKey, dimensions: dimensions)
    }

    deinit {
        close()
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        if let db {
            sqlite3_close_v2(db)
            self.db = nil
        }
        invalidateCacheLocked()
    }

    private func invalidateCacheLocked() {
        cacheValid = false
        cachedDim = 0
        cachedChunkIDs.removeAll(keepingCapacity: false)
        cachedMatrix.removeAll(keepingCapacity: false)
    }

    private func execLocked(_ sql: String) throws {
        guard let db else { throw RAGError.databaseError("Database closed") }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            sqlite3_free(errMsg)
            throw RAGError.databaseError("\(msg) [sql: \(sql.prefix(80))]")
        }
    }

    private func configureAndMigrate(spaceKey: String, dimensions: Int) throws {
        lock.lock()
        defer { lock.unlock() }
        try execLocked("PRAGMA journal_mode = WAL;")
        try execLocked("PRAGMA synchronous = NORMAL;")
        try execLocked("PRAGMA foreign_keys = ON;")
        try execLocked("PRAGMA busy_timeout = 5000;")

        try execLocked("""
            CREATE TABLE IF NOT EXISTS meta (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS files (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                rel_path TEXT UNIQUE NOT NULL,
                abs_path TEXT NOT NULL,
                mtime REAL NOT NULL,
                size INTEGER NOT NULL,
                sha256 TEXT NOT NULL,
                status TEXT NOT NULL,
                chunk_count INTEGER NOT NULL DEFAULT 0,
                error_msg TEXT,
                updated_at REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS chunks (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                file_id INTEGER NOT NULL REFERENCES files(id) ON DELETE CASCADE,
                source_kind TEXT NOT NULL,
                source_id TEXT NOT NULL,
                source_name TEXT NOT NULL,
                locator TEXT NOT NULL,
                chunk_index INTEGER NOT NULL,
                text TEXT NOT NULL,
                timestamp REAL,
                vector BLOB NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_chunks_file_id ON chunks(file_id);
            CREATE INDEX IF NOT EXISTS idx_chunks_source_id ON chunks(source_id);
            CREATE VIRTUAL TABLE IF NOT EXISTS chunks_fts USING fts5(
                chunk_id UNINDEXED,
                tokens,
                tokenize='unicode61'
            );
            """)

        let existingSpace = try readMetaLocked("space_key")
        if let existingSpace, existingSpace != spaceKey {
            throw RAGError.databaseError("Embedding space mismatch: store is \(existingSpace), expected \(spaceKey)")
        }
        try writeMetaLocked("schema_version", "1")
        try writeMetaLocked("space_key", spaceKey)
        if dimensions > 0 {
            try writeMetaLocked("dimensions", String(dimensions))
        }
    }

    private func readMetaLocked(_ key: String) throws -> String? {
        guard let db else { throw RAGError.databaseError("Database closed") }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT value FROM meta WHERE key = ?;", -1, &stmt, nil) == SQLITE_OK else {
            throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
        }
        sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT)
        if sqlite3_step(stmt) == SQLITE_ROW, let ptr = sqlite3_column_text(stmt, 0) {
            return String(cString: ptr)
        }
        return nil
    }

    private func writeMetaLocked(_ key: String, _ value: String) throws {
        guard let db else { throw RAGError.databaseError("Database closed") }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(
            db,
            "INSERT INTO meta(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK else {
            throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
        }
        sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 2, value, -1, SQLITE_TRANSIENT)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func metaValue(for key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return (try? readMetaLocked(key)) ?? nil
    }

    public func setMetaValue(_ value: String, for key: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try writeMetaLocked(key, value)
    }

    public func allFiles() throws -> [IndexedFileRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw RAGError.databaseError("Database closed") }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = "SELECT rel_path, abs_path, mtime, size, sha256, status, chunk_count, error_msg FROM files ORDER BY rel_path;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
        }
        var out = [IndexedFileRecord]()
        while sqlite3_step(stmt) == SQLITE_ROW {
            let rel = colText(stmt, 0)
            let abs = colText(stmt, 1)
            let mtime = sqlite3_column_double(stmt, 2)
            let size = sqlite3_column_int64(stmt, 3)
            let sha = colText(stmt, 4)
            let statusStr = colText(stmt, 5)
            let count = Int(sqlite3_column_int(stmt, 6))
            let err = sqlite3_column_text(stmt, 7).map { String(cString: $0) }
            out.append(IndexedFileRecord(
                relativePath: rel,
                absolutePath: abs,
                mtime: mtime,
                size: size,
                sha256: sha,
                status: IndexedFileStatus(rawValue: statusStr) ?? .failed,
                chunkCount: count,
                errorMessage: err
            ))
        }
        return out
    }

    public func upsertFile(_ record: IndexedFileRecord, chunks: [(ChunkDraft, [Float])]) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw RAGError.databaseError("Database closed") }

        var normalizedChunks = [(ChunkDraft, Data)]()
        normalizedChunks.reserveCapacity(chunks.count)
        for (draft, vec) in chunks {
            guard let unit = VectorMath.normalize(vec) else {
                throw RAGError.embeddingFailed("Invalid embedding vector for \(record.relativePath)#\(draft.chunkIndex)")
            }
            normalizedChunks.append((draft, VectorMath.encodeFloat32(unit)))
        }

        try execLocked("BEGIN IMMEDIATE;")
        do {
            try deleteFileLocked(relPath: record.relativePath)

            var fileStmt: OpaquePointer?
            defer { sqlite3_finalize(fileStmt) }
            let insertFileSQL = """
                INSERT INTO files(rel_path, abs_path, mtime, size, sha256, status, chunk_count, error_msg, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
                """
            guard sqlite3_prepare_v2(db, insertFileSQL, -1, &fileStmt, nil) == SQLITE_OK else {
                throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
            }
            sqlite3_bind_text(fileStmt, 1, record.relativePath, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(fileStmt, 2, record.absolutePath, -1, SQLITE_TRANSIENT)
            sqlite3_bind_double(fileStmt, 3, record.mtime)
            sqlite3_bind_int64(fileStmt, 4, record.size)
            sqlite3_bind_text(fileStmt, 5, record.sha256, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(fileStmt, 6, record.status.rawValue, -1, SQLITE_TRANSIENT)
            sqlite3_bind_int(fileStmt, 7, Int32(normalizedChunks.count))
            if let err = record.errorMessage {
                sqlite3_bind_text(fileStmt, 8, err, -1, SQLITE_TRANSIENT)
            } else {
                sqlite3_bind_null(fileStmt, 8)
            }
            let now = Date().timeIntervalSince1970
            sqlite3_bind_double(fileStmt, 9, now)
            guard sqlite3_step(fileStmt) == SQLITE_DONE else {
                throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
            }
            let fileId = sqlite3_last_insert_rowid(db)

            if !normalizedChunks.isEmpty {
                var chunkStmt: OpaquePointer?
                var ftsStmt: OpaquePointer?
                defer {
                    sqlite3_finalize(chunkStmt)
                    sqlite3_finalize(ftsStmt)
                }
                let insertChunkSQL = """
                    INSERT INTO chunks(file_id, source_kind, source_id, source_name, locator, chunk_index, text, timestamp, vector)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """
                let insertFTSSQL = "INSERT INTO chunks_fts(chunk_id, tokens) VALUES (?, ?);"
                guard sqlite3_prepare_v2(db, insertChunkSQL, -1, &chunkStmt, nil) == SQLITE_OK,
                    sqlite3_prepare_v2(db, insertFTSSQL, -1, &ftsStmt, nil) == SQLITE_OK
                else {
                    throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
                }

                for (draft, blob) in normalizedChunks {
                    sqlite3_reset(chunkStmt)
                    sqlite3_clear_bindings(chunkStmt)
                    sqlite3_bind_int64(chunkStmt, 1, fileId)
                    sqlite3_bind_text(chunkStmt, 2, draft.sourceKind.rawValue, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_text(chunkStmt, 3, draft.sourceId, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_text(chunkStmt, 4, draft.sourceName, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_text(chunkStmt, 5, draft.locator, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_int(chunkStmt, 6, Int32(draft.chunkIndex))
                    sqlite3_bind_text(chunkStmt, 7, draft.text, -1, SQLITE_TRANSIENT)
                    if let ts = draft.timestamp {
                        sqlite3_bind_double(chunkStmt, 8, ts.timeIntervalSince1970)
                    } else {
                        sqlite3_bind_null(chunkStmt, 8)
                    }
                    _ = blob.withUnsafeBytes { ptr in
                        sqlite3_bind_blob(chunkStmt, 9, ptr.baseAddress, Int32(blob.count), SQLITE_TRANSIENT)
                    }
                    guard sqlite3_step(chunkStmt) == SQLITE_DONE else {
                        throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
                    }
                    let chunkId = sqlite3_last_insert_rowid(db)

                    let ftsText = RAGTokenizer.ftsDocumentText("\(draft.sourceName) \(draft.locator) \(draft.text)")
                    sqlite3_reset(ftsStmt)
                    sqlite3_clear_bindings(ftsStmt)
                    sqlite3_bind_int64(ftsStmt, 1, chunkId)
                    sqlite3_bind_text(ftsStmt, 2, ftsText, -1, SQLITE_TRANSIENT)
                    guard sqlite3_step(ftsStmt) == SQLITE_DONE else {
                        throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
                    }
                }
            }

            try writeMetaLocked("updated_at", String(now))
            try execLocked("COMMIT;")
            invalidateCacheLocked()
        } catch {
            try? execLocked("ROLLBACK;")
            throw error
        }
    }

    public func updateFileMtime(relPath: String, mtime: Double, size: Int64) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw RAGError.databaseError("Database closed") }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "UPDATE files SET mtime = ?, size = ? WHERE rel_path = ?;", -1, &stmt, nil) == SQLITE_OK else {
            throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
        }
        sqlite3_bind_double(stmt, 1, mtime)
        sqlite3_bind_int64(stmt, 2, size)
        sqlite3_bind_text(stmt, 3, relPath, -1, SQLITE_TRANSIENT)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func deleteFile(relPath: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try execLocked("BEGIN IMMEDIATE;")
        do {
            try deleteFileLocked(relPath: relPath)
            try writeMetaLocked("updated_at", String(Date().timeIntervalSince1970))
            try execLocked("COMMIT;")
            invalidateCacheLocked()
        } catch {
            try? execLocked("ROLLBACK;")
            throw error
        }
    }

    /// Reads the text index once. Deleting file by file would read all of it for each one.
    public func deleteFiles(inside folder: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        try execLocked("BEGIN IMMEDIATE;")
        do {
            for sql in [
                """
                DELETE FROM chunks_fts WHERE chunk_id IN (
                    SELECT c.id FROM chunks c JOIN files f ON f.id = c.file_id
                    WHERE substr(f.abs_path, 1, length(?1)) = ?1);
                """,
                "DELETE FROM files WHERE substr(abs_path, 1, length(?1)) = ?1;",
            ] {
                var stmt: OpaquePointer?
                defer { sqlite3_finalize(stmt) }
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
                    sqlite3_bind_text(stmt, 1, prefix, -1, SQLITE_TRANSIENT) == SQLITE_OK,
                    sqlite3_step(stmt) == SQLITE_DONE
                else { throw RAGError.databaseError(String(cString: sqlite3_errmsg(db))) }
            }
            try writeMetaLocked("updated_at", String(Date().timeIntervalSince1970))
            try execLocked("COMMIT;")
            invalidateCacheLocked()
        } catch {
            try? execLocked("ROLLBACK;")
            throw error
        }
    }

    private func deleteFileLocked(relPath: String) throws {
        guard let db else { throw RAGError.databaseError("Database closed") }
        var idStmt: OpaquePointer?
        defer { sqlite3_finalize(idStmt) }
        guard sqlite3_prepare_v2(db, "SELECT id FROM files WHERE rel_path = ?;", -1, &idStmt, nil) == SQLITE_OK else {
            throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
        }
        sqlite3_bind_text(idStmt, 1, relPath, -1, SQLITE_TRANSIENT)
        guard sqlite3_step(idStmt) == SQLITE_ROW else { return }
        let fileId = sqlite3_column_int64(idStmt, 0)

        var delFTS: OpaquePointer?
        defer { sqlite3_finalize(delFTS) }
        guard sqlite3_prepare_v2(
            db,
            "DELETE FROM chunks_fts WHERE chunk_id IN (SELECT id FROM chunks WHERE file_id = ?);",
            -1,
            &delFTS,
            nil
        ) == SQLITE_OK else {
            throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
        }
        sqlite3_bind_int64(delFTS, 1, fileId)
        guard sqlite3_step(delFTS) == SQLITE_DONE else {
            throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
        }

        var delFile: OpaquePointer?
        defer { sqlite3_finalize(delFile) }
        guard sqlite3_prepare_v2(db, "DELETE FROM files WHERE id = ?;", -1, &delFile, nil) == SQLITE_OK else {
            throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
        }
        sqlite3_bind_int64(delFile, 1, fileId)
        guard sqlite3_step(delFile) == SQLITE_DONE else {
            throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func stats() throws -> StoreStats {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw RAGError.databaseError("Database closed") }
        var fileCount = 0, readyCount = 0, ocrCount = 0, failedCount = 0, chunkCount = 0
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(
            db,
            "SELECT status, COUNT(*) FROM files GROUP BY status;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let st = colText(stmt, 0)
                let cnt = Int(sqlite3_column_int(stmt, 1))
                fileCount += cnt
                switch IndexedFileStatus(rawValue: st) {
                case .ready: readyCount += cnt
                case .ocrRequired: ocrCount += cnt
                case .failed: failedCount += cnt
                default: break
                }
            }
        }
        sqlite3_finalize(stmt)

        var cStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM chunks;", -1, &cStmt, nil) == SQLITE_OK {
            if sqlite3_step(cStmt) == SQLITE_ROW {
                chunkCount = Int(sqlite3_column_int(cStmt, 0))
            }
        }
        sqlite3_finalize(cStmt)

        let updatedStr = try readMetaLocked("updated_at")
        let lastDate = updatedStr.flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
        let bytes = (try? path.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return StoreStats(
            fileCount: fileCount,
            readyFileCount: readyCount,
            ocrRequiredCount: ocrCount,
            failedCount: failedCount,
            chunkCount: chunkCount,
            lastIndexedAt: lastDate,
            databaseBytes: bytes
        )
    }

    private func ensureMatrixCacheLocked() throws {
        if cacheValid { return }
        guard let db else { throw RAGError.databaseError("Database closed") }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT id, vector FROM chunks ORDER BY id;", -1, &stmt, nil) == SQLITE_OK else {
            throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
        }
        var ids = [Int64]()
        var matrix = [Float]()
        var dim = 0
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = sqlite3_column_int64(stmt, 0)
            let bytes = Int(sqlite3_column_bytes(stmt, 1))
            guard bytes > 0, let raw = sqlite3_column_blob(stmt, 1) else { continue }
            let count = bytes / MemoryLayout<Float>.size
            if dim == 0 { dim = count }
            guard count == dim else { continue }
            ids.append(id)
            let buf = UnsafeBufferPointer(start: raw.assumingMemoryBound(to: Float.self), count: count)
            matrix.append(contentsOf: buf)
        }
        cachedDim = dim
        cachedChunkIDs = ids
        cachedMatrix = matrix
        cacheValid = true
    }

    /// Exact SIMD cosine similarity search over all normalized vectors in this store.
    public func searchDense(
        queryVector: [Float],
        limit: Int = 20,
        excludeSourceId: String? = nil
    ) throws -> [(chunk: RAGChunk, score: Double)] {
        guard let qNorm = VectorMath.normalize(queryVector) else { return [] }
        lock.lock()
        defer { lock.unlock() }
        try ensureMatrixCacheLocked()
        let count = cachedChunkIDs.count
        let dim = cachedDim
        guard count > 0, dim == qNorm.count else { return [] }

        var scores = [Float](repeating: 0, count: count)
        cachedMatrix.withUnsafeBufferPointer { matPtr in
            qNorm.withUnsafeBufferPointer { qPtr in
                for i in 0..<count {
                    var dot: Float = 0
                    vDSP_dotpr(matPtr.baseAddress!.advanced(by: i * dim), 1, qPtr.baseAddress!, 1, &dot, vDSP_Length(dim))
                    scores[i] = dot
                }
            }
        }

        let overFetch = min(count, limit + (excludeSourceId != nil ? 12 : 0))
        let topIndices = scores.enumerated()
            .sorted { $0.element > $1.element }
            .prefix(overFetch)

        let idScorePairs: [(Int64, Double)] = topIndices.map { (cachedChunkIDs[$0.offset], Double($0.element)) }
        let fetched = try fetchChunksLocked(ids: idScorePairs.map(\.0))
        var out = [(RAGChunk, Double)]()
        for (id, score) in idScorePairs {
            guard let chunk = fetched[id] else { continue }
            if let ex = excludeSourceId, chunk.sourceId == ex { continue }
            out.append((chunk, score))
            if out.count >= limit { break }
        }
        return out
    }

    /// Multilingual FTS5 BM25 lexical search.
    public func searchLexical(
        query: String,
        limit: Int = 20,
        excludeSourceId: String? = nil
    ) throws -> [(chunk: RAGChunk, score: Double)] {
        guard let ftsExpr = RAGTokenizer.ftsQuery(query) else { return [] }
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw RAGError.databaseError("Database closed") }

        let sql = """
            SELECT c.id, c.source_kind, c.source_id, c.source_name, c.locator, c.chunk_index, c.text, c.timestamp,
                   bm25(chunks_fts) AS rank
            FROM chunks_fts
            JOIN chunks c ON c.id = chunks_fts.chunk_id
            WHERE chunks_fts MATCH ?
            ORDER BY rank ASC
            LIMIT ?;
            """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            return []
        }
        sqlite3_bind_text(stmt, 1, ftsExpr, -1, SQLITE_TRANSIENT)
        sqlite3_bind_int(stmt, 2, Int32(limit + (excludeSourceId != nil ? 12 : 0)))

        var out = [(RAGChunk, Double)]()
        while sqlite3_step(stmt) == SQLITE_ROW {
            let chunk = readChunkRow(stmt)
            if let ex = excludeSourceId, chunk.sourceId == ex { continue }
            // SQLite bm25() returns negative scores where more negative = better match.
            let rawRank = sqlite3_column_double(stmt, 8)
            let positiveScore = 1.0 / (1.0 + max(0.0, rawRank + 10.0) / 10.0)
            out.append((chunk, positiveScore))
            if out.count >= limit { break }
        }
        return out
    }

    private func fetchChunksLocked(ids: [Int64]) throws -> [Int64: RAGChunk] {
        guard let db, !ids.isEmpty else { return [:] }
        let placeholders = ids.map { _ in "?" }.joined(separator: ",")
        let sql = """
            SELECT id, source_kind, source_id, source_name, locator, chunk_index, text, timestamp
            FROM chunks WHERE id IN (\(placeholders));
            """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw RAGError.databaseError(String(cString: sqlite3_errmsg(db)))
        }
        for (idx, id) in ids.enumerated() {
            sqlite3_bind_int64(stmt, Int32(idx + 1), id)
        }
        var map = [Int64: RAGChunk]()
        while sqlite3_step(stmt) == SQLITE_ROW {
            let chunk = readChunkRow(stmt)
            map[chunk.id] = chunk
        }
        return map
    }

    private func colText(_ stmt: OpaquePointer?, _ index: Int32) -> String {
        sqlite3_column_text(stmt, index).map { String(cString: $0) } ?? ""
    }

    private func readChunkRow(_ stmt: OpaquePointer?) -> RAGChunk {
        let id = sqlite3_column_int64(stmt, 0)
        let kindStr = colText(stmt, 1)
        let sourceId = colText(stmt, 2)
        let sourceName = colText(stmt, 3)
        let locator = colText(stmt, 4)
        let chunkIdx = Int(sqlite3_column_int(stmt, 5))
        let text = colText(stmt, 6)
        let ts: Date? = sqlite3_column_type(stmt, 7) == SQLITE_NULL
            ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7))
        return RAGChunk(
            id: id,
            sourceKind: ChunkSourceKind(rawValue: kindStr) ?? .document,
            sourceId: sourceId,
            sourceName: sourceName,
            locator: locator,
            chunkIndex: chunkIdx,
            text: text,
            timestamp: ts
        )
    }
}
