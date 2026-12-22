import Foundation

public struct ChunkDraft: Equatable, Sendable {
    public var sourceKind: ChunkSourceKind
    public var sourceId: String
    public var sourceName: String
    public var locator: String
    public var chunkIndex: Int
    public var text: String
    public var timestamp: Date?

    public init(
        sourceKind: ChunkSourceKind,
        sourceId: String,
        sourceName: String,
        locator: String,
        chunkIndex: Int,
        text: String,
        timestamp: Date? = nil
    ) {
        self.sourceKind = sourceKind
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.locator = locator
        self.chunkIndex = chunkIndex
        self.text = text
        self.timestamp = timestamp
    }
}

public enum TextChunker {
    public static let defaultTargetChars = 1400
    public static let defaultMaxChars = 2050
    public static let defaultOverlapChars = 200

    public static func chunkDocument(
        sourceId: String,
        sourceName: String,
        sections: [ExtractedSection],
        isMarkdown: Bool,
        isCode: Bool,
        targetChars: Int = defaultTargetChars,
        maxChars: Int = defaultMaxChars,
        overlapChars: Int = defaultOverlapChars
    ) -> [ChunkDraft] {
        var drafts = [ChunkDraft]()
        var idx = 0

        if isMarkdown {
            let allText = sections.map(\.text).joined(separator: "\n\n")
            let mdSections = splitMarkdownByHeadings(allText)
            for sec in mdSections {
                let pieces = splitTextWindowed(
                    sec.text,
                    targetChars: targetChars,
                    maxChars: maxChars,
                    overlapChars: overlapChars
                )
                for piece in pieces {
                    let body = sec.locator.isEmpty ? piece : "\(sec.locator)\n\(piece)"
                    drafts.append(ChunkDraft(
                        sourceKind: .document,
                        sourceId: sourceId,
                        sourceName: sourceName,
                        locator: sec.locator,
                        chunkIndex: idx,
                        text: body
                    ))
                    idx += 1
                }
            }
            return drafts
        }

        if isCode {
            let allText = sections.map(\.text).joined(separator: "\n")
            let codePieces = splitCodeByLines(allText, targetChars: targetChars, maxChars: maxChars, overlapLines: 4)
            for piece in codePieces {
                drafts.append(ChunkDraft(
                    sourceKind: .document,
                    sourceId: sourceId,
                    sourceName: sourceName,
                    locator: piece.locator,
                    chunkIndex: idx,
                    text: piece.text
                ))
                idx += 1
            }
            return drafts
        }

        for section in sections {
            let pieces = splitTextWindowed(
                section.text,
                targetChars: targetChars,
                maxChars: maxChars,
                overlapChars: overlapChars
            )
            for piece in pieces {
                drafts.append(ChunkDraft(
                    sourceKind: .document,
                    sourceId: sourceId,
                    sourceName: sourceName,
                    locator: section.locator,
                    chunkIndex: idx,
                    text: piece
                ))
                idx += 1
            }
        }
        return drafts
    }

    /// Exchange-based meeting transcript chunker: groups consecutive speaker turns into
    /// coherent exchanges without splitting a question from its immediate answer.
    public static func chunkMeeting(
        _ meeting: MeetingDocumentInput,
        targetChars: Int = 1500,
        maxChars: Int = 2200
    ) -> [ChunkDraft] {
        var drafts = [ChunkDraft]()
        var idx = 0

        if let summary = meeting.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            let sections = splitMarkdownByHeadings(summary)
            for sec in sections {
                let pieces = splitTextWindowed(sec.text, targetChars: max(900, targetChars), maxChars: max(1400, maxChars), overlapChars: 160)
                for piece in pieces {
                    let locator = sec.locator.isEmpty ? "Summary" : "Summary · \(sec.locator)"
                    drafts.append(ChunkDraft(
                        sourceKind: .meetingSummary,
                        sourceId: meeting.id,
                        sourceName: meeting.title,
                        locator: locator,
                        chunkIndex: idx,
                        text: "\(meeting.title) — \(locator)\n\(piece)",
                        timestamp: meeting.date
                    ))
                    idx += 1
                }
            }
        }

