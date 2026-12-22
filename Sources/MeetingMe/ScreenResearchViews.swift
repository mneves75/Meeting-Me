import MeetingMeRAG
import SwiftUI

/// Pages cited by a web answer. OpenAI and Anthropic require visible, clickable citations.
struct ResearchSourceLinks: View {
    let sources: [ResearchSource]
    let lang: AppLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(tr("来源", en: "Sources", fr: "Sources", es: "Fuentes", pt: "Fontes", in: lang))
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(sources.filter { ResearchSource.isWebLink($0.url) }) { source in
                HStack(spacing: 6) {
                    Link(destination: source.url) {
                        Text(verbatim: source.title).underline().lineLimit(1).truncationMode(.middle)
                    }
                    // The title comes from the page; the host says where the link really goes.
                    Text(verbatim: source.url.host() ?? "").foregroundStyle(.secondary).lineLimit(1).layoutPriority(
                        1)
                }
                .font(.caption)
                .help(source.url.absoluteString)
            }
        }
    }
}

/// Everything about the current slide. It takes its natural height and scrolls only when the panel is too short, so
/// text and citations are never clipped.
struct SlideCards: View {
    @ObservedObject var s: Session

    var body: some View {
        ViewThatFits(in: .vertical) {
            cards
            ScrollView { cards }
        }
    }

    private var cards: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let insight = s.screenInsight { ScreenInsightCardView(s: s, insight: insight) }
            if !s.openQuestions.items.isEmpty { OpenQuestionsView(s: s) }
            ResearchCardView(s: s, research: s.research)
        }
    }
}

/// Reviews a query before it leaves the Mac, then shows progress, failures and automatic results.
struct ResearchCardView: View {
    @ObservedObject var s: Session
    @ObservedObject var research: ScreenResearchController

