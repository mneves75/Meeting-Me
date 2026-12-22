import AppKit
import CryptoKit
import Foundation
import PDFKit

public struct ExtractedSection: Equatable, Sendable {
    public var locator: String
    public var text: String

    public init(locator: String, text: String) {
        self.locator = locator
        self.text = text
    }
}

public enum DocumentExtractionResult: Equatable, Sendable {
    case text([ExtractedSection], isMarkdown: Bool, isCode: Bool)
    case ocrRequired
    case skipped(String)
}

public struct DiscoveredFile: Equatable, Sendable {
    public var rootFolder: String
    public var relativePath: String
    public var absolutePath: String
    public var mtime: Double
    public var size: Int64

    public init(rootFolder: String, relativePath: String, absolutePath: String, mtime: Double, size: Int64) {
        self.rootFolder = rootFolder
        self.relativePath = relativePath
        self.absolutePath = absolutePath
        self.mtime = mtime
        self.size = size
    }
}

public enum DocumentExtractor {
    public static let markdownExtensions: Set<String> = ["md", "markdown", "mdx"]
    public static let richTextExtensions: Set<String> = ["docx", "doc", "rtf", "odt"]
    public static let htmlExtensions: Set<String> = ["html", "htm"]
    public static let plainExtensions: Set<String> = [
        "txt", "csv", "tsv", "json", "jsonl", "yaml", "yml", "toml", "xml", "ini", "conf", "log", "tex", "rst", "org",
    ]
    public static let codeExtensions: Set<String> = [
        "swift", "py", "ts", "tsx", "js", "jsx", "mjs", "cjs", "go", "rs", "java", "kt", "kts",
        "c", "cc", "cpp", "cxx", "h", "hpp", "m", "mm", "cs", "rb", "php", "sql", "sh", "zsh",
        "bash", "css", "scss", "less", "vue", "svelte", "dockerfile", "makefile", "gradle",
    ]

    public static let supportedExtensions: Set<String> = {
        var s = Set<String>(["pdf"])
        s.formUnion(markdownExtensions)
        s.formUnion(richTextExtensions)
        s.formUnion(htmlExtensions)
        s.formUnion(plainExtensions)
        s.formUnion(codeExtensions)
        return s
    }()

    public static func isSupported(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if supportedExtensions.contains(ext) { return true }
        let name = url.lastPathComponent.lowercased()
        return name == "readme" || name == "license" || name == "dockerfile" || name == "makefile"
    }

