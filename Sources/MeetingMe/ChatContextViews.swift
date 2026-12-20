import MeetingMeRAG
import SwiftUI

struct ChatContextBar: View {
    let chat: Chat
    let settings: Settings
    @ObservedObject var session: Session
    @ObservedObject var rag: RAGCoordinator
    @State private var showWindowPicker = false
    @State private var chatWindows = [ShareableWindowInfo]()

    init(chat: Chat, settings: Settings, session: Session) {
        self.chat = chat
        self.settings = settings
        self._session = ObservedObject(wrappedValue: session)
        self._rag = ObservedObject(wrappedValue: session.rag)
    }

    private var lang: AppLanguage { settings.resolvedLanguage }
    private var ragReady: Bool { settings.ragModuleEnabled && settings.ragEmbeddingModel.backend.isLocal }
    private var ragHelp: String {
        let l = lang
        if !settings.ragModuleEnabled {
            return tr(
                "Ative o módulo RAG em Configurações → Geral.",
                en: "Enable the RAG module in Settings → General.",
                fr: "Active le module RAG dans Réglages → Général.",
                es: "Activa el módulo RAG en Ajustes → General.",
                pt: "Ative o módulo RAG em Configurações → Geral.",
                in: l)
        }
        if !settings.ragEmbeddingModel.backend.isLocal {
            return tr(
                "O RAG do chat usa apenas embeddings locais (Local GGUF ou Ollama). Escolha um modelo local em Configurações → Documentos.",
                en: "Chat RAG uses only local embeddings (Local GGUF or Ollama). Choose a local embedding model in Settings → Documents.",
                fr: "Le RAG du chat utilise uniquement des embeddings locaux (Local GGUF ou Ollama). Choisis un modèle local dans Réglages → Documents.",
                es: "El RAG del chat usa solo embeddings locales (Local GGUF u Ollama). Elige un modelo local en Ajustes → Documentos.",
                pt: "O RAG do chat usa apenas embeddings locais (Local GGUF ou Ollama). Escolha um modelo local em Configurações → Documentos.",
                in: l)
        }
        return tr(
            "Manualmente escolha um projeto RAG local indexado; o chat usa embeddings locais e rerank embutido, e os trechos só acompanham esta mensagem.",
            en: "Manually pick one indexed local RAG project; chat uses local embeddings and built-in reranking, and excerpts are sent only with this message.",
            fr: "Choisis manuellement un projet RAG local indexé ; le chat utilise des embeddings locaux et le rerank intégré, et les extraits n'accompagnent que ce message.",
            es: "Elige manualmente un proyecto RAG local indexado; el chat usa embeddings locales y rerank integrado, y los fragmentos solo acompañan este mensaje.",
            pt: "Escolha manualmente um projeto RAG local indexado; o chat usa embeddings locais e rerank embutido, e os trechos acompanham apenas esta mensagem.",
            in: l)
    }

