import Foundation
import NaturalLanguage

/// Stitches mid-sentence local ASR chunks into complete sentences before feeding local translators
/// (Apple Offline / Ollama), and splits multi-sentence streaming partials live so local translators
/// always receive only one sentence at a time with ultra-low preview latency.
struct TranslationSentenceStitcher {
    static let defaultMinSegmentChars = 20
    static let defaultSoftClauseLimit = 280

    private static let terminators: Set<Character> = [".", "!", "?", "。", "！", "？"]
    private static let clauseBreakers: Set<Character> = [",", "，", ";", "；"]
    private static let closingWrappers: Set<Character> = ["\"", "'", "”", "’", ")", "）", "]", "】", "»", "」", "』"]

    let softClauseLimit: Int
    private var hardMaxOpenChars: Int { softClauseLimit * 2 }

    init(softClauseLimit: Int = defaultSoftClauseLimit) {
        self.softClauseLimit = max(80, softClauseLimit)
    }

    /// Common English & French abbreviations that end with `.` but do not terminate a sentence.
    private static let nonTerminalAbbreviations: Set<String> = [
        // English
        "mr.", "mrs.", "ms.", "dr.", "prof.", "sr.", "jr.", "st.", "vs.",
        "e.g.", "i.e.", "fig.", "no.", "dept.", "inc.", "ltd.", "corp.", "approx.",
        // French
        "m.", "mme.", "mmes.", "mlle.", "mlles.", "mm.", "me.", "av.", "bd.",
        "cf.", "env.", "p.ex.", "c.-à-d.", "n°.",
    ]

    /// Incomplete sentence tail carried over from previously finalized ASR chunks.
    private(set) var openText = ""
    private(set) var openTime: Double?
    private(set) var openSpeaker = ""

    /// Tracks sentences already finalized during an active streaming (`partial == true`) ASR utterance.
    private var inPartialUtterance = false
    private var committedPartialCount = 0
    private var committedPartialChars = 0
    private var currentPartialTail = ""
    private var currentPartialTime: Double?
    private var currentPartialSpeaker = ""
    private var lastEmittedTime: Double = 0

    /// True only when an incomplete tail is waiting between ASR chunks (not while a partial is actively streaming).
    var hasOpenSentence: Bool { !inPartialUtterance && !openText.isEmpty }

    mutating func reset() {
        resetOpenCarry()
        resetPartialState()
        lastEmittedTime = 0
    }

    private mutating func resetOpenCarry() {
        openText = ""
        openTime = nil
        openSpeaker = ""
    }

    private mutating func resetPartialState() {
        inPartialUtterance = false
        committedPartialCount = 0
        committedPartialChars = 0
        currentPartialTail = ""
        currentPartialTime = nil
        currentPartialSpeaker = ""
    }

    private mutating func commitTime(preferred: Double) -> Double {
        let t = (lastEmittedTime == 0 || preferred > lastEmittedTime) ? preferred : lastEmittedTime + 0.001
        lastEmittedTime = t
        return t
    }

    private func previewTime(preferred: Double) -> Double {
        (lastEmittedTime == 0 || preferred > lastEmittedTime) ? preferred : lastEmittedTime + 0.001
    }

    private static func isCJKCharacter(_ ch: Character) -> Bool {
        ch.unicodeScalars.allSatisfy {
            (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value)
                || (0x3000...0x303F).contains($0.value) || (0xFF00...0xFFEF).contains($0.value)
        }
    }

    private static func sliceTail(_ text: String, afterApproximateChars chars: Int) -> String {
        guard chars > 0 else { return text.clean }
        if chars >= text.count { return "" }
        var idx = text.index(text.startIndex, offsetBy: chars)
        let startedMidWord = idx > text.startIndex && !text[text.index(before: idx)].isWhitespace
        if startedMidWord {
            while idx < text.endIndex, !text[idx].isWhitespace, !isCJKCharacter(text[idx]) {
                idx = text.index(after: idx)
            }
        }
        return String(text[idx...]).clean
    }

