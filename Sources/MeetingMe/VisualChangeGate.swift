import CoreGraphics
import CryptoKit
import Foundation
import Vision

enum ScreenWatchPhase: String, Codable, Equatable, Sendable {
    case off
    case watching
    case changing
    case settling
    case analyzing
    case cooldown
    case budgetCapped
    case pausedHidden
    case error

    func label(in lang: AppLanguage) -> String {
        switch self {
        case .off: return tr("关闭", en: "Off", fr: "Off", es: "Off", pt: "Off", in: lang)
        case .watching: return tr("观察中", en: "Watching", fr: "Observation", es: "Observando", pt: "Observando", in: lang)
        case .changing: return tr("画面变化", en: "Changing", fr: "Changement", es: "Cambiando", pt: "Mudando", in: lang)
        case .settling: return tr("稳定中", en: "Settling", fr: "Stabilisation", es: "Estabilizando", pt: "Estabilizando", in: lang)
        case .analyzing: return tr("分析中", en: "Analyzing", fr: "Analyse", es: "Analizando", pt: "Analisando", in: lang)
        case .cooldown: return tr("冷却中", en: "Cooldown", fr: "Pause", es: "En espera", pt: "Cooldown", in: lang)
        case .budgetCapped: return tr("配额上限", en: "Quota cap", fr: "Quota", es: "Límite cuota", pt: "Limite/min", in: lang)
        case .pausedHidden: return tr("隐藏暂停", en: "Paused (hidden)", fr: "En pause", es: "Pausado", pt: "Pausado", in: lang)
        case .error: return tr("错误", en: "Error", fr: "Erreur", es: "Error", pt: "Erro", in: lang)
        }
    }
}

struct ScreenInsight: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let headline: String
    let bullets: [String]
    let suggestedQuestion: String
    let searchQuery: String
    let profile: ScreenWatchProfile
    let lod: ImageDetail
    let model: String
    let createdAt: Date
    var researchQuery: String { ResearchQueryPolicy.visible(searchQuery.clean.isEmpty ? headline : searchQuery) }

    init(
        id: UUID = UUID(),
        headline: String,
        bullets: [String],
        suggestedQuestion: String = "",
        searchQuery: String = "",
        profile: ScreenWatchProfile = .presentation,
        lod: ImageDetail = .low,
        model: String = "",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.headline = headline
        self.bullets = bullets
        self.suggestedQuestion = suggestedQuestion
        self.searchQuery = searchQuery
        self.profile = profile
        self.lod = lod
        self.model = model
        self.createdAt = createdAt
    }
}

struct SlideKeyframe: Identifiable, Equatable, Sendable {
    let id: UUID
    let timestamp: Double
    let title: String
    let ocrSummary: String
    let insightHeadline: String
    let ocrHash: String

    init(
        id: UUID = UUID(),
        timestamp: Double,
        title: String,
        ocrSummary: String,
        insightHeadline: String = "",
        ocrHash: String = ""
    ) {
        self.id = id
        self.timestamp = timestamp
        self.title = title
        self.ocrSummary = ocrSummary
        self.insightHeadline = insightHeadline
        self.ocrHash = ocrHash
    }
}

struct VisualFrameFeatures: @unchecked Sendable {
    let ocrText: String
    let ocrTokens: Set<String>
    let ocrHash: String
    let lineCount: Int
    let meanConfidence: Float
    let isDenseTechnical: Bool
    let hasDirtyRects: Bool
    let featurePrint: VNFeaturePrintObservation?
    /// Lightweight pixel-change fallback fingerprint when Vision feature print is unavailable.
    let lumaGrid: [UInt8]

    func visualDistance(from other: VisualFrameFeatures) -> Double {
        if let a = featurePrint, let b = other.featurePrint {
            var distance: Float = 0
            if (try? a.computeDistance(&distance, to: b)) != nil, distance.isFinite {
                return Double(max(0, distance))
            }
        }
        guard lumaGrid.count == other.lumaGrid.count, !lumaGrid.isEmpty else { return 0 }
        var sum = 0.0
        for i in lumaGrid.indices {
            sum += abs(Double(lumaGrid[i]) - Double(other.lumaGrid[i])) / 255.0
        }
        return sum / Double(lumaGrid.count)
    }

