#if DEBUG
    import AppKit

    /// Serves the real companion page over synthetic data for browser checks, without opening a window:
    /// `MEETING_ME_COMPANION_SMOKE=/path/info.json` writes the port and token there (mode 0600).
    /// The recap button streams an answer, and the transcript grows while a page is open.
    @MainActor enum CompanionSmoke {
        private static let probe = "<img src=x onerror=window.__xss=1>"
        private static var state = CompanionState(
            recording: true, conceptWatch: true, screenWatchActive: true, screenWatchPhase: "watching",
            screenInsight: .init(
                headline: "Arquitetura QUIC / HTTP/3 \(probe)",
                bullets: ["Multiplexação sem bloqueio na fila", "0-RTT reduz a latência de reconexão"],
                suggestedQuestion: "Como o QUIC lida com perda de pacotes?", researchQuery: "QUIC HTTP/3",
                isCurrent: false),
            researchTarget: .init(id: UUID(), name: "OpenAI · smoke"),
            slideTimeline: [
                .init(time: 12, title: "Kubernetes Ingress", ocr: "Ingress controller e TLS"),
                .init(time: 48, title: "QUIC & HTTP/3 \(probe)", ocr: "UDP 443 e multiplexação"),
            ],
            transcript: (0..<60).map {
                .init(time: $0 * 4, speaker: "Apresentador", text: "Linha \($0) sobre captura de tela e áudio. \(probe)")
            },
            concepts: [
                .init(
                    id: UUID(), term: "ScreenCaptureKit", summary: "Captura de tela nativa do macOS. \(probe)",
                    whyItMatters: "", researchQuery: "ScreenCaptureKit")
            ],
            replies: [.init(question: "O que é QUIC?", answer: "Um transporte **sobre UDP**.\n\n- Rápido\n- Seguro", model: "smoke")])

        static func run(_ server: RemoteCompanionServer, infoPath: String) {
            server.setHandler { command in
                defer { server.broadcast(state) }
                return perform(command, server)
            }
            Task {
                do {
                    let port = try await server.start(bindLAN: false, port: 0)
                    server.broadcast(state)
                    let info = try JSONSerialization.data(withJSONObject: ["port": Int(port), "token": server.authToken])
                    guard
                        FileManager.default.createFile(
                            atPath: infoPath, contents: info, attributes: [.posixPermissions: 0o600])
                    else { throw Failure("Cannot write \(infoPath)") }
                } catch {
                    fputs("companion smoke failed: \(error)\n", stderr)
                    NSApp.terminate(nil)
                }
                for second in 60... {
                    for words in 1...8 {
                        try? await Task.sleep(for: .milliseconds(250))
                        let text = (1...words).map { "palavra\($0)" }.joined(separator: " ")
                        if words > 1 { state.transcript.removeLast() }
                        state.transcript = (state.transcript + [.init(time: second * 4, speaker: "Apresentador", text: text)]).suffix(80)
                        server.broadcast(state)
                    }
                }
            }
        }

        private static func perform(_ command: CompanionCommand, _ server: RemoteCompanionServer) -> CompanionDispatchResult {
            switch command {
            case .ask(let payload): stream(payload.question, server)
            case .research(let query, let target):
                guard target == state.researchTarget else { return .conflict("target_changed") }
                research(query, server)
            case .dismissConcept(let id): state.concepts.removeAll { $0.id == id }
            case .dismissScreenInsight: state.screenInsight = nil
            case .action(let action):
                switch action {
                case .toggleHidden: state.overlayHidden.toggle()
                case .toggleZeroFocus: state.zeroFocus.toggle()
                case .toggleWeb: state.webSearch.toggle()
                case .toggleRAG: state.ragSearch.toggle()
                case .toggleConceptWatch: state.conceptWatch.toggle()
                case .toggleScreenWatch:
                    state.screenWatchActive.toggle()
                    state.screenWatchPhase = state.screenWatchActive ? "watching" : "off"
                case .cycleScreenProfile:
                    state.screenWatchProfile = (ScreenWatchProfile(rawValue: state.screenWatchProfile) ?? .general).next.rawValue
                case .cancelAsk: finish()
                case .webResearch: return .conflict("busy")
                default: stream(action.rawValue, server)
                }
            }
            return .accepted
        }

        private static var streaming: Task<Void, Never>?
        private static func finish() {
            streaming?.cancel(); streaming = nil
            state.busy = false; state.progress = ""
            state.streamingQuestion = ""; state.streamingAnswer = ""; state.streamingModel = ""
        }
        /// Queries that contain "fail" fail.
        private static func research(_ query: String, _ server: RemoteCompanionServer) {
            state.research = .init(query: query, status: .searching)
            Task {
                try? await Task.sleep(for: .seconds(1))
                let failed = query.contains("fail")
                state.research = failed ? .init(query: query, status: .searchFailed) : nil
                if !failed {
                    let source = ResearchSource(link: "https://www.rfc-editor.org/rfc/rfc9000", title: "RFC 9000 \(probe)")
                    state.replies.append(
                        .init(question: query, answer: "Resposta com fonte.", model: "smoke · Web", sources: source.map { [$0] }))
                }
                server.broadcast(state)
            }
        }
        private static func stream(_ question: String, _ server: RemoteCompanionServer) {
            finish()
            state.busy = true; state.progress = "Consultando modelo"
            state.streamingQuestion = question; state.streamingModel = "smoke"
            streaming = Task {
                for word in 0..<60 {
                    try? await Task.sleep(for: .milliseconds(50))
                    guard !Task.isCancelled else { return }
                    state.streamingAnswer += word % 12 == 11 ? "\n\n" : "**termo\(word)** explicado "
                    server.broadcast(state)
                }
                let answer = state.streamingAnswer
                finish()
                state.replies.append(.init(question: question, answer: answer, model: "smoke"))
                server.broadcast(state)
            }
        }
    }
#endif
