import AppKit
import Carbon.HIToolbox
import Foundation
import SwiftUI
import XCTest

@testable import MeetingMe

final class PresentationStealthTests: XCTestCase {
    // MARK: - R1: Localization & Presentation Actions

    func testPortugueseSystemResolutionAndDefaults() throws {
        XCTAssertEqual(AppLanguage.resolveSystem(preferredLanguages: ["pt-BR", "en-US"]), .ptBR)
        XCTAssertEqual(AppLanguage.resolveSystem(preferredLanguages: ["pt-PT"]), .ptBR)
        XCTAssertEqual(AppLanguage.ptBR.localeIdentifier, "pt-BR")
        XCTAssertEqual(AppLanguage.ptBR.nativeName, "Português (Brasil)")
        XCTAssertTrue(L10n.isSwitchMessage("Trocado para tradução offline"))
        XCTAssertTrue(L10n.isSwitchMessage("Alternado para Apple Speech"))
        XCTAssertTrue(L10n.isSwitchMessage("Mudou para Gemini"))

        let m = Meeting(title: "Arquitetura", context: "Apresentação técnica")
        let lines = [Line(time: 15, speaker: Mode.both.speaker(.system, in: .ptBR), text: "Estamos usando Raft para consenso.")]
        var s = Settings()
        s.uiLanguage = .ptBR

        for action in [Action.explainConcept, .webResearch, .explainSlide] {
            let prompt = try Prompt(action, settings: s, meeting: m, lines: lines, history: [], question: "")
            XCTAssertTrue(prompt.system.contains("Português (Brasil)"), action.rawValue)
            XCTAssertTrue(prompt.user.contains("Português (Brasil)"), action.rawValue)
            XCTAssertFalse(prompt.user.contains(ReplyLanguages.token), action.rawValue)
            let data = try JSONSerialization.jsonObject(with: Data(prompt.user.utf8)) as? [String: Any]
            XCTAssertNotNil(data?["transcricao_completa"] as? [String], action.rawValue)
            for lang in [AppLanguage.zh, .en, .fr, .es, .ptBR] {
                XCTAssertFalse(action.title(in: lang).isEmpty)
                XCTAssertFalse(action.instruction(in: lang).isEmpty)
            }
        }

        s.uiLanguage = .en
        let enPrompt = try Prompt(.explainConcept, settings: s, meeting: m, lines: lines, history: [], question: "")
        XCTAssertTrue(enPrompt.system.lowercased().contains("english"))
        XCTAssertTrue(enPrompt.user.contains("Explain Concept"))
    }

    func testSettingsDecodesFromEmptyLegacyJSONAndLegacyIcons() throws {
        let decoded = try Settings.decode(Data("{}".utf8))
        XCTAssertTrue(decoded.zeroFocus)
        XCTAssertTrue(decoded.hideDockIcon)
        XCTAssertFalse(decoded.autoCheckUpdates)
        XCTAssertFalse(decoded.conceptWatch.enabled)
        XCTAssertEqual(decoded.conceptWatch.cooldownSeconds, 25)
        XCTAssertEqual(decoded.conceptWatch.minNewChars, 80)
        XCTAssertEqual(decoded.conceptWatch.maxCards, 5)
        XCTAssertFalse(decoded.remoteCompanionEnabled)
        XCTAssertFalse(decoded.remoteCompanionBindLAN)
        XCTAssertEqual(decoded.remoteCompanionPort, 17890)

        let legacyPayload = #"{"stealthIcon":"活动监视器","normalIcon":"访达"}"#
        let legacyDecoded = try Settings.decode(Data(legacyPayload.utf8))
        XCTAssertEqual(legacyDecoded.stealthIcon, .activity)
        XCTAssertEqual(legacyDecoded.normalIcon, .finder)
        XCTAssertEqual(legacyDecoded.stealthIcon.title(in: .ptBR), "Launch")
        XCTAssertEqual(legacyDecoded.normalIcon.title(in: .ptBR), "Launch")
    }

    @MainActor func testUpdaterTargetsForkAndV230() {
        XCTAssertEqual(AppUpdater.repo, "mneves75/Meeting-Me")
        XCTAssertEqual(AppUpdater.compareVersions("2.3.0", "2.2.1"), .orderedDescending)
    }

    // MARK: - R2: Zero-Focus NSPanel & Shortcut Non-Collision

