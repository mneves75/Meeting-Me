import SwiftUI
import UniformTypeIdentifiers

extension FloatingPanel {
    static func chatWindow() -> FloatingPanel {
        let panel = FloatingPanel(width: 530, height: 520, title: "Meeting Me · Chat")
        panel.minSize = NSSize(width: 440, height: 380)
        return panel
    }
}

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
        guard let chat, let data = board.data(forType: type) else { return false }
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
        editor.textContainerInset = NSSize(width: 6, height: 8)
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
        ChatPanel(chat: chat, settings: session.settings, meeting: session.recording ? session : nil) {
            session.windows?.closeChat()
        }
    }
}

struct ChatPanel: View {
    let chat: Chat
    let settings: Settings
    var meeting: Session?
    let close: () -> Void
    @State private var opacity = 0.72
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var lang: AppLanguage { settings.resolvedLanguage }

    var body: some View {
        VStack(spacing: 10) {
            header
            if let meeting {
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
            Divider()
            ChatTranscript(chat: chat, lang: lang)
            composer
        }
        .modifier(PanelSurface(settings: settings, backgroundOpacity: reduceTransparency ? 1 : opacity))
    }

    private var header: some View {
        HStack {
            Label(Chat.title(lang), systemImage: "bubble.left.and.text.bubble.right")
                .font(.headline).labelStyle(.titleAndIcon).overlay { DragRegion() }
            DragRegion().frame(minWidth: 20).frame(height: 24)
            if !reduceTransparency {
                Slider(value: $opacity, in: 0...1) {
                    Text(
                        tr(
                            "背景不透明度", en: "Background opacity", fr: "Opacité du fond", es: "Opacidad del fondo",
                            pt: "Opacidade do fundo", in: lang))
                }.labelsHidden().frame(width: 90)
            }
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

    private var composer: some View {
        let hint = tr(
            "输入或粘贴文字或图片", en: "Type or paste text or an image", fr: "Écrivez ou collez du texte ou une image",
            es: "Escribe o pega texto o una imagen", pt: "Digite ou cole texto ou uma imagem", in: lang)
        return VStack(alignment: .leading, spacing: 7) {
            if let error = chat.error {
                Text(verbatim: error).font(.callout).lineLimit(3).help(error).textSelection(.enabled)
            }
            if chat.preparing || chat.image != nil {
                HStack {
                    if let preview = chat.image?.preview {
                        Image(decorative: preview, scale: 1).resizable().scaledToFit().frame(
                            maxWidth: 110, maxHeight: 60)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Button(
                        tr(
                            "移除图片", en: "Remove image", fr: "Retirer l’image", es: "Quitar imagen",
                            pt: "Remover imagem", in: lang)
                    ) { chat.removeImage() }.disabled(chat.sending)
                }
            }
            ChatEditor(chat: chat, lang: lang, label: hint)
                .frame(height: 68)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                .overlay(alignment: .topLeading) {
                    if chat.draft.isEmpty {
                        Text(hint).foregroundStyle(.secondary).padding(10).allowsHitTesting(false)
                    }
                }
            Text(
                tr(
                    "发送给 Codex：消息、当前图片和近期对话。",
                    en: "Send shares your message, current image and recent chat with Codex.",
                    fr: "Codex reçoit le message, l’image jointe et les échanges récents.",
                    es: "Codex recibe el mensaje, la imagen adjunta y el chat reciente.",
                    pt: "O Codex recebe a mensagem, a imagem anexada e a conversa recente.", in: lang
                )
            ).font(.caption)
            HStack {
                Text(verbatim: "Codex · \(Chat.model) · \(Chat.effort)").font(.caption)
                Spacer()
                if chat.sending {
                    Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: lang)) {
                        chat.cancel()
                    }.keyboardShortcut(.cancelAction)
                } else {
                    Button {
                        chat.send(settings: settings)
                    } label: {
                        Label(
                            tr("发送", en: "Send", fr: "Envoyer", es: "Enviar", pt: "Enviar", in: lang),
                            systemImage: "arrow.up.circle.fill")
                    }.keyboardShortcut(.return, modifiers: .command).disabled(!chat.canSend)
                }
            }
        }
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
                                "共享屏幕时，此窗口可能可见。",
                                en: "This window may be visible when sharing your screen.",
                                fr: "Cette fenêtre peut apparaître lors du partage d’écran.",
                                es: "La ventana puede verse al compartir pantalla.",
                                pt: "Esta janela pode aparecer no compartilhamento de tela.",
                                in: lang)
                        ).foregroundStyle(.secondary).padding(8)
                    }
                    ForEach(chat.history) { exchange in
                        VStack(alignment: .trailing) {
                            if let image = exchange.preview {
                                Image(decorative: image, scale: 2).resizable().scaledToFit().frame(maxHeight: 95)
                            }
                            Text(verbatim: exchange.question).textSelection(.enabled)
                        }.padding(10).background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        RichAnswer(text: exchange.answer, lang: lang).textSelection(.enabled)
                        CopyButton(text: exchange.answer, lang: lang)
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
}
