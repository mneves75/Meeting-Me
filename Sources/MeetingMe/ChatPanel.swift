import SwiftUI
import UniformTypeIdentifiers

extension FloatingPanel {
    static func chatWindow() -> FloatingPanel {
        let panel = FloatingPanel(width: 560, height: 580, title: "Meeting Me · Chat")
        panel.minSize = NSSize(width: 440, height: 420)
        return panel
    }
}

private let compactChatHeight: CGFloat = 66

final class ChatTextView: NSTextView {
    var chat: Chat?
    var conversationID: UUID?
    var lang = AppLanguage.en
    private static let images = [UTType.png, .jpeg, .heic, .tiff, .webP, .gif].map {
        NSPasteboard.PasteboardType($0.identifier)
    }

    override var needsPanelToBecomeKey: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        Self.images + [.string]
    }

    override func readSelection(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard isEditable else { return false }
        guard Self.images.contains(type) else { return super.readSelection(from: board, type: type) }
        guard let chat else { return false }
        let items = board.pasteboardItems ?? []
        if items.count > 1 {
            var attached = false
            for item in items {
                for candidate in Self.images {
                    if let data = item.data(forType: candidate) {
                        chat.attach(data, lang: lang)
                        attached = true
                        break
                    }
                }
            }
            if attached { return true }
        }
        guard let data = board.data(forType: type) else { return false }
        chat.attach(data, lang: lang)
        return true
    }

    override func didChangeText() {
        super.didChangeText()
        chat?.draft = string
    }
}

private struct ChatEditor: NSViewRepresentable {
    let chat: Chat
    let lang: AppLanguage
    let label: String
    var compact = false

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let editor = ChatTextView(frame: scroll.bounds)
        editor.isRichText = false
        editor.textColor = .labelColor
        editor.insertionPointColor = .labelColor
        editor.drawsBackground = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.font = .preferredFont(forTextStyle: .body)
        editor.textContainerInset = NSSize(width: 6, height: compact ? 4 : 8)
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: scroll.bounds.width, height: .greatestFiniteMagnitude)
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? ChatTextView else { return }
        editor.chat = chat
        editor.lang = lang
        editor.setAccessibilityLabel(label)
        let inset = NSSize(width: 6, height: compact ? 4 : 8)
        if editor.textContainerInset != inset { editor.textContainerInset = inset }
        if editor.isEditable == chat.sending { editor.isEditable = !chat.sending }
        if editor.conversationID != chat.conversationID || editor.string != chat.draft {
            editor.conversationID = chat.conversationID
            editor.string = chat.draft
            editor.undoManager?.removeAllActions()
        }
    }
}

struct SessionChat: View {
    let chat: Chat
    @ObservedObject var session: Session
    var body: some View {
        ChatPanel(chat: chat, settings: session.settings, session: session) {
            session.windows?.closeChat()
        }
    }
}

struct ChatPanel: View {
    let chat: Chat
    let settings: Settings
    var session: Session?
    let close: () -> Void
    @State private var opacity = 0.72
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var lang: AppLanguage { settings.resolvedLanguage }
    private var backgroundOpacity: Double { reduceTransparency ? 1 : opacity }
    private var compactVisible: Bool { chat.compact && !chat.sending && chat.error == nil }
    private var ragAllowed: Bool { settings.ragModuleEnabled && settings.ragEmbeddingModel.backend == .localGGUF }

    var body: some View {
        Group {
            if compactVisible {
                compactBar
            } else {
                expandedBody
            }
        }
        .modifier(PanelSurface(settings: settings, backgroundOpacity: backgroundOpacity))
        .background(ChatWindowSizer(compact: compactVisible))
        .onAppear { validateContextState() }
        .onChange(of: ragAllowed) { _, _ in validateContextState() }
        .onChange(of: session?.meeting?.id) { _, _ in validateContextState() }
        .onChange(of: chat.conversationID) { _, _ in session?.windows?.cancelSelection() }
    }

    private func validateContextState() {
        chat.validateTranscriptContext(meetingID: session?.meeting?.id)
        if !ragAllowed { chat.clearRAGProject() }
    }