    var body: some View {
        let l = s.lang
        switch research.state.phase {
        case .idle:
            EmptyView()
        case .reviewing(let request):
            card {
                header(
                    tr(
                        "联网前确认", en: "Review before searching", fr: "Vérifier avant la recherche",
                        es: "Revisar antes de buscar", pt: "Revise antes de pesquisar", in: l))
                // The user approves this text, so all of it is in view, and locked text is not greyed out.
                if s.settings.zeroFocus {
                    Text(verbatim: request.query).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField(
                        tr("搜索内容", en: "Search query", fr: "Requête", es: "Consulta", pt: "Consulta", in: l),
                        text: Binding(get: { request.query }, set: { research.edit($0) }), axis: .vertical
                    )
                    .lineLimit(1...8)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { s.submitResearch() }
                }
                HStack {
                    Text(reviewNote(request.query, l)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer(minLength: 8)
                    if s.settings.zeroFocus {
                        Button(
                            tr(
                                "编辑 (⌃⌥F)", en: "Edit (⌃⌥F)", fr: "Modifier (⌃⌥F)", es: "Editar (⌃⌥F)",
                                pt: "Editar (⌃⌥F)", in: l)
                        ) {
                            s.windows?.toggleZeroFocus()
                        }.controlSize(.small)
                    }
                    Button(tr("搜索", en: "Search", fr: "Rechercher", es: "Buscar", pt: "Pesquisar", in: l)) {
                        s.submitResearch()
                    }
                    .buttonStyle(.borderedProminent).tint(.jade).controlSize(.small)
                    .disabled(!ResearchQueryPolicy.canSend(request.query) || s.settings.researchRoute == nil)
                }
            }
        case .searching(let request):
            card {
                header(request.query)
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(
                        tr("正在搜索…", en: "Searching…", fr: "Recherche…", es: "Buscando…", pt: "Pesquisando…", in: l)
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
        case .finished(let request, let outcome, let model):
            card {
                header(request.query)
                result(outcome, model: model, l)
                if request.channel == .web, !outcome.hasContent {
                    Button(
                        tr(
                            "修改搜索内容", en: "Edit search", fr: "Modifier la recherche", es: "Editar búsqueda",
                            pt: "Editar pesquisa", in: l)
                    ) {
                        research.reviewAgain()
                    }.controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder private func result(_ outcome: ResearchOutcome, model: String, _ l: AppLanguage) -> some View {
        switch outcome {
        case .answer(let evidence):
            Text(verbatim: evidence.text).font(.callout).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if !evidence.sources.isEmpty { ResearchSourceLinks(sources: evidence.sources, lang: l) }
            HStack {
                Text(ResearchLabel.model(model, sourced: !evidence.sources.isEmpty, in: l))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
                Button(
                    tr(
                        "保存到回答", en: "Save to answers", fr: "Garder la réponse", es: "Guardar en respuestas",
                        pt: "Salvar nas respostas", in: l)
                ) {
                    research.keep()
                }.controlSize(.small)
            }
        case .documents(let snippets):
            ForEach(Array(snippets.prefix(2).enumerated()), id: \.offset) { _, snippet in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: snippet.citationLabel).font(.caption.weight(.semibold))
                    Text(verbatim: snippet.text.clean).font(.caption).lineLimit(4).textSelection(.enabled)
                }
            }
        case .empty:
            message(
                tr(
                    "没有找到结果。", en: "Nothing found.", fr: "Aucun résultat.", es: "Sin resultados.",
                    pt: "Nada encontrado.", in: l))
        case .timedOut:
            message(
                tr(
                    "搜索超时。", en: "The search timed out.", fr: "La recherche a expiré.",
                    es: "La búsqueda agotó el tiempo.",
                    pt: "A pesquisa demorou demais.", in: l))
        case .failed(let reason):
            message(
                tr(
                    "搜索失败：", en: "Search failed: ", fr: "Échec de la recherche : ", es: "Error en la búsqueda: ",
                    pt: "A pesquisa falhou: ", in: l) + reason)
        }
    }

    private func reviewNote(_ query: String, _ l: AppLanguage) -> String {
        let count = ResearchQueryPolicy.visible(query).count, limit = ResearchQueryPolicy.maxLength
        guard count > limit else { return destination(l) }
        return tr(
            "请缩短搜索内容：\(count)/\(limit) 个字符。", en: "Shorten the query: \(count) of \(limit) characters.",
            fr: "Raccourcis la requête : \(count) caractères sur \(limit).",
            es: "Acorta la consulta: \(count) de \(limit) caracteres.",
            pt: "Encurte a consulta: \(count) de \(limit) caracteres.", in: l)
    }

    private func destination(_ l: AppLanguage) -> String {
        guard let route = s.settings.researchRoute else { return Session.noWebModel(in: l) }
        return tr(
            "仅将此查询发送至 ", en: "Sends only this query to ", fr: "Envoie seulement cette requête à ",
            es: "Envía solo esta consulta a ", pt: "Envia só esta consulta para ", in: l)
            + route.provider.title(in: l) + " · " + route.model
    }

    private func message(_ text: String) -> some View {
        Text(verbatim: text).font(.caption).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
    }

    private func header(_ title: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "globe").font(.caption).foregroundStyle(s.settings.light ? Color.jade : Color.mintInk)
            Text(verbatim: title).font(.caption.weight(.semibold)).lineLimit(8)
            if research.state.request?.isFromPreviousSlide == true { PreviousSlideLabel(lang: s.lang) }
            Spacer(minLength: 4)
            Button {
                research.dismiss()
            } label: {
                Image(systemName: "xmark").font(.caption2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("关闭", en: "Dismiss", fr: "Fermer", es: "Cerrar", pt: "Fechar", in: s.lang))
        }
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6, content: content)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.14)))
    }
}

