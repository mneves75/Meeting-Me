import Combine
import Foundation
import MeetingMeRAG

/// Runs the effects of `ScreenResearchState`: one request, one provider, no failover.
@MainActor final class ScreenResearchController: ObservableObject {
    @Published private(set) var state = ScreenResearchState() {
        didSet {
            // Leaving `searching` by any path stops the request that was running.
            if case .searching = state.phase { return }
            task?.cancel()
            task = nil
        }
    }
    private var task: Task<Void, Never>?

    var search: (ModelRoute, Settings, String) async throws -> ResearchEvidence = {
        try await Models.research($0, $1, query: $2)
    }
    var documents: (String, Settings) async throws -> [RAGSnippet] = { _, _ in [] }
    /// Receives answers the user asked for. They belong with the other answers, not in the card.
    var onAnswer: (ResearchEvidence, ResearchRequest, _ model: String) -> Void = { _, _, _ in }

    @discardableResult func propose(_ query: String) -> Bool { state.propose(query) }
    func reviewAgain() { state.reviewAgain() }
    func slideMoved() { state.slideMoved() }
    func edit(_ query: String) { state.edit(query) }
    func dismiss() { state.dismiss() }
    func contextChanged() { state.contextChanged() }
    func reset() { state.reset() }

    func submit(settings: Settings) {
        guard let route = settings.researchRoute, let request = state.submit() else { return }
        runWeb(request, route, settings)
    }

    func offer(
        _ offer: ResearchOffer, settings: Settings, now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        let decision = state.offer(
            offer, mode: settings.effectiveResearchMode, config: settings.screenResearch, now: now)
        guard case .search(let request) = decision else { return }
        switch request.channel {
        case .web:
            // Never the fallback used for reviewed queries: nobody has seen where this one goes.
            guard let route = settings.automaticResearchRoute else { return state.dismiss() }
            runWeb(request, route, settings)
        case .local:
            run(request, model: "RAG") { [documents] in
                let found = try await documents(request.query, settings)
                return found.isEmpty ? .empty : .documents(found)
            }
        }
    }

    /// Moves an automatic answer to the meeting's answers.
    func keep() {
        guard case .finished(let request, .answer(let evidence), let model) = state.phase else { return }
        state.dismiss()
        onAnswer(evidence, request, model)
    }

    private func runWeb(_ request: ResearchRequest, _ route: ModelRoute, _ settings: Settings) {
        let model = route.provider.title(in: settings.resolvedLanguage) + " · " + route.model
        run(request, model: model) { [search] in
            let evidence = try await search(route, settings, request.query)
            if evidence.sources.isEmpty, let error = evidence.searchError { return .failed(error) }
            return evidence.text.isEmpty ? .empty : .answer(evidence)
        }
    }

    private func run(
        _ request: ResearchRequest, model: String, _ work: @escaping () async throws -> ResearchOutcome
    ) {
        task = Task { [weak self] in
            let outcome: ResearchOutcome
            do {
                outcome = try await work()
            } catch let error as URLError where error.code == .timedOut {
                outcome = .timedOut
            } catch {
                outcome = .failed(error.localizedDescription)
            }
            guard let self, !Task.isCancelled, self.state.complete(request.id, outcome, model: model) else {
                return
            }
            self.present(outcome, of: request)
        }
    }

    /// Answers the user asked for join the other answers. Automatic ones stay in the card, and only when they add
    /// evidence: an empty or unsourced one is dropped.
    private func present(_ outcome: ResearchOutcome, of request: ResearchRequest) {
        switch (request.origin, outcome) {
        case (.manual, .answer): keep()
        case (.automatic, .empty): dismiss()
        case (.automatic, .answer(let evidence)) where evidence.sources.isEmpty: dismiss()
        default: break
        }
    }
}