    func ocrDelta(from other: VisualFrameFeatures) -> Double {
        OCRMetrics.jaccardDelta(previous: other.ocrTokens, current: ocrTokens)
    }
}

enum ScreenWatchDecision: Equatable, Sendable {
    case skip(reason: String)
    case analyze(lod: ImageDetail)
}

enum OCRMetrics {
    static func tokenize(_ text: String) -> Set<String> {
        let folded = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        var out = Set<String>()
        var current = ""
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "_" {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                out.insert(current)
                current.removeAll(keepingCapacity: true)
            }
        }
        if !current.isEmpty { out.insert(current) }
        return out
    }

    static func normalizedHash(_ tokens: Set<String>) -> String {
        guard !tokens.isEmpty else { return "" }
        let joined = tokens.sorted().joined(separator: " ")
        let digest = SHA256.hash(data: Data(joined.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static func jaccardDelta(previous: Set<String>, current: Set<String>) -> Double {
        if previous.isEmpty && current.isEmpty { return 0 }
        let unionCount = previous.union(current).count
        guard unionCount > 0 else { return 0 }
        let intersectionCount = previous.intersection(current).count
        return 1.0 - (Double(intersectionCount) / Double(unionCount))
    }

    static func isDenseTechnicalContent(text: String, lineCount: Int, meanConfidence: Float) -> Bool {
        if lineCount >= 18 { return true }
        if !text.isEmpty && meanConfidence > 0 && meanConfidence < 0.62 { return true }
        let lower = text.lowercased()
        let codeSignals = [
            "{", "}", "=>", "->", "::", "func ", "class ", "struct ", "def ",
            "import ", "return ", "select ", "from ", "where ", "const ", "let ",
            "async ", "await ", "kubectl", "docker", "http/",
        ]
        var score = 0
        for signal in codeSignals where lower.contains(signal) {
            score += 1
        }
        if score >= 3 { return true }
        if text.contains("{") && text.contains("}") && lineCount >= 4 { return true }
        if text.filter({ $0 == "|" || $0 == ";" }).count >= 6 { return true }
        return false
    }
}

enum VisionFeatureExtractor {
    static func extract(from cgImage: CGImage, hasDirtyRects: Bool = true) -> VisualFrameFeatures {
        let luma = sampleLumaGrid(from: cgImage, side: 16)
        let fpRequest = VNGenerateImageFeaturePrintRequest()
        let ocrRequest = VNRecognizeTextRequest()
        ocrRequest.recognitionLevel = .fast
        ocrRequest.usesLanguageCorrection = false
        ocrRequest.recognitionLanguages = ["en-US", "pt-BR", "es-ES", "fr-FR"]

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([fpRequest, ocrRequest])

        let fp = fpRequest.results?.first as? VNFeaturePrintObservation
        let observations = ocrRequest.results ?? []
        var lines = [String]()
        var confidenceSum: Float = 0
        var confidenceCount: Int = 0
        for obs in observations {
            guard let top = obs.topCandidates(1).first else { continue }
            let cleanLine = top.string.clean
            guard !cleanLine.isEmpty else { continue }
            lines.append(cleanLine)
            confidenceSum += top.confidence
            confidenceCount += 1
        }
        let fullText = lines.joined(separator: "\n")
        let tokens = OCRMetrics.tokenize(fullText)
        let meanConf = confidenceCount > 0 ? confidenceSum / Float(confidenceCount) : 1.0
        let hash = OCRMetrics.normalizedHash(tokens)
        let dense = OCRMetrics.isDenseTechnicalContent(
            text: fullText,
            lineCount: lines.count,
            meanConfidence: meanConf
        )
        return VisualFrameFeatures(
            ocrText: fullText,
            ocrTokens: tokens,
            ocrHash: hash,
            lineCount: lines.count,
            meanConfidence: meanConf,
            isDenseTechnical: dense,
            hasDirtyRects: hasDirtyRects,
            featurePrint: fp,
            lumaGrid: luma
        )
    }

    static func sampleLumaGrid(from image: CGImage, side: Int) -> [UInt8] {
        guard side > 0 else { return [] }
        let count = side * side
        var pixels = [UInt8](repeating: 0, count: count)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard
            let ctx = CGContext(
                data: &pixels,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
        else { return [] }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return pixels
    }
}

/// Pure, deterministic visual change gate with dwell-time stabilization, cooldown,
/// rolling 60-second quota governor, slide OCR deduplication, and adaptive LOD selection.
struct VisualChangeGate: Sendable {
    static let changeVisualThreshold = 0.28
    static let changeOCRThreshold = 0.22
    static let stableVisualThreshold = 0.14
    static let stableOCRThreshold = 0.08
    static let maxRecentHashes = 5
    /// Caps continuous motion/blinking-cursor resets so a pending change cannot starve forever
    /// (mirrors `MaxDirtyStreak` in `specs/tla/VisualChangeGate.tla`).
    static let maxMotionWaitSeconds: TimeInterval = 6.0

    private(set) var phase: ScreenWatchPhase = .watching
    private(set) var lastAnalyzed: VisualFrameFeatures?
    private(set) var previousFrame: VisualFrameFeatures?
    private var deferredFrame: VisualFrameFeatures?
    private(set) var pendingChange: VisualFrameFeatures?
    private(set) var pendingChangeAt: TimeInterval?
    private(set) var firstChangedAt: TimeInterval?
    private(set) var settleStartedAt: TimeInterval?
    private(set) var lastAnalysisAt: TimeInterval?
    private(set) var analysisTimestamps = [TimeInterval]()
    private(set) var recentOCRHashes = [String]()

    static func isDifferentSlide(_ features: VisualFrameFeatures, from other: VisualFrameFeatures) -> Bool {
        features.visualDistance(from: other) >= changeVisualThreshold
            || features.ocrDelta(from: other) >= changeOCRThreshold
    }

    mutating func reset(keepingBudget: Bool = false) {
        deferredFrame = nil
        phase = .watching
        lastAnalyzed = nil
        previousFrame = nil
        pendingChange = nil
        pendingChangeAt = nil
        firstChangedAt = nil
        settleStartedAt = nil
        if !keepingBudget {
            lastAnalysisAt = nil
            analysisTimestamps.removeAll()
        }
        recentOCRHashes.removeAll()
    }

    mutating func markPausedHidden() {
        deferredFrame = nil
        phase = .pausedHidden
        pendingChange = nil
        pendingChangeAt = nil
        firstChangedAt = nil
        settleStartedAt = nil
    }

    mutating func markResumed(now: TimeInterval? = nil, config: ScreenWatchConfig? = nil) {
        pendingChange = nil
        pendingChangeAt = nil
        firstChangedAt = nil
        settleStartedAt = nil
        if let now, let config {
            pruneBudget(now: now)
            if let last = lastAnalysisAt, now - last < Double(config.clampedCooldown) {
                phase = .cooldown
            } else if remainingBudget(now: now, config: config) == 0 {
                phase = .budgetCapped
            } else {
                phase = .watching
            }
        } else {
            phase = .watching
        }
    }

    mutating func markAnalyzing() {
        phase = .analyzing
    }

    mutating func completeAnalysis(
        features: VisualFrameFeatures,
        now: TimeInterval,
        succeeded: Bool
    ) {
        analysisTimestamps.append(now)
        lastAnalysisAt = now
        if succeeded {
            lastAnalyzed = features
            previousFrame = features
            if !features.ocrHash.isEmpty {
                recentOCRHashes.removeAll { $0 == features.ocrHash }
                recentOCRHashes.append(features.ocrHash)
                if recentOCRHashes.count > Self.maxRecentHashes {
                    recentOCRHashes.removeFirst(recentOCRHashes.count - Self.maxRecentHashes)
                }
            }
        }
        pendingChange = nil
        pendingChangeAt = nil
        firstChangedAt = nil
        settleStartedAt = nil
        phase = .cooldown
    }

    mutating func pruneBudget(now: TimeInterval) {
        analysisTimestamps.removeAll { now - $0 >= 60.0 }
    }

    func remainingBudget(now: TimeInterval, config: ScreenWatchConfig) -> Int {
        let used = analysisTimestamps.filter { now - $0 < 60.0 }.count
        return max(0, config.clampedBudgetPerMinute - used)
    }

    /// Advances settling/dwell/cooldown state when SCStream delivers no new dirty frames
    /// (for example after a 1-frame slide cut followed by complete compositor stillness).
    mutating func evaluateIdleHeartbeat(
        now: TimeInterval,
        isBusy: Bool,
        config: ScreenWatchConfig
    ) -> ScreenWatchDecision {
        pruneBudget(now: now)
        if isBusy {
            phase = .analyzing
            return .skip(reason: "busy")
        }
        // A single dirty frame can arrive while the previous slide is still being analyzed.
        // Compare it with the completed baseline, keeping cooldown and budget checks in one place.
        if let deferredFrame {
            let decision = evaluate(features: deferredFrame, now: now, isBusy: false, config: config)
            if lastAnalyzed == nil && (phase == .cooldown || phase == .budgetCapped) {
                self.deferredFrame = deferredFrame
            }
            return decision
        }
        guard let pending = pendingChange else {
            if let last = lastAnalysisAt, now - last < Double(config.clampedCooldown) {
                phase = .cooldown
            } else if remainingBudget(now: now, config: config) == 0 {
                phase = .budgetCapped
            } else {
                phase = .watching
            }
            return .skip(reason: "no_dirty_rects")
        }
        if settleStartedAt == nil {
            settleStartedAt = pendingChangeAt ?? now
        }
        if let started = settleStartedAt, now - started < config.clampedDwell {
            phase = .settling
            return .skip(reason: "settling_dwell")
        }
        if let last = lastAnalysisAt, now - last < Double(config.clampedCooldown) {
            phase = .cooldown
            return .skip(reason: "cooldown")
        }
        if remainingBudget(now: now, config: config) == 0 {
            phase = .budgetCapped
            return .skip(reason: "budget_capped")
        }
        let lod: ImageDetail = pending.isDenseTechnical ? .high : .low
        phase = .analyzing
        return .analyze(lod: lod)
    }

    mutating func evaluate(
        features: VisualFrameFeatures,
        now: TimeInterval,
        isBusy: Bool,
        config: ScreenWatchConfig
    ) -> ScreenWatchDecision {
        pruneBudget(now: now)

        if isBusy {
            if features.hasDirtyRects { deferredFrame = features }
            phase = .analyzing
            return .skip(reason: "busy")
        }

        // If compositor reported zero dirty rects after a baseline was analyzed:
        // settle any pending 1-frame slide cut instead of discarding it forever.
        if !features.hasDirtyRects && lastAnalyzed != nil {
            return evaluateIdleHeartbeat(now: now, isBusy: isBusy, config: config)
        }

        deferredFrame = nil
        let lod: ImageDetail = features.isDenseTechnical ? .high : .low

        // Initial baseline frame: enforce cooldown & budget even when previous attempts failed.
        guard let baseline = lastAnalyzed else {
            if previousFrame == nil {
                previousFrame = features
            }
            guard !features.ocrText.isEmpty || features.hasDirtyRects else {
                return .skip(reason: "empty_baseline")
            }
            if let last = lastAnalysisAt, now - last < Double(config.clampedCooldown) {
                phase = .cooldown
                return .skip(reason: "cooldown")
            }
            guard remainingBudget(now: now, config: config) > 0 else {
                phase = .budgetCapped
                return .skip(reason: "budget_capped")
            }
            phase = .analyzing
            return .analyze(lod: lod)
        }

        let changedFromBaseline = Self.isDifferentSlide(features, from: baseline)

        let prev = previousFrame ?? baseline
        let frameVisual = features.visualDistance(from: prev)
        let frameOCR = features.ocrDelta(from: prev)
        let isStableNow = frameVisual < Self.stableVisualThreshold && frameOCR < Self.stableOCRThreshold
        previousFrame = features

        if !changedFromBaseline {
            pendingChange = nil
            pendingChangeAt = nil
            firstChangedAt = nil
            settleStartedAt = nil
            if let last = lastAnalysisAt, now - last < Double(config.clampedCooldown) {
                phase = .cooldown
            } else if remainingBudget(now: now, config: config) == 0 {
                phase = .budgetCapped
            } else {
                phase = .watching
            }
            return .skip(reason: "unchanged")
        }

        // Duplicate flick-back suppression against last N analyzed slides.
        if !features.ocrHash.isEmpty && recentOCRHashes.contains(features.ocrHash) {
            pendingChange = nil
            pendingChangeAt = nil
            firstChangedAt = nil
            settleStartedAt = nil
            phase = .watching
            return .skip(reason: "duplicate_slide")
        }

        // Track latest changed frame so static stillness after a 1-frame cut still settles and analyzes.
        pendingChange = features
        if pendingChangeAt == nil {
            pendingChangeAt = now
        }
        if firstChangedAt == nil {
            firstChangedAt = now
        }

        // Motion/animation gate: wait for stabilization, bounded by `maxMotionWaitSeconds`
        // so blinking cursors or looping animations cannot starve analysis forever.
        let motionTimedOut = firstChangedAt.map { now - $0 >= Self.maxMotionWaitSeconds } ?? false
        if !isStableNow && !motionTimedOut {
            settleStartedAt = nil
            pendingChangeAt = now
            phase = .changing
            return .skip(reason: "motion_unstable")
        }

        if let started = settleStartedAt {
            if now - started < config.clampedDwell {
                phase = .settling
                return .skip(reason: "settling_dwell")
            }
        } else {
            settleStartedAt = now
            phase = .settling
            return .skip(reason: "settling_started")
        }

        // Respect cooldown after previous analysis.
        if let last = lastAnalysisAt, now - last < Double(config.clampedCooldown) {
            phase = .cooldown
            return .skip(reason: "cooldown")
        }

        // Respect rolling 60-second quota governor.
        if remainingBudget(now: now, config: config) == 0 {
            phase = .budgetCapped
            return .skip(reason: "budget_capped")
        }

        phase = .analyzing
        return .analyze(lod: lod)
    }
}

/// Explicit state machine mirroring `specs/tla/ScreenWatchLifecycle.tla`.
struct ScreenWatchLifecycleState: Equatable, Sendable {
    enum Effect: Equatable, Sendable {
        case none
        case startWatcher
        case stopWatcher
    }

    private(set) var recording = false
    private(set) var watchActive = false
    private(set) var overlayHidden = false
    private(set) var autoPause = true
    private(set) var pausedForHide = false

    var streaming: Bool { recording && watchActive && !pausedForHide }
    var phase: ScreenWatchPhase {
        guard watchActive else { return .off }
        return pausedForHide ? .pausedHidden : .watching
    }

    mutating func startRecording() -> Effect {
        guard !recording else { return .none }
        recording = true
        return streaming ? .startWatcher : .none
    }

    mutating func stopRecording() -> Effect {
        guard recording else { return .none }
        let wasStreaming = streaming
        recording = false
        watchActive = false
        pausedForHide = false
        return wasStreaming ? .stopWatcher : .none
    }

    mutating func enableWatch(overlayHidden: Bool, autoPause: Bool) -> Effect {
        self.overlayHidden = overlayHidden
        self.autoPause = autoPause
        guard recording else { return .none }
        watchActive = true
        if overlayHidden && autoPause {
            pausedForHide = true
            return .stopWatcher
        }
        pausedForHide = false
        return .startWatcher
    }

    mutating func disableWatch() -> Effect {
        let wasActive = watchActive
        watchActive = false
        pausedForHide = false
        return wasActive ? .stopWatcher : .none
    }

    mutating func setOverlayHidden(_ hidden: Bool) -> Effect {
        guard hidden != overlayHidden else { return .none }
        overlayHidden = hidden
        guard watchActive else { return .none }
        if hidden {
            guard autoPause, !pausedForHide else { return .none }
            pausedForHide = true
            return .stopWatcher
        } else {
            guard pausedForHide else { return .none }
            pausedForHide = false
            return recording ? .startWatcher : .none
        }
    }

    mutating func setAutoPauseWhenHidden(_ enabled: Bool) -> Effect {
        guard enabled != autoPause else { return .none }
        autoPause = enabled
        guard watchActive else { return .none }
        if enabled {
            guard overlayHidden, !pausedForHide else { return .none }
            pausedForHide = true
            return .stopWatcher
        } else {
            guard pausedForHide else { return .none }
            pausedForHide = false
            return recording ? .startWatcher : .none
        }
    }
}