    @MainActor func testFloatingPanelZeroFocusAndFirstMouse() {
        let panel = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 180),
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.allowsKeyFocus = false
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)

        panel.allowsKeyFocus = true
        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)

        let host = FirstMouseHostingView(rootView: Text("Test"))
        XCTAssertTrue(host.acceptsFirstMouse(for: nil))
    }

    func testZeroFocusShortcutDoesNotCollideWithActions() {
        let s = Settings()
        let zeroFocusKey = Shortcut.binding(6, s)
        XCTAssertTrue(zeroFocusKey.enabled)
        XCTAssertEqual(zeroFocusKey.key, kVK_ANSI_F)
        XCTAssertNil(Shortcut.duplicate(zeroFocusKey, for: 6, in: s))

        let slideIndex = Shortcut.actions.firstIndex(of: .explainSlide)
        XCTAssertNotNil(slideIndex)
        if let idx = slideIndex {
            let slideKey = Shortcut.binding(10 + idx, s)
            XCTAssertTrue(slideKey.enabled)
            XCTAssertNil(Shortcut.duplicate(slideKey, for: 10 + idx, in: s))
        }
    }

    // MARK: - R3: Proactive Concept Watch Gate

    func testConceptWatchGateThresholdsParsingDedupDismissAndEviction() {
        var gate = ConceptWatchGate()
        let config = ConceptWatchConfig(enabled: true, cooldownSeconds: 25, minNewChars: 40, maxCards: 2)
        let longText = "Estamos discutindo consistência eventual usando CRDTs em bancos distribuídos."

        var disabled = config
        disabled.enabled = false
        XCTAssertFalse(gate.shouldEvaluate(newText: longText, now: 100, isBusy: false, config: disabled))
        XCTAssertFalse(gate.shouldEvaluate(newText: longText, now: 100, isBusy: true, config: config))
        XCTAssertFalse(gate.shouldEvaluate(newText: "curto", now: 100, isBusy: false, config: config))
        XCTAssertTrue(gate.shouldEvaluate(newText: longText, now: 100, isBusy: false, config: config))

        gate.markEvaluated(at: 100)
        XCTAssertFalse(gate.shouldEvaluate(newText: longText, now: 120, isBusy: false, config: config))
        XCTAssertTrue(gate.shouldEvaluate(newText: longText, now: 125, isBusy: false, config: config))

        // Raw JSON and fenced JSON parsing
        let raw = #"{"shouldSurface":true,"term":"Atenção","summary":"Mecanismo de ponderação contextual.","whyItMatters":"Base dos transformers.","searchQuery":"attention mechanism transformer"}"#
        let parsedRaw = ConceptWatchGate.parseCandidate(from: raw)
        XCTAssertNotNil(parsedRaw)
        XCTAssertEqual(parsedRaw?.term, "Atenção")

        let fenced = """
            ```json
            {"shouldSurface": true, "term": "CRDT", "summary": "Estrutura de dados replicada sem conflitos.", "whyItMatters": "Sync offline.", "searchQuery": "CRDT distributed systems"}
            ```
            """
        XCTAssertEqual(ConceptWatchGate.parseCandidate(from: fenced)?.term, "CRDT")

        // Rejected payloads
        XCTAssertNil(ConceptWatchGate.parseCandidate(from: #"{"shouldSurface":false,"term":"X","summary":"Y"}"#))
        XCTAssertNil(ConceptWatchGate.parseCandidate(from: #"{"shouldSurface":true,"term":"","summary":"Y"}"#))
        XCTAssertNil(ConceptWatchGate.parseCandidate(from: #"{"shouldSurface":true,"term":"X","summary":"   "}"#))
        XCTAssertNil(ConceptWatchGate.parseCandidate(from: "not json at all {{{"))

        // Deduplication (case + diacritics)
        let first = gate.accept(parsedRaw!, model: "test", now: 130, config: config)
        XCTAssertNotNil(first)
        let dup = ConceptCandidate(shouldSurface: true, term: "atencao", summary: "Dup summary")
        XCTAssertNil(gate.accept(dup, model: "test", now: 160, config: config))

        // Dismiss prevents re-surface
        gate.dismiss(id: first!.id)
        XCTAssertTrue(gate.cards.isEmpty)
        XCTAssertNil(gate.accept(parsedRaw!, model: "test", now: 200, config: config))

        // Max card eviction drops oldest
        let c1 = gate.accept(ConceptCandidate(shouldSurface: true, term: "Term1", summary: "S1"), model: "m", now: 210, config: config)
        let c2 = gate.accept(ConceptCandidate(shouldSurface: true, term: "Term2", summary: "S2"), model: "m", now: 240, config: config)
        let c3 = gate.accept(ConceptCandidate(shouldSurface: true, term: "Term3", summary: "S3"), model: "m", now: 270, config: config)
        XCTAssertNotNil(c1); XCTAssertNotNil(c2); XCTAssertNotNil(c3)
        XCTAssertEqual(gate.cards.map(\.term), ["Term3", "Term2"])

        // Direct accept() applies same length caps as parseCandidate()
        let longTerm = String(repeating: "A", count: 120)
        let longSummary = String(repeating: "B", count: 350)
        let capped = gate.accept(
            ConceptCandidate(shouldSurface: true, term: longTerm, summary: longSummary),
            model: "m", now: 310, config: config
        )
        XCTAssertEqual(capped?.term.count, 80)
        XCTAssertEqual(capped?.summary.count, 280)
    }
}