    var body: some View {
        let l = lang
        HStack(spacing: 6) {
            Button {
                captureRegion()
            } label: {
                chip(
                    tr("框选", en: "Region", fr: "Zone", es: "Región", pt: "Região", in: l),
                    icon: "viewfinder", active: false)
            }
            .buttonStyle(.plain)
            .disabled(chat.sending || session.windows == nil)
            .help(
                tr(
                    "手动框选屏幕区域并作为图片附加到本条消息。",
                    en: "Manually select a screen region and attach it as an image to this message.",
                    fr: "Sélectionne manuellement une zone d'écran et joins-la comme image à ce message.",
                    es: "Selecciona manualmente una región de pantalla y adjúntala como imagen a este mensaje.",
                    pt: "Selecione manualmente uma região da tela e anexe como imagem a esta mensagem.",
                    in: l))

            Button {
                showWindowPicker.toggle()
                if showWindowPicker { Task { await refreshChatWindows() } }
            } label: {
                chip(
                    tr("窗口", en: "Window", fr: "Fenêtre", es: "Ventana", pt: "Janela", in: l),
                    icon: "macwindow", active: false)
            }
            .buttonStyle(.plain)
            .disabled(chat.sending)
            .help(
                tr(
                    "手动选择另一个应用的窗口并作为图片附加到本条消息。",
                    en: "Manually pick another app's window and attach it as an image to this message.",
                    fr: "Choisis manuellement la fenêtre d'une autre application et joins-la comme image à ce message.",
                    es: "Elige manualmente la ventana de otra aplicación y adjúntala como imagen a este mensaje.",
                    pt: "Escolha manualmente a janela de outro aplicativo e anexe como imagem a esta mensagem.",
                    in: l))
            .popover(isPresented: $showWindowPicker, arrowEdge: .bottom) {
                windowPicker
            }

            Menu {
                Button {
                    chat.selectRAGProject(id: nil, name: "")
                } label: {
                    Label(
                        tr("关闭", en: "Off", fr: "Désactivé", es: "Desactivado", pt: "Desligado", in: l),
                        systemImage: chat.ragProjectID == nil ? "checkmark" : "xmark")
                }
                if rag.projects.isEmpty {
                    Text(
                        tr(
                            "没有已建库的项目", en: "No indexed projects", fr: "Aucun projet indexé",
                            es: "No hay proyectos indexados", pt: "Nenhum projeto indexado", in: l)
                    ).foregroundStyle(.secondary)
                }
                ForEach(rag.projects) { project in
                    let ready = (rag.statuses[project.id]?.chunkCount ?? 0) > 0
                    let active = chat.ragProjectID == project.id
                    Button {
                        chat.selectRAGProject(id: project.id, name: project.name)
                    } label: {
                        Label(
                            ready ? project.name : project.name + " · " + tr(
                                "未建库", en: "Not indexed", fr: "Non indexé", es: "Sin índice", pt: "Não indexado",
                                in: l),
                            systemImage: active ? "checkmark" : "folder")
                    }
                    .disabled(!ready)
                }
            } label: {
                let active = chat.ragProjectID != nil
                chip(
                    active && !chat.ragProjectName.clean.isEmpty
                        ? "RAG · \(chat.ragProjectName.clean)"
                        : tr("知识库", en: "RAG", fr: "RAG", es: "RAG", pt: "RAG", in: l),
                    icon: "books.vertical", active: active)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(chat.sending || !ragReady)
            .help(ragHelp)

            Button {
                chat.setTranscriptContext(!chat.includeTranscript, meetingID: session.meeting?.id)
            } label: {
                let count = session.lines.filter { !$0.text.clean.isEmpty }.count
                chip(
                    chat.includeTranscript
                        ? tr("转录", en: "Transcript", fr: "Transcription", es: "Transcripción", pt: "Transcrição", in: l)
                            + " · \(count)"
                        : tr("转录", en: "Transcript", fr: "Transcription", es: "Transcripción", pt: "Transcrição", in: l),
                    icon: "captions.bubble", active: chat.includeTranscript)
            }
            .buttonStyle(.plain)
            .disabled(chat.sending || session.meeting?.id == nil || session.lines.isEmpty)
            .help(
                tr(
                    "手动附带最近 24 行、最多 8,000 字的转录节选到本条消息。",
                    en: "Manually attach up to the last 24 transcript lines (max 8,000 characters) to this message.",
                    fr: "Joindre manuellement les 24 dernières lignes de transcription (8 000 caractères max.) à ce message.",
                    es: "Adjunta manualmente hasta las últimas 24 líneas de transcripción (máx. 8.000 caracteres) a este mensaje.",
                    pt: "Anexe manualmente até as últimas 24 linhas transcritas (máx. 8.000 caracteres) a esta mensagem.",
                    in: l))
            Spacer(minLength: 0)
        }
        .onAppear {
            if ragReady { session.rag.refresh(settings: settings) }
            chat.validateTranscriptContext(meetingID: session.meeting?.id)
            if !ragReady { chat.selectRAGProject(id: nil, name: "") }
        }
        .onChange(of: session.meeting?.id) { _, newID in
            chat.validateTranscriptContext(meetingID: newID)
        }
        .onChange(of: ragReady) { _, ready in
            if !ready { chat.selectRAGProject(id: nil, name: "") }
        }
    }

    private func chip(_ title: String, icon: String, active: Bool) -> some View {
        Label(title, systemImage: active ? "checkmark.circle.fill" : icon)
            .font(.caption)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                active ? Color.jade.opacity(0.24) : Color.primary.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 7)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7).stroke(active ? Color.jade.opacity(0.72) : Color.clear)
            )
            .contentShape(Rectangle())
    }

    private var windowPicker: some View {
        let l = lang
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(
                    tr("选择窗口", en: "Choose Window", fr: "Choisir une fenêtre", es: "Elegir ventana", pt: "Escolher janela", in: l)
                )
                .font(.caption.weight(.semibold))
                Spacer()
                Button(tr("刷新", en: "Refresh", fr: "Actualiser", es: "Refrescar", pt: "Atualizar", in: l)) {
                    Task { await refreshChatWindows() }
                }
                .controlSize(.mini)
            }
            Divider()
            if chatWindows.isEmpty {
                Text(
                    tr(
                        "未检测到可用窗口", en: "No shareable windows found", fr: "Aucune fenêtre disponible",
                        es: "No hay ventanas disponibles", pt: "Nenhuma janela disponível", in: l)
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(chatWindows.prefix(12)) { window in
                            Button {
                                captureWindow(window)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "macwindow").font(.caption)
                                    Text(window.displayLabel)
                                        .font(.caption)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    Spacer()
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 170)
            }
        }
        .padding(10)
        .frame(width: 290)
    }

    private func refreshChatWindows() async {
        do {
            chatWindows = try await ScreenWatcher.listWindows()
        } catch {
            chat.report(error.localizedDescription)
        }
    }

    private func captureRegion() {
        guard let windows = session.windows else { return }
        let settings = self.settings
        let l = lang
        windows.pickChatRegion { capture in
            chat.captureImage(origin: .region, lang: l) {
                try await ScreenShot.capture(
                    settings, overlay: capture.display, region: capture.rect, screen: capture.size)
            }
        }
    }

    private func captureWindow(_ info: ShareableWindowInfo) {
        showWindowPicker = false
        let settings = self.settings
        let l = lang
        chat.captureImage(origin: .window(info.displayLabel), lang: l) {
            try await ScreenShot.captureWindow(info.id, settings: settings)
        }
    }
}