struct PreviousSlideLabel: View {
    let lang: AppLanguage
    var body: some View {
        Text(
            tr(
                "上一张幻灯片", en: "Previous slide", fr: "Diapo précédente", es: "Diapositiva anterior",
                pt: "Slide anterior", in: lang)
        )
        .font(.caption2).foregroundStyle(.secondary).fixedSize()
    }
}

/// The newest questions, with the older ones one click away.
struct OpenQuestionsView: View {
    static let visible = 3
    @ObservedObject var s: Session
    @State private var showsAll = false

    var body: some View {
        let l = s.lang
        let all = s.openQuestions.items
        VStack(alignment: .leading, spacing: 4) {
            if all.count > Self.visible {
                Button(
                    showsAll
                        ? tr("收起", en: "Show fewer", fr: "Réduire", es: "Mostrar menos", pt: "Mostrar menos", in: l)
                        : tr(
                            "显示全部 \(all.count) 个问题", en: "Show all \(all.count) questions",
                            fr: "Afficher les \(all.count) questions", es: "Mostrar las \(all.count) preguntas",
                            pt: "Mostrar as \(all.count) perguntas", in: l)
                ) {
                    showsAll.toggle()
                }
                .buttonStyle(.plain).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
            ForEach(showsAll ? all : all.suffix(Self.visible)) { question in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: question.text).font(.caption).lineLimit(2)
                    Spacer(minLength: 4)
                    Button(tr("提问", en: "Ask", fr: "Demander", es: "Preguntar", pt: "Perguntar", in: l)) {
                        s.askOpenQuestion(question)
                    }
                    .font(.caption2.weight(.semibold)).disabled(s.busy)
                    Button {
                        s.dismissOpenQuestion(question)
                    } label: {
                        Image(systemName: "xmark").font(.caption2)
                    }
                    .accessibilityLabel(
                        tr(
                            "移除问题", en: "Remove question", fr: "Retirer la question", es: "Quitar pregunta",
                            pt: "Remover pergunta", in: l))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ScreenResearchSettings: View {
    @ObservedObject var s: Session

    var body: some View {
        let l = s.lang
        let routes = s.settings.enabledRoutes.filter { $0.provider.supportsWebSearch }
        Section(
            tr(
                "自动研究屏幕内容", en: "Automatic screen research", fr: "Recherche automatique à l'écran",
                es: "Investigación automática de pantalla", pt: "Pesquisa automática da tela", in: l)
        ) {
            Picker(
                tr(
                    "出现新内容时", en: "When a slide needs context", fr: "Quand une diapo demande du contexte",
                    es: "Cuando una diapositiva necesita contexto", pt: "Quando um slide pede contexto", in: l),
                selection: $s.settings.screenResearch.mode
            ) {
                Text(
                    tr(
                        "不做任何事", en: "Do nothing", fr: "Ne rien faire", es: "No hacer nada", pt: "Não fazer nada",
                        in: l)
                ).tag(ScreenResearchMode.off)
                Text(
                    tr(
                        "建议搜索内容", en: "Suggest a search", fr: "Proposer une recherche", es: "Sugerir una búsqueda",
                        pt: "Sugerir uma pesquisa", in: l)
                ).tag(ScreenResearchMode.suggest)
                Text(
                    tr(
                        "搜索本地文档", en: "Search my documents", fr: "Chercher dans mes documents",
                        es: "Buscar en mis documentos", pt: "Pesquisar nos meus documentos", in: l)
                ).tag(ScreenResearchMode.local)
                Text(
                    tr(
                        "搜索网络", en: "Search the web", fr: "Chercher sur le web", es: "Buscar en la web",
                        pt: "Pesquisar na web", in: l)
                ).tag(ScreenResearchMode.web)
            }
            Picker(
                tr(
                    "联网搜索模型", en: "Web search model", fr: "Modèle de recherche web", es: "Modelo de búsqueda web",
                    pt: "Modelo de pesquisa na web", in: l),
                // A chosen model that was later disabled or removed shows as not chosen.
                selection: Binding(
                    get: { routes.first { $0.id == s.settings.screenResearch.routeID }?.id },
                    set: { s.settings.screenResearch.routeID = $0 })
            ) {
                Text(tr("未选择", en: "Not chosen", fr: "Non choisi", es: "Sin elegir", pt: "Não escolhido", in: l))
                    .tag(UUID?.none)
                ForEach(routes) { Text(verbatim: $0.provider.title(in: l) + " · " + $0.model).tag(Optional($0.id)) }
            }
            if s.settings.screenResearch.mode == .web || s.settings.screenResearch.mode == .local {
                Stepper(
                    tr(
                        "每分钟最多 \(s.settings.screenResearch.clampedPerMinute) 次",
                        en: "Up to \(s.settings.screenResearch.clampedPerMinute) per minute",
                        fr: "Jusqu'à \(s.settings.screenResearch.clampedPerMinute) par minute",
                        es: "Hasta \(s.settings.screenResearch.clampedPerMinute) por minuto",
                        pt: "Até \(s.settings.screenResearch.clampedPerMinute) por minuto", in: l),
                    value: $s.settings.screenResearch.maxPerMinute, in: 1...3)
                Stepper(
                    tr(
                        "每次会议最多 \(s.settings.screenResearch.clampedPerMeeting) 次",
                        en: "Up to \(s.settings.screenResearch.clampedPerMeeting) per meeting",
                        fr: "Jusqu'à \(s.settings.screenResearch.clampedPerMeeting) par réunion",
                        es: "Hasta \(s.settings.screenResearch.clampedPerMeeting) por reunión",
                        pt: "Até \(s.settings.screenResearch.clampedPerMeeting) por reunião", in: l),
                    value: $s.settings.screenResearch.maxPerMeeting, in: 1...30)
            }
            Text(note(l)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func note(_ l: AppLanguage) -> String {
        switch (s.settings.screenResearch.mode, s.settings.effectiveResearchMode) {
        case (.web, .suggest):
            tr(
                "请选择联网搜索模型。在此之前只会建议搜索内容。",
                en: "Choose a web search model. Until then, searches are only suggested.",
                fr: "Choisis un modèle de recherche web. D'ici là, les recherches sont seulement proposées.",
                es: "Elige un modelo de búsqueda web. Hasta entonces, las búsquedas solo se sugieren.",
                pt: "Escolha um modelo de pesquisa na web. Até lá, as pesquisas são apenas sugeridas.", in: l)
        case (.local, .off):
            tr(
                "请在「文档」中选择本地 GGUF 模型和项目。", en: "Enable Documents and choose Local GGUF and a project.",
                fr: "Active Documents et choisis un modèle GGUF local et un projet.",
                es: "Activa Documentos y elige un modelo GGUF local y un proyecto.",
                pt: "Ative Documentos e escolha um modelo GGUF local e um projeto.", in: l)
        case (.local, _):
            tr(
                "在本机搜索所选项目。不会发送到网络。", en: "Searches the selected project on this Mac. Nothing is sent to the web.",
                fr: "Cherche dans le projet choisi sur ce Mac. Rien n'est envoyé sur le web.",
                es: "Busca en el proyecto elegido en este Mac. No se envía nada a la web.",
                pt: "Pesquisa no projeto escolhido neste Mac. Nada é enviado para a web.", in: l)
        default:
            tr(
                "联网搜索只发送搜索内容，不发送字幕、截图或文件。",
                en: "Web searches send only the query, never your transcript, screenshots, or files.",
                fr:
                    "Les recherches web envoient seulement la requête, jamais ta transcription, tes captures ou tes fichiers.",
                es: "Las búsquedas web envían solo la consulta, nunca tu transcripción, capturas ni archivos.",
                pt: "As pesquisas na web enviam só a consulta, nunca sua transcrição, capturas ou arquivos.", in: l)
        }
    }
}