    static func join(_ lhs: String, _ rhs: String) -> String {
        let a = lhs.clean, b = rhs.clean
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        if let last = a.last, let first = b.first {
            let firstIsCJK = isCJKCharacter(first)
            let lastIsCJK = isCJKCharacter(last)
            let firstAttachesDirectly = ",.;:)]}»\"'’”".contains(first)
            let lastNeedsSpace = last.isLetter || last.isNumber || ",.;:!?)]}»\"'’”".contains(last)
            if !firstIsCJK && !lastIsCJK && lastNeedsSpace && !firstAttachesDirectly {
                return a + " " + b
            }
            if lastIsCJK && !firstIsCJK && (first.isLetter || first.isNumber) {
                return a + " " + b
            }
        }
        return a + b
    }

    private static func stripTrailingWrappers(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = s.last, closingWrappers.contains(last) {
            s.removeLast()
        }
        return s
    }

    private static func lastWordLowercased(_ text: String) -> String {
        let core = stripTrailingWrappers(text)
        guard let token = core.split(whereSeparator: { $0.isWhitespace }).last else { return "" }
        return token.trimmingCharacters(in: CharacterSet(charactersIn: "\"'([«“‘")).lowercased()
    }

    private static func endsWithEllipsis(_ text: String) -> Bool {
        let core = stripTrailingWrappers(text)
        return core.hasSuffix("...") || core.hasSuffix("……") || core.hasSuffix("…")
    }

    static func isCompleteSentence(_ text: String) -> Bool {
        let core = stripTrailingWrappers(text)
        guard let last = core.last, terminators.contains(last) else { return false }
        if endsWithEllipsis(core) { return false }
        let word = lastWordLowercased(core)
        if nonTerminalAbbreviations.contains(word) { return false }
        return true
    }

    private static func isClauseBreaker(in text: String, at index: String.Index) -> Bool {
        let ch = text[index]
        guard clauseBreakers.contains(ch) else { return false }
        // Do not split inside decimal/grouped numbers like "12,9%" or "1,000".
        if ch == ",", index > text.startIndex {
            let prev = text[text.index(before: index)]
            let nextIdx = text.index(after: index)
            if nextIdx < text.endIndex, prev.isNumber, text[nextIdx].isNumber {
                return false
            }
        }
        return true
    }

    /// Splits overlong run-on text (`>= softLimit` chars without a period) at a comma/semicolon
    /// (`,`, `，`, `;`, `；`), keeping the incomplete tail intact so it stitches with the next chunk.
    /// Uses an invariant prefix window `[minSegmentChars ..< softLimit]` (or the first breaker after
    /// `softLimit`) so cut points never shift as live partial text grows.
    static func splitLongClause(
        _ text: String,
        softLimit: Int = defaultSoftClauseLimit,
        minSegmentChars: Int = defaultMinSegmentChars
    ) -> [String] {
        let limit = max(minSegmentChars + 1, softLimit)
        var remaining = text.clean
        guard remaining.count >= limit else { return remaining.isEmpty ? [] : [remaining] }

        var parts = [String]()
        while remaining.count >= limit {
            let windowEnd = remaining.index(remaining.startIndex, offsetBy: limit)
            let minStart = remaining.index(remaining.startIndex, offsetBy: min(minSegmentChars, remaining.count))

            var splitIdx: String.Index?
            var cursor = windowEnd
            while cursor > minStart {
                cursor = remaining.index(before: cursor)
                if isClauseBreaker(in: remaining, at: cursor) {
                    splitIdx = cursor
                    break
                }
            }
            if splitIdx == nil {
                var forward = windowEnd
                while forward < remaining.endIndex {
                    if isClauseBreaker(in: remaining, at: forward) {
                        splitIdx = forward
                        break
                    }
                    forward = remaining.index(after: forward)
                }
            }

            guard let cut = splitIdx else { break }
            let afterCut = remaining.index(after: cut)
            let head = String(remaining[..<afterCut]).clean
            let tail = String(remaining[afterCut...]).clean
            if head.isEmpty || tail.isEmpty { break }
            parts.append(head)
            remaining = tail
        }
        if !remaining.isEmpty { parts.append(remaining) }
        return parts
    }

