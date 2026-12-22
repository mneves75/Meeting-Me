import Foundation

/// What a paired browser can see and do.
extension Session {
    /// Runs a request from the browser. The reason for a refusal is shown there.
    func perform(_ command: CompanionCommand) -> CompanionDispatchResult {
        switch command {
        case .ask(let payload):
            return askFromCompanion(
                .chat, question: payload.question, web: payload.webSearch == true, rag: payload.ragSearch == true)
        case .action(let action): return perform(action)
        case .dismissConcept(let id): dismissConcept(id)
        case .dismissScreenInsight: dismissScreenInsight()
        }
        return .accepted
    }

    private func perform(_ action: CompanionAction) -> CompanionDispatchResult {
        switch action {
        case .explainConcept: return askFromCompanion(.explainConcept)
        case .webResearch: return askFromCompanion(.webResearch)
        case .explainSlide: return askFromCompanion(.explainSlide)
        case .recap: return askFromCompanion(.recap)
        case .summary: return askFromCompanion(.summary)
        case .toggleWeb: return whileRecording(toggleWebSearch)
        case .toggleRAG: return whileRecording(toggleRAGSearch)
        case .toggleConceptWatch: return whileRecording(toggleConceptWatch)
        case .toggleScreenWatch: return whileRecording(toggleScreenWatch)
        case .analyzeScreenNow: return whileRecording(analyzeScreenNow)
        case .toggleHidden:
            guard windows?.sharingLocked != true else { return .conflict("sharing_locked") }
            windows?.toggleHidden()
        case .toggleZeroFocus: windows?.toggleZeroFocus()
        case .cycleScreenProfile: cycleScreenProfile()
        case .cancelAsk: cancelQuestion()
        }
        return .accepted
    }

    private func whileRecording(_ work: () -> Void) -> CompanionDispatchResult {
        guard recording else { return .conflict("not_recording") }
        work()
        return .accepted
    }

    private func askFromCompanion(
        _ action: Action, question: String? = nil, web: Bool = false, rag: Bool = false
    ) -> CompanionDispatchResult {
        guard recording else { return .conflict("not_recording") }
        guard !busy else { return .conflict("busy") }
        ask(action, overrideQuestion: question, forceWebSearch: web, forceRAGSearch: rag)
        return .accepted
    }

    func companionSnapshot() -> CompanionState {
        CompanionState(
            recording: recording,
            zeroFocus: settings.zeroFocus,
            overlayHidden: windows?.isOverlayHidden ?? false,
            webSearch: webSearch,
            ragSearch: ragSearch,
            conceptWatch: conceptWatchActive,
            busy: busy,
            progress: progress,
            streamingQuestion: streamingQuestion,
            streamingAnswer: streamingAnswer,
            streamingModel: streamingModel,
            screenWatchActive: screenWatchActive,
            screenWatchPhase: screenWatchPhase.rawValue,
            screenWatchProfile: settings.screenWatch.profile.rawValue,
            screenInsight: screenInsight.map {
                .init(
                    headline: $0.headline, bullets: $0.bullets, suggestedQuestion: $0.suggestedQuestion,
                    searchQuery: $0.searchQuery)
            },
            slideTimeline: slideTimeline.map {
                .init(time: Int($0.timestamp), title: $0.title, ocr: String($0.ocrSummary.prefix(240)))
            },
            transcript: ordered(lines.suffix(80) + pending.values).suffix(80).map {
                .init(time: Int($0.time), speaker: SpeakerLabel.display($0.speaker), text: $0.text)
            },
            concepts: conceptCards.map {
                .init(
                    id: $0.id, term: $0.term, summary: $0.summary, whyItMatters: $0.whyItMatters,
                    searchQuery: $0.searchQuery)
            },
            replies: replies.suffix(30).map { .init(question: $0.question, answer: $0.answer, model: $0.model) }
        )
    }
}