        let lines = meeting.transcript
            .map { MeetingTranscriptEntry(time: $0.time, speaker: $0.speaker, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.text.isEmpty }
            .sorted { $0.time < $1.time }

        guard !lines.isEmpty else { return drafts }

        func formattedLine(_ entry: MeetingTranscriptEntry) -> String {
            "[\(formatClock(entry.time))] \(entry.speaker): \(entry.text)"
        }

        func isQuestion(_ text: String) -> Bool {
            text.hasSuffix("?") || text.hasSuffix("？")
        }

        var buffer = [MeetingTranscriptEntry]()
        var bufferChars = 0

        func flush(next: MeetingTranscriptEntry?) {
            guard !buffer.isEmpty else { return }
            let startClock = formatClock(buffer.first!.time)
            let endClock = formatClock(buffer.last!.time)
            let locator = startClock == endClock ? startClock : "\(startClock)–\(endClock)"
            let body = buffer.map(formattedLine).joined(separator: "\n")
            drafts.append(ChunkDraft(
                sourceKind: .meetingTranscript,
                sourceId: meeting.id,
                sourceName: meeting.title,
                locator: locator,
                chunkIndex: idx,
                text: body,
                timestamp: meeting.date
            ))
            idx += 1

            if let last = buffer.last, let next {
                let lastLen = formattedLine(last).count
                let carryQuestion = isQuestion(last.text) && next.speaker != last.speaker && lastLen < maxChars
                let carryShort = lastLen <= 120
                if carryQuestion || carryShort {
                    buffer = [last]
                    bufferChars = lastLen
                    return
                }
            }
            buffer.removeAll(keepingCapacity: true)
            bufferChars = 0
        }

        for entry in lines {
            let lineLen = formattedLine(entry).count + 1
            if !buffer.isEmpty && bufferChars + lineLen > targetChars {
                let last = buffer.last!
                let answersQuestion = isQuestion(last.text) && entry.speaker != last.speaker && (bufferChars + lineLen <= maxChars)
                let onlyCarry = buffer.count == 1 && !drafts.isEmpty && drafts.last?.sourceKind == .meetingTranscript
                if !answersQuestion && !(onlyCarry && bufferChars + lineLen <= maxChars) {
                    flush(next: entry)
                }
            }
            buffer.append(entry)
            bufferChars += lineLen
            if buffer.count == 1 && bufferChars > maxChars {
                flush(next: nil)
            }
        }
        if !buffer.isEmpty {
            // Avoid emitting a duplicate tail that contains only the carried overlap line.
            if !(buffer.count == 1 && drafts.last?.sourceKind == .meetingTranscript && drafts.last?.text.hasSuffix(formattedLine(buffer[0])) == true) {
                flush(next: nil)
            }
        }

        return drafts
    }