    /// Splits text into clean sentences using macOS `NLTokenizer(unit: .sentence)` while gluing back
    /// common EN/FR abbreviations, ellipses, non-terminal breaks, and very short segments (`< minSegmentChars`),
    /// then splitting any overlong unpunctuated clause (`>= softClauseLimit`) at `,` / `，` / `;` / `；`.
    static func splitSentences(
        _ text: String,
        minSegmentChars: Int = defaultMinSegmentChars,
        softClauseLimit: Int = defaultSoftClauseLimit
    ) -> [String] {
        let trimmed = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .clean
        guard !trimmed.isEmpty else { return [] }

        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = trimmed
        var raw = [String]()
        tokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { range, _ in
            let part = String(trimmed[range]).clean
            if !part.isEmpty { raw.append(part) }
            return true
        }
        if raw.isEmpty { return splitLongClause(trimmed, softLimit: softClauseLimit, minSegmentChars: minSegmentChars) }

        var merged = [String]()
        for seg in raw {
            guard let prev = merged.last else {
                merged.append(seg)
                continue
            }
            let prevWord = lastWordLowercased(prev)
            let startsLower = seg.first?.isLowercase == true
            let isNonTerminalEtc = (prevWord == "etc." && startsLower)
            let isTooShort = prev.count < minSegmentChars
            if !isCompleteSentence(prev) || isNonTerminalEtc || isTooShort {
                merged[merged.count - 1] = join(prev, seg)
            } else {
                merged.append(seg)
            }
        }
        var result = [String]()
        for seg in merged {
            if seg.count >= softClauseLimit {
                result.append(contentsOf: splitLongClause(seg, softLimit: softClauseLimit, minSegmentChars: minSegmentChars))
            } else {
                result.append(seg)
            }
        }
        return result
    }

    /// Consumes a live (`partial == true`) or finalized (`partial == false`) ASR line and returns
    /// one-sentence items ready for local translation. Completed sentences inside long streaming
    /// partials (e.g. Nemotron 25s / Qwen 12s / Apple Speech) are committed immediately as soon as
    /// the next sentence starts, so the live preview only ever translates the single current sentence.
    mutating func ingest(_ line: Line) -> [Line] {
        let incoming = line.text.clean
        guard !incoming.isEmpty else { return [] }

        if line.partial {
            inPartialUtterance = true
            let combined = openText.isEmpty ? incoming : Self.join(openText, incoming)
            let segments = Self.splitSentences(combined, softClauseLimit: softClauseLimit)
            guard !segments.isEmpty else { return [] }

            var output = [Line]()
            if segments.count > committedPartialCount {
                let trailingNonSpace = segments.last!.filter { !$0.isWhitespace }.count
                let commitLimit = trailingNonSpace >= 2
                    ? segments.count - 1
                    : max(committedPartialCount, segments.count - 2)
                if commitLimit > committedPartialCount {
                    for idx in committedPartialCount..<commitLimit {
                        let seg = segments[idx]
                        let pref = (idx == 0 ? (openTime ?? line.time) : line.time)
                        let t = commitTime(preferred: pref)
                        output.append(Line(time: t, speaker: line.speaker, text: seg, partial: false))
                        committedPartialChars += seg.count
                    }
                    committedPartialCount = commitLimit
                }
                let remaining = segments[committedPartialCount...].reduce("") { Self.join($0, $1) }
                if !remaining.isEmpty {
                    let pref = (committedPartialCount == 0 ? (openTime ?? line.time) : line.time)
                    currentPartialTail = remaining
                    currentPartialTime = pref
                    currentPartialSpeaker = line.speaker
                    let t = previewTime(preferred: pref)
                    output.append(Line(time: t, speaker: line.speaker, text: remaining, partial: true))
                }
            } else {
                let tail = Self.sliceTail(combined, afterApproximateChars: committedPartialChars)
                if !tail.isEmpty {
                    currentPartialTail = tail
                    currentPartialTime = line.time
                    currentPartialSpeaker = line.speaker
                    let t = previewTime(preferred: line.time)
                    output.append(Line(time: t, speaker: line.speaker, text: tail, partial: true))
                }
            }
            return output
        }

        let prevCommittedCount = committedPartialCount
        let prevCommittedChars = committedPartialChars
        let prevOpenTime = openTime
        resetPartialState()

        let combined = openText.isEmpty ? incoming : Self.join(openText, incoming)
        let segments = Self.splitSentences(combined, softClauseLimit: softClauseLimit)
        guard !segments.isEmpty else {
            resetOpenCarry()
            return []
        }

        let remaining: [String]
        if segments.count > prevCommittedCount {
            remaining = Array(segments[prevCommittedCount...])
        } else {
            let tail = Self.sliceTail(combined, afterApproximateChars: prevCommittedChars)
            remaining = tail.isEmpty ? [] : Self.splitSentences(tail, softClauseLimit: softClauseLimit)
        }
        guard !remaining.isEmpty else {
            resetOpenCarry()
            return []
        }

        var output = [Line]()
        for (offset, seg) in remaining.dropLast().enumerated() {
            let isFirstOverall = (prevCommittedCount == 0 && offset == 0)
            let pref = isFirstOverall ? (prevOpenTime ?? line.time) : line.time
            let t = commitTime(preferred: pref)
            output.append(Line(time: t, speaker: line.speaker, text: seg, partial: false))
        }
        if let last = remaining.last {
            let isFirstOverall = (prevCommittedCount == 0 && remaining.count == 1)
            let pref = isFirstOverall ? (prevOpenTime ?? line.time) : line.time
            let endsAtClauseBreaker = last.last.map { Self.clauseBreakers.contains($0) } == true
            if Self.isCompleteSentence(last)
                || (endsAtClauseBreaker && last.count >= softClauseLimit)
                || last.count >= hardMaxOpenChars
            {
                let t = commitTime(preferred: pref)
                output.append(Line(time: t, speaker: line.speaker, text: last, partial: false))
                resetOpenCarry()
            } else {
                openText = last
                openTime = previewTime(preferred: pref)
                openSpeaker = line.speaker
                output.append(Line(time: openTime ?? line.time, speaker: line.speaker, text: last, partial: true))
            }
        }
        return output
    }