    private var expandedBody: some View {
        VStack(spacing: 10) {
            header
            if let recording = session, recording.recording {
                recordingBar(recording)
            }
            Divider()
            ChatTranscript(chat: chat, lang: lang)
            if let session {
                ChatContextBar(chat: chat, settings: settings, session: session)
            }
            ChatPresetBar(chat: chat, lang: lang)
            composer
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Label(Chat.title(lang), systemImage: "bubble.left.and.text.bubble.right")
                .font(.headline).labelStyle(.titleAndIcon).overlay { DragRegion() }
            DragRegion().frame(minWidth: 16).frame(height: 24)
            if !reduceTransparency {
                Slider(value: $opacity, in: 0...1) {
                    Text(
                        tr(
                            "背景不透明度", en: "Background opacity", fr: "Opacité du fond", es: "Opacidad del fondo",
                            pt: "Opacidade do fundo", in: lang))
                }.labelsHidden().frame(width: 80)
            }
            Button {
                chat.compact = true
            } label: {
                Label(
                    tr("收起为单行", en: "Collapse to bar", fr: "Réduire en barre", es: "Contraer a barra", pt: "Recolher em barra", in: lang),
                    systemImage: "rectangle.compress.vertical")
            }
            .help(
                tr(
                    "收起为紧凑单行；发送后收到回复时会自动展开。",
                    en: "Collapse to a compact single row; it expands automatically while a reply streams in.",
                    fr: "Réduire en une ligne compacte ; le panneau s'ouvre pendant la réponse en streaming.",
                    es: "Contraer a una sola fila compacta; se expande mientras llega la respuesta en streaming.",
                    pt: "Recolher para uma única linha compacta; expande automaticamente enquanto a resposta chega em streaming.",
                    in: lang))
            Button {
                chat.clear()
            } label: {
                Label(
                    tr("新聊天", en: "New chat", fr: "Nouveau chat", es: "Nuevo chat", pt: "Nova conversa", in: lang),
                    systemImage: "square.and.pencil")
            }
            Button {
                close()
            } label: {
                Label(
                    tr(
                        "关闭聊天", en: "Close chat", fr: "Fermer le chat", es: "Cerrar chat", pt: "Fechar chat",
                        in: lang),
                    systemImage: "xmark")
            }
        }.buttonStyle(HoverButton()).labelStyle(.iconOnly)
    }