struct ChatPresetBar: View {
    let chat: Chat
    let lang: AppLanguage

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(ChatPreset.allCases) { preset in
                    Button {
                        chat.applyPreset(preset, lang: lang)
                    } label: {
                        Text(preset.title(in: lang))
                            .font(.caption)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(chat.sending)
                    .help(preset.prompt(in: lang))
                }
            }
        }
    }
}

struct ChatImageStrip: View {
    let chat: Chat
    let lang: AppLanguage

    var body: some View {
        if !chat.images.isEmpty || chat.preparing {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 8) {
                    if chat.preparing {
                        VStack(spacing: 4) {
                            ProgressView().controlSize(.small)
                            Text(
                                tr(
                                    "正在准备图片…", en: "Preparing image...", fr: "Préparation de l’image…",
                                    es: "Preparando imagen…", pt: "Preparando imagem…", in: lang)
                            )
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                        .frame(width: 78, height: 66)
                    }
                    ForEach(Array(chat.images.enumerated()), id: \.element.id) { index, image in
                        VStack(alignment: .leading, spacing: 3) {
                            ZStack(alignment: .topTrailing) {
                                Image(decorative: image.preview, scale: 1)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: 100, maxHeight: 54)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                Button {
                                    chat.removeImage(at: index)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                }
                                .buttonStyle(.plain)
                                .disabled(chat.sending)
                                .accessibilityLabel(
                                    tr("移除图片", en: "Remove image", fr: "Retirer l’image", es: "Quitar imagen", pt: "Remover imagem", in: lang))
                                .offset(x: 4, y: -4)
                            }
                            Text(image.origin.label(in: lang))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .frame(maxWidth: 108, alignment: .leading)
                        }
                    }
                }
            }
        }
    }
}