    public static func discoverFiles(
        in folders: [String],
        ignorePatterns: [String] = RAGProject.defaultIgnorePatterns,
        maxFileSizeMB: Int = 20
    ) -> [DiscoveredFile] {
        let fm = FileManager.default
        let maxBytes = Int64(max(1, maxFileSizeMB)) * 1024 * 1024
        let ignoreSet = Set(ignorePatterns.map { $0.lowercased() })
        var results = [DiscoveredFile]()
        var seenAbs = Set<String>()

        let normalizedRoots = folders.map { URL(fileURLWithPath: $0).standardizedFileURL }
        var nameCounts = [String: Int]()
        for root in normalizedRoots {
            nameCounts[root.lastPathComponent, default: 0] += 1
        }

        for rootURL in normalizedRoots {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: rootURL.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let baseName = rootURL.lastPathComponent
            let rootName: String
            if (nameCounts[baseName] ?? 0) > 1 {
                rootName = "\(baseName)-\(sha256String(rootURL.path).prefix(6))"
            } else {
                rootName = baseName
            }
            let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"

            guard let enumerator = fm.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }

            while let item = enumerator.nextObject() as? URL {
                guard let vals = try? item.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]) else {
                    continue
                }
                if vals.isSymbolicLink == true {
                    if vals.isDirectory == true { enumerator.skipDescendants() }
                    continue
                }
                let nameLower = item.lastPathComponent.lowercased()
                if ignoreSet.contains(nameLower) || nameLower.hasPrefix(".") {
                    if vals.isDirectory == true { enumerator.skipDescendants() }
                    continue
                }
                if vals.isDirectory == true { continue }
                guard vals.isRegularFile == true else { continue }
                guard isSupported(url: item) else { continue }
                let size = Int64(vals.fileSize ?? 0)
                guard size > 0 && size <= maxBytes else { continue }
                let stdPath = item.standardizedFileURL.path
                guard seenAbs.insert(stdPath).inserted else { continue }
                let relWithinRoot = stdPath.hasPrefix(rootPrefix) ? String(stdPath.dropFirst(rootPrefix.count)) : item.lastPathComponent
                let relPath = folders.count > 1 ? "\(rootName)/\(relWithinRoot)" : relWithinRoot
                let mtime = vals.contentModificationDate?.timeIntervalSince1970 ?? 0
                results.append(DiscoveredFile(
                    rootFolder: rootURL.path,
                    relativePath: relPath,
                    absolutePath: stdPath,
                    mtime: mtime,
                    size: size
                ))
            }
        }
        return results.sorted { $0.relativePath < $1.relativePath }
    }

    public static func previewScan(
        folders: [String],
        ignorePatterns: [String] = RAGProject.defaultIgnorePatterns,
        maxFileSizeMB: Int = 20
    ) -> FolderScanPreview {
        let fm = FileManager.default
        let ignoreSet = Set(ignorePatterns.map { $0.lowercased() })
        var total = 0
        for rawFolder in folders {
            let rootURL = URL(fileURLWithPath: rawFolder).standardizedFileURL
            guard let enumerator = fm.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            while let item = enumerator.nextObject() as? URL {
                guard let vals = try? item.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]) else { continue }
                let nameLower = item.lastPathComponent.lowercased()
                if vals.isSymbolicLink == true || ignoreSet.contains(nameLower) {
                    if vals.isDirectory == true { enumerator.skipDescendants() }
                    continue
                }
                if vals.isRegularFile == true { total += 1 }
            }
        }
        let readable = discoverFiles(in: folders, ignorePatterns: ignorePatterns, maxFileSizeMB: maxFileSizeMB)
        var estChars = 0
        for file in readable {
            let ext = URL(fileURLWithPath: file.absolutePath).pathExtension.lowercased()
            if ext == "pdf" || richTextExtensions.contains(ext) {
                // Compressed binary docs yield roughly 15-25% text bytes on average.
                estChars += Int(min(Int64(500_000), max(200, file.size / 5)))
            } else {
                estChars += Int(min(Int64(500_000), file.size))
            }
        }
        return FolderScanPreview(
            totalFiles: max(total, readable.count),
            readableFiles: readable.count,
            skippedFiles: max(0, total - readable.count),
            estimatedChars: estChars
        )
    }

    public static func sha256File(at path: String) throws -> String {
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let data = try handle.read(upToCount: 65536) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256String(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public static func extract(at path: String) throws -> DocumentExtractionResult {
        let url = URL(fileURLWithPath: path)
        let ext = url.pathExtension.lowercased()

        if ext == "pdf" {
            return extractPDF(url: url)
        }
        if htmlExtensions.contains(ext) {
            let raw = try readTextFile(url: url)
            let stripped = stripHTML(raw)
            let cleaned = normalizeWhitespace(stripped)
            guard cleaned.count >= 8 else { return .skipped("Empty HTML") }
            return .text([ExtractedSection(locator: "", text: cleaned)], isMarkdown: false, isCode: false)
        }
        if richTextExtensions.contains(ext) {
            let text = try extractAttributedText(url: url)
            let cleaned = normalizeWhitespace(text)
            guard cleaned.count >= 8 else { return .skipped("Empty document") }
            return .text([ExtractedSection(locator: "", text: cleaned)], isMarkdown: false, isCode: false)
        }
        let raw = try readTextFile(url: url)
        let cleaned = normalizeWhitespace(raw)
        guard !cleaned.isEmpty else { return .skipped("Empty text file") }
        let isMD = markdownExtensions.contains(ext)
        let isCode = codeExtensions.contains(ext)
        return .text([ExtractedSection(locator: "", text: cleaned)], isMarkdown: isMD, isCode: isCode)
    }

    private static func extractPDF(url: URL) -> DocumentExtractionResult {
        guard let pdf = PDFDocument(url: url), pdf.pageCount > 0 else {
            return .skipped("Unreadable PDF")
        }
        var sections = [ExtractedSection]()
        var totalMeaningfulChars = 0
        for index in 0..<pdf.pageCount {
            guard let page = pdf.page(at: index), let raw = page.string else { continue }
            let cleaned = normalizeWhitespace(raw)
            let meaningful = cleaned.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0.value >= 0x4E00 }.count
            if meaningful >= 6 {
                totalMeaningfulChars += meaningful
                sections.append(ExtractedSection(locator: "p.\(index + 1)", text: cleaned))
            }
        }
        if totalMeaningfulChars < 20 || sections.isEmpty {
            return .ocrRequired
        }
        return .text(sections, isMarkdown: false, isCode: false)
    }

    private static func extractAttributedText(url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        let ext = url.pathExtension.lowercased()
        let docType: NSAttributedString.DocumentType?
        switch ext {
        case "docx": docType = .officeOpenXML
        case "doc": docType = .docFormat
        case "rtf": docType = .rtf
        case "odt": docType = .openDocument
        default: docType = nil
        }
        // Always pass an explicit DocumentType so AppKit never invokes the main-thread-only
        // WebKit HTML importer during background folder indexing.
        if let docType {
            let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: docType]
            if let attr = try? NSAttributedString(data: data, options: options, documentAttributes: nil) {
                return attr.string
            }
            return try NSAttributedString(url: url, options: options, documentAttributes: nil).string
        }
        throw RAGError.invalidConfiguration("Unsupported rich document extension: .\(ext)")
    }

    private static func readTextFile(url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        // Quick binary guard: reject files with NUL bytes in the first 4KB.
        let sample = data.prefix(4096)
        if sample.contains(0) {
            throw RAGError.invalidConfiguration("Binary file skipped")
        }
        if let s = String(data: data, encoding: .utf8) { return s }
        if let s = String(data: data, encoding: .utf16) { return s }
        if let s = String(data: data, encoding: .isoLatin1) { return s }
        throw RAGError.invalidConfiguration("Unsupported text encoding")
    }

    /// Reads each character a fixed number of times. A regular expression starts again at every `<`, which takes
    /// hours on a file full of them.
    public static func stripHTML(_ html: String) -> String {
        var text = ""
        var rest = html[...]
        var neverClosed = Set<String>()
        while let open = rest.utf8.firstIndex(of: UInt8(ascii: "<")),
            let close = rest[open...].utf8.firstIndex(of: UInt8(ascii: ">"))
        {
            text += rest[..<open]
            let name = rest[open...].dropFirst().prefix { $0.isLetter || $0.isNumber }.lowercased()
            rest = rest[rest.utf8.index(after: close)...]
            switch name {
            case "script", "style", "noscript":
                text += " "
                guard !neverClosed.contains(name) else { continue }
                if let end = endOfElement(name, in: rest) { rest = rest[end...] } else { neverClosed.insert(name) }
            case "br", "p", "div", "li", "tr", "h1", "h2", "h3", "h4", "h5", "h6": text += "\n"
            default: text += " "
            }
        }
        text += rest
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"),
        ]
        for (entity, replacement) in entities {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }
        return text
    }

    private static func endOfElement(_ name: String, in text: Substring) -> Substring.Index? {
        let tag = Array("</\(name)>".utf8)
        var from = text.startIndex
        while let open = text[from...].utf8.firstIndex(of: UInt8(ascii: "<")) {
            // Setting this bit makes an ASCII letter lowercase. `<`, `/` and `>` already have it.
            if text[open...].utf8.prefix(tag.count).elementsEqual(tag, by: { $0 | 0x20 == $1 }) {
                return text.utf8.index(open, offsetBy: tag.count)
            }
            from = text.utf8.index(after: open)
        }
        return nil
    }

    public static func normalizeWhitespace(_ text: String) -> String {
        let normalizedNewlines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = [String]()
        var emptyStreak = 0
        for rawLine in normalizedNewlines.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: CharacterSet.whitespaces)
            if trimmed.isEmpty {
                emptyStreak += 1
                if emptyStreak <= 1 && !lines.isEmpty { lines.append("") }
            } else {
                emptyStreak = 0
                lines.append(trimmed)
            }
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }
}
