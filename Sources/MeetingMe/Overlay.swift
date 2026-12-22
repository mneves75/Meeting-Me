import SwiftUI

struct Block: Equatable {
    var language: String?
    var text: String
    static func parse(_ input: String) -> [Block] {
        var result = [Block](), rows = [String](), language: String?
        func flush() {
            if !rows.isEmpty { result.append(Block(language: language, text: rows.joined(separator: "\n"))) }
            rows.removeAll()
        }
        for line in input.components(separatedBy: "\n") {
            if line.clean.hasPrefix("```") {
                flush()
                language = language == nil ? String(line.clean.dropFirst(3)).clean : nil
            } else {
                rows.append(line)
            }
        }
        flush()
        return result
    }
}
struct CopyButton: View {
    let text: String
    var lang: AppLanguage = L10n.current
    @State private var copied = false
    var body: some View {
        Button {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.4)); copied = false
            }
        } label: {
            Label(
                copied
                    ? tr("已复制", en: "Copied", fr: "Copié", es: "Copiado", pt: "Copiado", in: lang)
                    : tr("复制", en: "Copy", fr: "Copier", es: "Copiar", pt: "Copiar", in: lang),
                systemImage: copied ? "checkmark" : "doc.on.doc")
        }.buttonStyle(.plain).font(.caption)
    }
}
struct RichAnswer: View {
    let text: String
    var size: Double = 15
    var lang: AppLanguage = L10n.current
    static func codeFontSize(for size: Double) -> Double {
        max(10, (size * 0.82).rounded())
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(Block.parse(text).enumerated()), id: \.offset) { _, block in
                if let language = block.language {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(language.isEmpty ? tr("代码", en: "Code", fr: "Code", es: "Código", pt: "Código", in: lang) : language).font(.caption.monospaced().bold()); Spacer()
                            CopyButton(text: block.text, lang: lang)
                        }
                        Divider()
                        Text(verbatim: block.text)
                            .font(.system(size: Self.codeFontSize(for: size), design: .monospaced))
                            .lineSpacing(2)
                            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(
                                horizontal: false, vertical: true
                            ).textSelection(.enabled)
                    }.padding(12).background(Color.primary.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
                } else {
                    let rows = block.text.clean.components(separatedBy: "\n")
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, line in
                        let heading = line.hasPrefix("#")
                        let body = heading ? String(line.drop(while: { $0 == "#" })).clean : line
                        let display = body.hasPrefix("- ") ? "•  " + body.dropFirst(2) : body
                        Text(
                            (try? AttributedString(
                                markdown: display,
                                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                                ?? AttributedString(display)
                        )
                        .font(.system(size: heading ? size + 1 : size, weight: heading ? .semibold : .regular))
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            // Answers are untrusted text: a link in one may only open a web page.
            .environment(\.openURL, OpenURLAction { ResearchSource.isWebLink($0) ? .systemAction : .discarded })
    }
}
struct AnswerView: View {
    let reply: Reply
    var folder: URL?
    var size: Double = 15
    var lang: AppLanguage = L10n.current
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(reply.question).font(.headline).textSelection(.enabled); Spacer()
                CopyButton(text: reply.answer, lang: lang)
            }
            if let file = reply.image, let folder { SavedImage(url: folder.appendingPathComponent(file), lang: lang) }
            RichAnswer(text: reply.answer, size: size, lang: lang)
            if let citations = reply.ragCitations, !citations.isEmpty {
                RAGCitationsBadge(citations: citations, lang: lang)
            }
            if let sources = reply.webSources, !sources.isEmpty { ResearchSourceLinks(sources: sources, lang: lang) }
            Text(reply.model).font(.caption)
        }.padding(.vertical, 8)
    }
}
struct ModelQuickMenu: View {
    @ObservedObject var s: Session
    var body: some View {
        let l = s.lang
        let selected = s.settings.selectedRoute
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(tr("切换回答模型", en: "Switch Model", fr: "Changer de modèle", es: "Cambiar modelo", pt: "Trocar modelo", in: l))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    s.windows?.closePanelMenu()
                } label: {
                    Image(systemName: "xmark").font(.caption)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
            }
            Divider()
            let routes = s.settings.enabledRoutes
            let listHeight = min(260, CGFloat(max(1, routes.count)) * 40)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(routes) { r in
                        let active = r.id == selected
                        Button {
                            s.settings.preferredRoute = r.id
                            s.windows?.closePanelMenu()
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: active ? "checkmark" : "cpu")
                                    .font(.caption)
                                    .foregroundStyle(active ? Color.jade : .secondary)
                                    .frame(width: 14)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 4) {
                                        Text(r.provider.title(in: l))
                                            .font(.caption.weight(.semibold))
                                        if r.provider.supportsWebSearch {
                                            Image(systemName: "globe")
                                                .font(.caption2)
                                                .foregroundStyle(.blue)
                                        }
                                    }
                                    Text(r.model)
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 6)
                            .background(
                                active ? Color.jade.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: listHeight)
        }
        .padding(12)
        .frame(width: 268)
        .background(.white, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.black.opacity(0.15)))
        .foregroundStyle(.black).tint(.black).environment(\.colorScheme, .light)
    }
}