    private func recordingBar(_ meeting: Session) -> some View {
        HStack {
            Image(systemName: "record.circle.fill").foregroundStyle(.red).accessibilityHidden(true)
            Text(
                tr(
                    "正在录制", en: "Recording", fr: "Enregistrement en cours", es: "Grabando",
                    pt: "Gravando", in: lang)
            ).fontWeight(.semibold)
            Spacer()
            Button(
                tr(
                    "结束会议", en: "End meeting", fr: "Terminer la réunion", es: "Finalizar reunión",
                    pt: "Encerrar reunião", in: lang)
            ) {
                Task { await meeting.stop() }
            }.buttonStyle(.bordered).disabled(meeting.changing)
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
    }

    private var hint: String {
        tr(
            "输入或粘贴文字或图片", en: "Type or paste text or images", fr: "Écrivez ou collez du texte ou des images",
            es: "Escribe o pega texto o imágenes", pt: "Digite ou cole texto ou imagens", in: lang)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let error = chat.error {
                Text(verbatim: error).font(.callout).lineLimit(3).help(error).textSelection(.enabled)
            }
            ChatImageStrip(chat: chat, lang: lang)
            ChatEditor(chat: chat, lang: lang, label: hint)
                .frame(height: 68)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                .overlay(alignment: .topLeading) {
                    if chat.draft.isEmpty {
                        Text(hint).foregroundStyle(.secondary).padding(10).allowsHitTesting(false)
                    }
                }
            Text(disclosure)
                .font(.caption)
            HStack(spacing: 8) {
                modelPicker
                Spacer(minLength: 4)
                if chat.sending {
                    Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: lang)) {
                        chat.cancel()
                    }.keyboardShortcut(.cancelAction)
                } else {
                    Button {
                        chat.send(settings: settings, context: contextLoader)
                    } label: {
                        Label(
                            tr("发送", en: "Send", fr: "Envoyer", es: "Enviar", pt: "Enviar", in: lang),
                            systemImage: "arrow.up.circle.fill")
                    }.keyboardShortcut(.return, modifiers: .command).disabled(!chat.canSend)
                }
            }
        }
    }

    private var disclosure: String {
        let route = chat.effectiveRoute(settings: settings)
        let destination = route.provider.title(in: lang) + " · " + route.model
        return tr(
            "发送给 \(destination)：消息、当前图片、近期对话和已选上下文。",
            en: "Send to \(destination): your message, current images, recent chat, and selected context.",
            fr: "Envoyé à \(destination) : message, images jointes, historique récent et contexte sélectionné.",
            es: "Se envía a \(destination): mensaje, imágenes actuales, chat reciente y contexto seleccionado.",
            pt: "Enviado para \(destination): mensagem, imagens atuais, conversa recente e contexto selecionado.",
            in: lang)
    }

    private var modelPicker: some View {
        let routes = Chat.availableRoutes(settings: settings)
        let activeID = chat.effectiveRoute(settings: settings).id
        let selection = Binding<UUID>(
            get: { activeID },
            set: { chat.selectedRouteID = $0 })
        return Picker("", selection: selection) {
            ForEach(routes) { route in
                Text(routeTitle(route)).tag(route.id)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.small)
        .frame(maxWidth: 360, alignment: .leading)
        .disabled(chat.sending)
        .accessibilityLabel(tr("选择模型", en: "Select model", fr: "Choisir le modèle", es: "Elegir modelo", pt: "Escolher modelo", in: lang))
    }

    private func routeTitle(_ route: ModelRoute) -> String {
        let base = route.provider.title(in: lang) + " · " + route.model
        if route.provider == .codexAppServer && route.model.clean == Chat.model {
            return base + " · " + Chat.effort
        }
        return base
    }

    private var contextLoader: Chat.ContextLoader? {
        guard let session else { return nil }
        let settings = self.settings
        let chat = self.chat
        return { request in
            var reference = ChatReferenceContext()
            let storedName = chat.ragProjectName
            if request.includeTranscript {
                guard let expected = request.transcriptMeetingID, session.meeting?.id == expected else {
                    throw Failure(
                        tr(
                            "转录上下文已切换会议，请为当前会议重新启用转录。",
                            en: "Transcript context changed meetings. Enable Transcript again for the current meeting.",
                            fr: "Le contexte de transcription a changé de réunion. Réactive Transcription pour la réunion actuelle.",
                            es: "El contexto de transcripción cambió de reunión. Activa Transcripción de nuevo para la reunión actual.",
                            pt: "O contexto de transcrição mudou de reunião. Ative Transcrição novamente para a reunião atual.",
                            in: settings.resolvedLanguage))
                }
                reference.transcriptExcerpts = ChatContextBuilder.transcriptExcerpts(from: session.lines)
            }
            if let projectID = request.ragProjectID {
                guard settings.ragModuleEnabled, settings.ragEmbeddingModel.backend == .localGGUF else {
                    throw Failure(
                        tr(
                            "聊天 RAG 已禁用或未使用本地 GGUF 嵌入，请重新选择。",
                            en: "Chat RAG is disabled or not using Local GGUF embeddings; select the context again.",
                            fr: "Le RAG du chat est désactivé ou n'utilise pas d'embeddings Local GGUF ; sélectionne à nouveau le contexte.",
                            es: "El RAG del chat está desactivado o no usa embeddings Local GGUF; vuelve a seleccionar el contexto.",
                            pt: "O RAG do chat está desativado ou não usa embeddings Local GGUF; selecione o contexto novamente.",
                            in: settings.resolvedLanguage))
                }
                let result = try await session.rag.retrieveForChat(
                    question: request.question, projectID: projectID, settings: settings)
                reference.ragProjectName =
                    session.rag.projects.first(where: { $0.id == projectID })?.name ?? storedName
                reference.ragExcerpts = ChatContextBuilder.ragExcerpts(from: result.snippets)
            }
            return reference
        }
    }

    private var compactBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "bubble.left.and.text.bubble.right")
                .font(.body)
                .foregroundStyle(.secondary)
                .overlay { DragRegion() }
                .frame(width: 20, height: 28)
            ChatEditor(chat: chat, lang: lang, label: hint, compact: true)
                .frame(height: 32)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topLeading) {
                    if chat.draft.isEmpty {
                        Text(hint).foregroundStyle(.secondary).padding(.horizontal, 7).padding(.vertical, 5)
                            .allowsHitTesting(false)
                    }
                }
            if chat.preparing {
                ProgressView().controlSize(.small)
            }
            if !chat.images.isEmpty {
                Label("\(chat.images.count)", systemImage: "photo.on.rectangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(
                        tr(
                            "已附加图片；展开以查看或移除。", en: "Images attached; expand to view or remove.",
                            fr: "Images jointes ; ouvre pour les voir ou les retirer.",
                            es: "Imágenes adjuntas; expande para verlas o quitarlas.",
                            pt: "Imagens anexadas; expanda para ver ou remover.", in: lang))
            }
            if let session, session.recording {
                HStack(spacing: 4) {
                    Image(systemName: "record.circle.fill")
                        .foregroundStyle(.red)
                        .accessibilityHidden(true)
                    Text(
                        tr(
                            "正在录制", en: "Recording", fr: "Enregistrement", es: "Grabando",
                            pt: "Gravando", in: lang)
                    ).font(.caption.weight(.semibold)).lineLimit(1).fixedSize()
                    Button {
                        Task { await session.stop() }
                    } label: {
                        Image(systemName: "stop.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .fixedSize()
                    .disabled(session.changing)
                    .help(
                        tr(
                            "结束会议", en: "End meeting", fr: "Terminer la réunion", es: "Finalizar reunión",
                            pt: "Encerrar reunião", in: lang))
                    .accessibilityLabel(
                        tr(
                            "结束会议", en: "End meeting", fr: "Terminer la réunion", es: "Finalizar reunión",
                            pt: "Encerrar reunião", in: lang))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
            }
            if chat.ragProjectID != nil {
                Label("RAG", systemImage: "books.vertical")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.jade)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .background(Color.jade.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                    .help(
                        tr(
                            "此消息的 RAG 上下文已启用。", en: "RAG context is active for this message only.",
                            fr: "Contexte RAG actif pour ce message uniquement.",
                            es: "Contexto RAG activo solo para este mensaje.",
                            pt: "Contexto RAG ativo apenas para esta mensagem.", in: lang))
                    .accessibilityLabel("RAG")
            }
            if chat.includeTranscript {
                Label(
                    tr("转录", en: "Transcript", fr: "Transcription", es: "Transcripción", pt: "Transcrição", in: lang),
                    systemImage: "captions.bubble"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.jade)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(Color.jade.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                .help(
                    tr(
                        "此消息的转录节选上下文已启用。", en: "Transcript excerpts are active for this message only.",
                        fr: "Extraits de transcription actifs pour ce message uniquement.",
                        es: "Fragmentos de transcripción activos solo para este mensaje.",
                        pt: "Trechos de transcrição ativos apenas para esta mensagem.", in: lang))
            }
            Button {
                chat.send(settings: settings, context: contextLoader)
            } label: {
                Image(systemName: "arrow.up.circle.fill")
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!chat.canSend)
            .help(tr("发送", en: "Send", fr: "Envoyer", es: "Enviar", pt: "Enviar", in: lang))
            .accessibilityLabel(tr("发送", en: "Send", fr: "Envoyer", es: "Enviar", pt: "Enviar", in: lang))
            Button {
                chat.compact = false
            } label: {
                Image(systemName: "rectangle.expand.vertical")
            }
            .help(tr("展开聊天", en: "Expand chat", fr: "Développer le chat", es: "Expandir chat", pt: "Expandir chat", in: lang))
            .accessibilityLabel(tr("展开聊天", en: "Expand chat", fr: "Développer le chat", es: "Expandir chat", pt: "Expandir chat", in: lang))
            Button {
                close()
            } label: {
                Image(systemName: "xmark")
            }
            .help(tr("关闭聊天", en: "Close chat", fr: "Fermer le chat", es: "Cerrar chat", pt: "Fechar chat", in: lang))
            .accessibilityLabel(tr("关闭聊天", en: "Close chat", fr: "Fermer le chat", es: "Cerrar chat", pt: "Fechar chat", in: lang))
        }
        .buttonStyle(HoverButton())
    }
}

private struct ChatTranscript: View {
    let chat: Chat
    let lang: AppLanguage

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if chat.history.isEmpty && !chat.sending {
                        Text(
                            tr(
                                "共享屏幕时，此窗口可能可见。上下文默认关闭，仅随已选附件发送。",
                                en: "This window may be visible when sharing your screen. Context is off by default and sent only with the attachments you select.",
                                fr: "Cette fenêtre peut apparaître lors du partage d’écran. Le contexte est désactivé par défaut et n’est envoyé qu’avec les pièces jointes choisies.",
                                es: "La ventana puede verse al compartir pantalla. El contexto está desactivado por defecto y solo se envía con los adjuntos elegidos.",
                                pt: "Esta janela pode aparecer no compartilhamento de tela. O contexto fica desligado por padrão e só é enviado com os anexos escolhidos.",
                                in: lang)
                        ).foregroundStyle(.secondary).padding(8)
                    }
                    ForEach(chat.history) { exchange in
                        exchangeView(exchange)
                    }
                    if chat.sending {
                        if chat.partial.isEmpty { ProgressView().controlSize(.small) }
                        Text(verbatim: chat.partial).textSelection(.enabled)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
            }
            .onChange(of: chat.history.count, initial: true) { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: chat.partial) { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    @ViewBuilder private func exchangeView(_ exchange: Chat.Exchange) -> some View {
        VStack(alignment: .trailing, spacing: 5) {
            if !exchange.previews.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(Array(exchange.previews.enumerated()), id: \.offset) { index, preview in
                            VStack(alignment: .leading, spacing: 2) {
                                Image(decorative: preview, scale: 2)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 90)
                                if index < exchange.imageOrigins.count,
                                    exchange.imageOrigins[index] != .pasted
                                {
                                    Text(exchange.imageOrigins[index].label(in: lang))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            Text(verbatim: exchange.question).textSelection(.enabled)
        }.padding(10).background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            .frame(maxWidth: .infinity, alignment: .trailing)
        if !exchange.contextBadges.isEmpty {
            HStack(spacing: 4) {
                ForEach(exchange.contextBadges, id: \.self) { badge in
                    Label(badge, systemImage: "tray.and.arrow.down")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.jade.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
        RichAnswer(text: exchange.answer, lang: lang).textSelection(.enabled)
        CopyButton(text: exchange.answer, lang: lang)
    }
}

private struct ChatWindowSizer: NSViewRepresentable {
    let compact: Bool

    final class Coordinator {
        var lastCompact: Bool?
        var expandedHeight: CGFloat = 580
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            self.apply(view?.window, coordinator: context.coordinator)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { [weak nsView] in
            self.apply(nsView?.window, coordinator: context.coordinator)
        }
    }

    private func apply(_ window: NSWindow?, coordinator: Coordinator) {
        guard let window, coordinator.lastCompact != compact else { return }
        let wasCompact = coordinator.lastCompact
        if wasCompact == nil && !compact {
            coordinator.lastCompact = compact
            window.minSize = NSSize(width: 440, height: 420)
            return
        }
        if compact {
            if wasCompact != true {
                coordinator.expandedHeight = max(window.frame.height, 420)
            }
            window.minSize = NSSize(width: 440, height: compactChatHeight)
            resize(window, to: compactChatHeight)
        } else {
            window.minSize = NSSize(width: 440, height: 420)
            resize(window, to: max(coordinator.expandedHeight, 420))
        }
        coordinator.lastCompact = compact
    }

    private func resize(_ window: NSWindow, to height: CGFloat) {
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? window.frame
        let maxHeight = max(compactChatHeight, visible.height - 16)
        let finalHeight = min(max(compactChatHeight, height), maxHeight)
        let frame = NSRect(
            x: window.frame.minX, y: window.frame.maxY - finalHeight,
            width: window.frame.width, height: finalHeight)
        window.setFrame(frame, display: true)
    }
}