    mutating func flush() -> Line? {
        if inPartialUtterance {
            let tail = currentPartialTail.clean
            let pref = currentPartialTime ?? openTime ?? 0
            let speaker = currentPartialSpeaker.isEmpty ? openSpeaker : currentPartialSpeaker
            resetOpenCarry()
            resetPartialState()
            guard !tail.isEmpty else { return nil }
            let t = commitTime(preferred: pref)
            return Line(time: t, speaker: speaker, text: tail, partial: false)
        }
        guard !openText.isEmpty else { return nil }
        let text = openText
        let pref = openTime ?? 0
        let speaker = openSpeaker
        resetOpenCarry()
        let t = commitTime(preferred: pref)
        return Line(time: t, speaker: speaker, text: text, partial: false)
    }
}

/// Each source has its own queue. Only the system source may open a live socket.
/// Keep final segments in order and coalesce superseded previews.
@MainActor final class Captions {
    typealias TranslateCall = (String, Settings) async throws -> String
    private let settings: Settings, output: Emit, notice: Notice
    private let local: TranslateCall, remote: TranslateCall
    private let allowOfflineFallback: Bool
    private let stitchSentences: Bool
    private let stitchFlushSeconds: Double
    private var stitcher: TranslationSentenceStitcher
    private var stitchFlushTask: Task<Void, Never>?
    private var lastPreviewTranslation: (source: String, text: String)?
    private var offline = false, liveFailed = false, closing = false
    private var queue = [Line](), preview: Line?, livePending = [Line]()
    private var worker: Task<Void, Never>?, socket: Task<Void, Never>?
    private var feed: AsyncStream<Frame>.Continuation?
    private var deadline: Date?, liveStart: Double?, now = 0.0, lastPreview = Date.distantPast
    private var liveReady = false
    private var lastLiveAudio = -Double.infinity
    private var lastVoiced = -Double.infinity
    private var accounts = [Int](), replay = [Frame](), attempt = UUID()
    init(
        _ settings: Settings, output: @escaping Emit, notice: @escaping Notice,
        local: @escaping TranslateCall = { try await Offline.shared.translate($0, $1) },
        remote: @escaping TranslateCall = Translate.remote,
        allowOfflineFallback: Bool = SystemCapabilities.supportsHeadlessAppleTranslation,
        stitchSentences: Bool = false,
        stitchFlushSeconds: Double = 3.5,
        stitchSoftClauseLimit: Int = TranslationSentenceStitcher.defaultSoftClauseLimit
    ) {
        self.settings = settings; self.output = output; self.notice = notice
        self.local = local; self.remote = remote
        self.allowOfflineFallback = allowOfflineFallback
        self.stitchSentences = stitchSentences
        self.stitchFlushSeconds = stitchFlushSeconds
        self.stitcher = TranslationSentenceStitcher(softClauseLimit: stitchSoftClauseLimit)
        offline = settings.translator == .apple
    }
    func start() {
        guard settings.translator == .live else { return }
        accounts = GoogleAuth.installed(settings.primaryAccount)
        connect()
    }
    private func connect() {
        guard !accounts.isEmpty else {
            fallback(tr("请导入 Google 服务账号 JSON", en: "Please import a Google service account JSON", fr: "Importe un fichier JSON de compte de service Google", es: "Importa un JSON de cuenta de servicio de Google", pt: "Importe o JSON de uma conta de serviço do Google", in: settings.resolvedLanguage))
            return
        }
        let slot = accounts.removeFirst(), token = UUID()
        attempt = token; liveReady = false
        let (stream, continuation) = AsyncStream<Frame>.makeStream(bufferingPolicy: .bufferingNewest(100))
        feed = continuation; deadline = Date().addingTimeInterval(7)
        replay.forEach { _ = continuation.yield($0) }
        let s = settings
        socket = Task { [weak self] in
            do {
                try await Sockets.live(
                    stream, s, slot,
                    {
                        guard self?.attempt == token else { return }
                        self?.liveReady = true
                        self?.deadline = self?.livePending.isEmpty == true ? nil : Date().addingTimeInterval(7)
                    }, { text, _, final in if self?.attempt == token { self?.liveResult(text, final) } })
            } catch {
                if self?.closing == false, self?.attempt == token { self?.retry(error.localizedDescription) }
            }
        }
    }
    private func retry(_ reason: String) {
        guard !offline else { return }
        guard let next = accounts.first else { fallback(reason); return }
        feed?.finish(); socket?.cancel()
        notice(tr("实时翻译切换到 Google 账号 ", en: "Live translation switched to Google account ", fr: "Traduction en direct basculée vers le compte Google ", es: "Traducción en vivo cambiada a la cuenta de Google ", pt: "Tradução ao vivo mudou para a conta do Google ", in: settings.resolvedLanguage) + String(next + 1) + " · " + reason)
        connect()
    }
    private func liveResult(_ text: String, _ final: Bool) {
        guard !offline else { return }
        let time = liveStart ?? livePending.first?.time ?? now
        liveStart = final ? nil : time
        deadline = nil; lastLiveAudio = now
        livePending.removeAll(); replay.removeAll()
        output(text, time, final)
    }
    func audio(_ frame: Frame) {
        now = frame.end
        if feed != nil {
            if frame.data.level > 0.002 {
                lastVoiced = frame.end
                if liveReady && deadline == nil { deadline = Date().addingTimeInterval(9) }
            }
            replay.append(frame)
            while replay.count > 75 { replay.removeFirst() }
            feed?.yield(frame)
        }
    }
    func tick() {
        if let deadline, Date() >= deadline {
            retry(
                liveReady
                    ? tr("Google Live 未返回译文", en: "Google Live returned no translation", fr: "Google Live n'a renvoyé aucune traduction", es: "Google Live no devolvió traducción", pt: "O Google Live não retornou uma tradução", in: settings.resolvedLanguage)
                    : tr("Google Live 连接超时", en: "Google Live connection timed out", fr: "Délai de connexion Google Live dépassé", es: "Tiempo de conexión agotado con Google Live", pt: "Tempo esgotado ao conectar ao Google Live", in: settings.resolvedLanguage))
        }
    }
    private func fallback(_ reason: String) {
        guard !offline, !liveFailed else { return }
        deadline = nil; feed?.finish(); feed = nil; socket?.cancel()
        guard allowOfflineFallback else {
            liveFailed = true
            livePending.removeAll()
            notice(tr("实时翻译不可用 · ", en: "Live translation unavailable · ", fr: "Traduction en direct indisponible · ", es: "Traducción en vivo no disponible · ", pt: "Tradução ao vivo indisponível · ", in: settings.resolvedLanguage) + reason)
            return
        }
        offline = true
        lastPreviewTranslation = nil
        notice(tr("已切换至 Apple 离线翻译 · ", en: "Switched to Apple offline translation · ", fr: "Basculé vers la traduction hors ligne Apple · ", es: "Cambiado a traducción sin conexión de Apple · ", pt: "Mudou para a tradução offline da Apple · ", in: settings.resolvedLanguage) + reason)
        queue += livePending; livePending.removeAll(); pump()
    }
    private func scheduleStitchFlush() {
        stitchFlushTask?.cancel()
        stitchFlushTask = nil
        guard stitchSentences, stitcher.hasOpenSentence, !closing else { return }
        let wait = stitchFlushSeconds
        stitchFlushTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self, !self.closing else { return }
            self.flushStitchedSentence()
        }
    }
    private func flushStitchedSentence() {
        stitchFlushTask?.cancel()
        stitchFlushTask = nil
        guard let flushed = stitcher.flush() else { return }
        preview = nil
        queue.append(flushed)
        pump()
    }
    func accept(_ line: Line) {
        guard settings.translator != .off else { return }
        if settings.translator == .live && !offline {
            if line.partial { preview = line } else { preview = nil }
            guard !liveFailed else { return }
            // A final ASR result can arrive well after its live caption.
            // Do not trigger failover just because the speaker stopped.
            if line.time <= lastLiveAudio && lastVoiced <= lastLiveAudio { return }
            if !line.partial { livePending.append(line) }
            if deadline == nil { deadline = Date().addingTimeInterval(7) }
            return
        }
        if stitchSentences {
            stitchFlushTask?.cancel()
            stitchFlushTask = nil
            let items = stitcher.ingest(line)
            for item in items {
                if item.partial {
                    preview = item
                } else {
                    preview = nil
                    queue.append(item)
                }
            }
            if stitcher.hasOpenSentence { scheduleStitchFlush() }
            pump()
            return
        }
        if line.partial { preview = line } else { preview = nil }
        if !line.partial { queue.append(line) }
        pump()
    }
    private func pump() {
        guard worker == nil else { return }
        worker = Task {
            defer { worker = nil }
            while !Task.isCancelled {
                let item: Line
                if !queue.isEmpty {
                    item = queue.removeFirst()
                } else if let next = preview, !closing {
                    if stitchSentences, lastPreviewTranslation?.source == next.text {
                        preview = nil
                        continue
                    }
                    let delay = 0.75 + lastPreview.timeIntervalSinceNow
                    if delay > 0 { try? await Task.sleep(for: .seconds(delay)); continue }
                    item = next; preview = nil; lastPreview = Date()
                } else {
                    break
                }
                if stitchSentences, !item.partial, let cached = lastPreviewTranslation, cached.source == item.text {
                    lastPreviewTranslation = nil
                    if !Task.isCancelled { output(cached.text, item.time, true) }
                    continue
                }
                do {
                    let text: String
                    if offline {
                        text = try await local(item.text, settings)
                    } else {
                        do { text = try await remote(item.text, settings) } catch {
                            guard !Task.isCancelled else { return }
                            guard allowOfflineFallback else { throw error }
                            fallback(error.localizedDescription)
                            text = try await local(item.text, settings)
                        }
                    }
                    if !Task.isCancelled && (!item.partial || queue.isEmpty) {
                        if stitchSentences {
                            lastPreviewTranslation = item.partial ? (item.text, text) : nil
                        }
                        output(text, item.time, !item.partial)
                    }
                } catch { if !Task.isCancelled { notice(tr("翻译不可用 · ", en: "Translation unavailable · ", fr: "Traduction indisponible · ", es: "Traducción no disponible · ", pt: "Tradução indisponível · ", in: settings.resolvedLanguage) + error.localizedDescription) } }
            }
        }
    }
    func finish() async {
        closing = true; feed?.finish()
        stitchFlushTask?.cancel(); stitchFlushTask = nil
        if stitchSentences, let flushed = stitcher.flush() {
            preview = nil
            queue.append(flushed)
            pump()
        }
        await socket?.value
        if !livePending.isEmpty && allowOfflineFallback { fallback(tr("补译剩余转录", en: "Finishing remaining translations", fr: "Finalisation des traductions restantes", es: "Completando traducciones restantes", pt: "Finalizando as traduções restantes", in: settings.resolvedLanguage)) }
        await worker?.value
    }
    func cancel() {
        closing = true; attempt = UUID(); deadline = nil
        stitchFlushTask?.cancel(); stitchFlushTask = nil; stitcher.reset(); lastPreviewTranslation = nil
        queue.removeAll(); preview = nil; livePending.removeAll(); replay.removeAll()
        feed?.finish(); feed = nil; socket?.cancel(); worker?.cancel()
    }
}