struct AskBar: View {
    @ObservedObject var s: Session
    var inPanel = false
    var body: some View {
        let l = s.lang
        VStack(spacing: 7) {
            if s.busy {
                HStack {
                    ProgressView().controlSize(.small); Text(s.progress).font(.caption); Spacer()
                    Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: l)) { s.cancelQuestion() }
                }
            }
            HStack {
                Button {
                    s.windows?.toggleModelMenu(inPanel: inPanel)
                } label: {
                    HStack(spacing: 4) {
                        Text(
                            s.settings.enabledRoutes.first { $0.id == s.settings.selectedRoute }?.model
                                ?? tr("选择模型", en: "Model", fr: "Modèle", es: "Modelo", pt: "Modelo", in: l)
                        )
                        .lineLimit(1)
                        .truncationMode(.middle)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: 140, alignment: .leading)
                .disabled(s.busy || s.settings.enabledRoutes.isEmpty)
                TextField(
                    (inPanel && s.settings.zeroFocus)
                        ? tr("零焦点已锁定（按 ⌃⌥F 输入或用手机端）", en: "Zero-Focus locked (⌃⌥F to type or use Companion)", fr: "Zero-Focus verrouillé (⌃⌥F ou Companion)", es: "Zero-Focus bloqueado (⌃⌥F o Companion)", pt: "Zero-Focus ativo (⌃⌥F p/ digitar ou use Companion)", in: l)
                        : tr("结合会议内容提问…", en: "Ask about the meeting...", fr: "Poser une question sur la réunion…", es: "Pregunta sobre la reunión…", pt: "Pergunte sobre a apresentação...", in: l),
                    text: $s.question, axis: .vertical
                ).lineLimit(1...4).textFieldStyle(.plain)
                    .disabled(inPanel && s.settings.zeroFocus)
                    .onSubmit { s.ask(.chat) }
                Button {
                    s.ask(.chat)
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }.buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: .command).disabled(s.busy || s.question.clean.isEmpty)
                    .accessibilityLabel(tr("发送 ⌘↩", en: "Send ⌘↩", fr: "Envoyer ⌘↩", es: "Enviar ⌘↩", pt: "Enviar ⌘↩", in: l))
            }.padding(10).background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 11))
        }
    }
}
struct SavedImage: View {
    let url: URL
    var lang: AppLanguage = L10n.current
    @State private var image: NSImage?
    @State private var large = false
    var body: some View {
        Group {
            if let image {
                Button {
                    large.toggle()
                } label: {
                    Image(nsImage: image).resizable().scaledToFit().frame(
                        maxWidth: large ? .infinity : 210, maxHeight: large ? 700 : 125
                    ).clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain).accessibilityLabel(tr("点击展开或收起已发送截图", en: "Click to expand or collapse screenshot", fr: "Cliquer pour agrandir ou réduire la capture", es: "Haz clic para ampliar o contraer la captura", pt: "Clique para expandir ou recolher a captura de tela", in: lang))
            } else {
                Text(tr("正在读取截图…", en: "Loading screenshot...", fr: "Chargement de la capture…", es: "Cargando captura…", pt: "Carregando captura de tela…", in: lang)).font(.caption)
            }
        }.task(id: url) { image = NSImage(contentsOf: url) }
    }
}