    public static func splitMarkdownByHeadings(_ markdown: String) -> [ExtractedSection] {
        let lines = markdown.components(separatedBy: "\n")
        var sections = [ExtractedSection]()
        var currentHeading = ""
        var currentBody = [String]()
        var inCodeFence = false

        func flush() {
            let joined = currentBody.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                sections.append(ExtractedSection(locator: currentHeading, text: joined))
            }
            currentBody.removeAll(keepingCapacity: true)
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCodeFence.toggle()
                currentBody.append(line)
                continue
            }
            if !inCodeFence && trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" })
                if hashes.count >= 1 && hashes.count <= 6 {
                    let rest = trimmed.dropFirst(hashes.count).trimmingCharacters(in: .whitespaces)
                    if !rest.isEmpty {
                        flush()
                        currentHeading = String(rest.prefix(80))
                        continue
                    }
                }
            }
            currentBody.append(line)
        }
        flush()
        if sections.isEmpty {
            let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return [ExtractedSection(locator: "", text: trimmed)]
            }
        }
        return sections
    }

    public static func splitTextWindowed(
        _ text: String,
        targetChars: Int = defaultTargetChars,
        maxChars: Int = defaultMaxChars,
        overlapChars: Int = defaultOverlapChars
    ) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.count <= maxChars { return [trimmed] }

        let paragraphs = trimmed.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // Expand any oversized paragraph into sentence/line pieces first.
        var units = [String]()
        for para in paragraphs {
            if para.count <= maxChars {
                units.append(para)
            } else {
                units.append(contentsOf: splitOversizedParagraph(para, maxChars: targetChars))
            }
        }

        var chunks = [String]()
        var current = ""

        for unit in units {
            if current.isEmpty {
                current = unit
                continue
            }
            if current.count + 2 + unit.count <= targetChars {
                current += "\n\n" + unit
            } else if current.count + 2 + unit.count <= maxChars && current.count < targetChars / 2 {
                current += "\n\n" + unit
            } else {
                chunks.append(current)
                let overlap = overlapTail(of: current, maxChars: overlapChars)
                if !overlap.isEmpty && overlap.count + 1 + unit.count <= maxChars {
                    current = overlap + "\n" + unit
                } else {
                    current = unit
                }
            }
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            chunks.append(current)
        }
        return chunks
    }

    /// Cuts at the first sentence end in the second half of each piece, or else between words. Only a single word
    /// longer than half a piece is ever cut.
    private static func splitOversizedParagraph(_ para: String, maxChars: Int) -> [String] {
        let sentenceBoundaries: Set<Character> = [".", "!", "?", "。", "！", "？", ";", "；", "\n"]
        let size = max(1, maxChars)
        var units = [String]()
        var rest = para[...]
        while let limit = rest.index(rest.startIndex, offsetBy: size, limitedBy: rest.endIndex), limit < rest.endIndex {
            let half = rest[rest.index(rest.startIndex, offsetBy: max(1, size / 2))..<limit]
            let cut =
                half.firstIndex(where: sentenceBoundaries.contains).map(rest.index(after:))
                ?? half.lastIndex(where: \.isWhitespace) ?? limit
            units.append(String(rest[..<cut]))
            rest = rest[cut...]
        }
        return (units + [String(rest)]).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static func overlapTail(of text: String, maxChars: Int) -> String {
        guard maxChars > 0, text.count > maxChars else { return "" }
        let suffix = String(text.suffix(maxChars))
        if let newline = suffix.firstIndex(of: "\n") {
            let after = suffix[suffix.index(after: newline)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if after.count >= 20 { return after }
        }
        if let space = suffix.firstIndex(of: " ") {
            let after = suffix[suffix.index(after: space)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if after.count >= 20 { return after }
        }
        return suffix.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func splitCodeByLines(
        _ code: String,
        targetChars: Int,
        maxChars: Int,
        overlapLines: Int
    ) -> [ExtractedSection] {
        // A minified file can be one line of any length.
        let numbered = code.components(separatedBy: "\n").enumerated().flatMap { index, line in
            (line.count > maxChars ? splitOversizedParagraph(line, maxChars: maxChars) : [line]).map { (index + 1, $0) }
        }
        let numbers = numbered.map(\.0), lines = numbered.map(\.1)
        var sections = [ExtractedSection]()
        var startIdx = 0
        while startIdx < lines.count {
            var endIdx = startIdx
            var chars = 0
            while endIdx < lines.count {
                let lineLen = lines[endIdx].count + 1
                if endIdx > startIdx && chars + lineLen > targetChars {
                    if chars + lineLen > maxChars || lines[endIdx].trimmingCharacters(in: .whitespaces).isEmpty {
                        break
                    }
                }
                chars += lineLen
                endIdx += 1
                if chars >= maxChars { break }
            }
            if endIdx == startIdx { endIdx += 1 }
            let slice = lines[startIdx..<endIdx].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !slice.isEmpty {
                sections.append(ExtractedSection(locator: "L\(numbers[startIdx])–L\(numbers[endIdx - 1])", text: slice))
            }
            if endIdx >= lines.count { break }
            startIdx = max(startIdx + 1, endIdx - overlapLines)
        }
        return sections
    }

    private static func formatClock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}
