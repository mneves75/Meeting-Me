import SwiftUI

enum CaptionMetrics {
    static func row(_ size: Double) -> CGFloat { ceil(size * 1.48) }
    static func height(_ s: Settings, subtitles: Bool = false) -> CGFloat {
        let fontSize = s.effectiveFontSize(subtitles: subtitles)
        let sourceLines = s.effectiveLines(subtitles: subtitles)
        let targetLines = s.effectiveTranslatedLines(subtitles: subtitles)
        let showTarget = s.windowTranslation && targetLines > 0 && s.translator != .off
        let source = row(fontSize) * CGFloat(sourceLines)
        let target = showTarget ? row(fontSize) * CGFloat(targetLines) : 0
        return source + target + (source > 0 && target > 0 ? 8 : 0)
    }
    /// Keeps a floating panel or window strictly inside the visible screen bounds
    /// even when resized taller/wider or restored from a disconnected display.
    static func clampedFrame(
        _ frame: NSRect,
        targetHeight: CGFloat? = nil,
        minWidth: CGFloat = 330,
        visibleFrame: NSRect
    ) -> NSRect {
        guard visibleFrame.width > 0, visibleFrame.height > 0 else { return frame }
        let margin: CGFloat = 8
        let maxW = max(minWidth, visibleFrame.width - margin * 2)
        let maxH = max(80, visibleFrame.height - margin * 2)
        let width = min(max(minWidth, frame.width), maxW)
        let rawHeight = targetHeight ?? frame.height
        let height = min(max(80, rawHeight), maxH)
        if frame.intersects(visibleFrame) {
            let anchoredY = targetHeight != nil ? (frame.maxY - height) : frame.origin.y
            let x = min(max(visibleFrame.minX + margin, frame.origin.x), visibleFrame.maxX - width - margin)
            let y = min(max(visibleFrame.minY + margin, anchoredY), visibleFrame.maxY - height - margin)
            return NSRect(x: x, y: y, width: width, height: height)
        }
        return NSRect(
            x: visibleFrame.midX - width / 2,
            y: visibleFrame.midY - height / 2,
            width: width,
            height: height)
    }
}

/// Each caption area owns an independent scroll position. Follow the live
/// edge only while the reader is at the bottom, including after text reflow.
struct CaptionHistory: NSViewRepresentable {
    let content: String, size: Double, light: Bool
    final class Scroll: NSScrollView {
        let text = NSTextView()
        var last = "", width: CGFloat = 0, size: Double = 0, light = false
        /// What the text storage holds. `last` can be newer while the view has no width yet.
        private var shown = ""
        /// The UTF-8 offset up to which both strings agree, backed up to a space or line break so that no
        /// character is split. Live captions change only at the end of a transcript that can be hours long.
        static func unchangedPrefix(_ a: String, _ b: String) -> Int {
            var a = a, b = b
            return a.withUTF8 { a in
                b.withUTF8 { b in
                    var end = zip(a, b).prefix { $0 == $1 }.count
                    if end == a.count && end == b.count { return end }
                    while end > 0, a[end - 1] != 0x20, a[end - 1] != 0x0A { end -= 1 }
                    return end
                }
            }
        }
        override func layout() {
            super.layout()
            if abs(contentSize.width - width) > 0.5 { refresh(last, size, light, force: true) }
        }
        func refresh(_ value: String, _ fontSize: Double, _ isLight: Bool, force: Bool = false) {
            guard fontSize > 0, contentSize.width > 1 else { return }
            guard force || value != last || fontSize != size || isLight != light else { return }
            let old = contentView.bounds
            let follow = text.frame.height - old.maxY < 5 || last.isEmpty
            let selection = text.selectedRange()
            let style = NSMutableParagraphStyle()
            style.minimumLineHeight = CaptionMetrics.row(fontSize);
            style.maximumLineHeight = style.minimumLineHeight
            style.lineBreakMode = .byWordWrapping
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: fontSize),
                .foregroundColor: isLight ? NSColor.black : NSColor.white, .paragraphStyle: style,
            ]
            let restyle = size != fontSize || light != isLight
            width = contentSize.width; size = fontSize; light = isLight
            if let storage = text.textStorage {
                let kept = restyle ? 0 : Self.unchangedPrefix(shown, value)
                let replaced = shown.utf8.dropFirst(kept), added = value.utf8.dropFirst(kept)
                let length = Substring(replaced).utf16.count
                storage.replaceCharacters(
                    in: NSRange(location: storage.length - length, length: length),
                    with: NSAttributedString(string: String(Substring(added)), attributes: attrs))
                shown = value
                if NSMaxRange(selection) <= storage.length { text.setSelectedRange(selection) }
            }
            last = value
            guard let container = text.textContainer, let layout = text.layoutManager else { return }
            // Assigning the same size still discards the layout of the whole transcript.
            if container.containerSize.width != width {
                container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
            }
            layout.ensureLayout(for: container)
            let height = max(contentSize.height, ceil(layout.usedRect(for: container).height))
            text.setFrameSize(NSSize(width: width, height: height))
            let end = max(0, height - contentSize.height)
            contentView.scroll(to: NSPoint(x: 0, y: follow ? end : min(end, max(0, old.minY))))
            reflectScrolledClipView(contentView)
        }
    }
    func makeNSView(context: Context) -> Scroll { makeScroll() }
    func makeScroll() -> Scroll {
        let scroll = Scroll()
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true;
        scroll.scrollerStyle = .overlay
        let text = scroll.text
        text.isEditable = false; text.isSelectable = true; text.drawsBackground = false;
        text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding = 0; text.textContainer?.widthTracksTextView = false
        text.isHorizontallyResizable = false; text.isVerticallyResizable = true; text.usesFindBar = true
        scroll.documentView = text
        return scroll
    }
    func updateNSView(_ scroll: Scroll, context: Context) {
        if scroll.contentSize.width <= 1 {
            scroll.last = content; scroll.size = size; scroll.light = light
        } else {
            scroll.refresh(content, size, light)
        }
    }
}
struct CaptionAreas: View {
    @ObservedObject var s: Session
    var subtitles = false
    var body: some View {
        let l = s.lang
        let fontSize = s.settings.effectiveFontSize(subtitles: subtitles)
        let sourceLines = s.settings.effectiveLines(subtitles: subtitles)
        let targetLines = s.settings.effectiveTranslatedLines(subtitles: subtitles)
        let showTarget = s.settings.windowTranslation && targetLines > 0 && s.settings.translator != .off
        VStack(spacing: 8) {
            if sourceLines > 0 {
                let text = s.sourceText
                CaptionHistory(
                    content: text.isEmpty ? tr("正在听…", en: "Listening...", fr: "Écoute…", es: "Escuchando…", pt: "Ouvindo…", in: l) : text,
                    size: fontSize, light: s.settings.light
                )
                .frame(height: CaptionMetrics.row(fontSize) * CGFloat(sourceLines))
            }
            if showTarget {
                let text = s.targetText
                CaptionHistory(
                    content: text.isEmpty ? tr("等待译文…", en: "Waiting for translation...", fr: "En attente de traduction…", es: "Esperando traducción…", pt: "Aguardando tradução…", in: l) : text,
                    size: fontSize, light: s.settings.light
                )
                .frame(height: CaptionMetrics.row(fontSize) * CGFloat(targetLines))
            }
        }.frame(height: CaptionMetrics.height(s.settings, subtitles: subtitles))
    }
}
struct DragRegion: NSViewRepresentable {
    final class Handle: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var acceptsFirstResponder: Bool { false }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}
struct HoverButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
    struct Face: View {
        let configuration: ButtonStyleConfiguration
        @State private var hover = false
        @Environment(\.isEnabled) var enabled
        var body: some View {
            configuration.label.padding(.horizontal, 5).frame(minHeight: 25)
                .background(
                    Color.primary.opacity(configuration.isPressed ? 0.25 : hover ? 0.17 : 0.055),
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(hover ? 0.42 : 0)))
                .contentShape(Rectangle()).onHover { hover = $0 }.opacity(enabled ? 1 : 0.52)
        }
    }
}
struct PanelSurface: ViewModifier {
    let settings: Settings
    var backgroundOpacity: Double? = nil
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let opacity = reduceTransparency ? 1 : (backgroundOpacity ?? settings.opacity)
        let shape = RoundedRectangle(cornerRadius: 17)
        let fill = settings.light ? Color.white : Color(red: 0.055, green: 0.079, blue: 0.105)
        content.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(fill.opacity(opacity), in: shape)
            .overlay {
                if opacity > 0 { shape.stroke(Color.primary.opacity(0.19)) }
            }
            .foregroundStyle(settings.light ? Color.black : .white).tint(settings.light ? Color.black : .white)
            .environment(\.colorScheme, settings.light ? .light : .dark)
    }
}
struct MicChoice: View {
    @ObservedObject var s: Session
    var body: some View {
        let l = s.lang
        if s.offerMicSwitch {
            HStack {
                Text(tr("麦克风无声，切换采集？", en: "No mic audio. Switch capture?", fr: "Micro muet. Changer de capture ?", es: "Micrófono sin audio. ¿Cambiar captura?", pt: "Sem áudio do microfone. Trocar a captura?", in: l)).lineLimit(1)
                Button(tr("切换", en: "Switch", fr: "Changer", es: "Cambiar", pt: "Trocar", in: l)) { s.switchMicrophone() }
                Button(tr("保持", en: "Keep", fr: "Garder", es: "Mantener", pt: "Manter", in: l)) { s.keepMicrophone() }
            }.font(.caption).buttonStyle(HoverButton())
        }
    }
}
struct AutoStopBanner: View {
    @ObservedObject var s: Session
    var body: some View {
        let l = s.lang
        if let seconds = s.autoStopRemaining {
            HStack(spacing: 8) {
                Image(systemName: "clock.badge.exclamationmark")
                Text(
                    tr(
                        "长时间未操作，\(seconds) 秒后自动结束",
                        en: "Inactive — ending in \(seconds)s",
                        fr: "Inactif — fin dans \(seconds) s",
                        es: "Inactivo — cierra en \(seconds) s",
                        pt: "Sem atividade · Encerrando em \(seconds) s",
                        in: l)
                ).lineLimit(1).monospacedDigit()
                Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: l)) { s.cancelAutoStop() }
            }.font(.caption).buttonStyle(HoverButton())
        }
    }
}
struct PanelHeader: View {
    @ObservedObject var s: Session
    let compact: Bool
    var body: some View {
        let l = s.lang
        HStack(spacing: 4) {
            HStack(spacing: 8) {
                if !compact {
                    Circle().fill(.red).frame(width: 7, height: 7)
                    MeetingClock(meters: s.meters)
                    ForEach(s.settings.mode.sources, id: \.self) { src in
                        Image(systemName: src == .mic ? "mic" : "speaker.wave.2")
                        LevelCapsule(meters: s.meters, source: src)
                    }
                }
                if !s.silent.isEmpty {
                    Text(
                        s.silent.count > 1
                            ? tr("两路无声", en: "Both silent", fr: "Deux pistes muettes", es: "Ambas mudas", pt: "Ambos em silêncio", in: l)
                            : (s.silent.first?.label(in: l) ?? "") + tr("无声", en: " silent", fr: " muet", es: " sin audio", pt: " em silêncio", in: l)
                    ).font(.caption).lineLimit(1).fixedSize()
                } else if s.passThrough {
                    Text(tr("直通", en: "Pass", fr: "Clic", es: "Paso", pt: "Repassar", in: l)).font(.caption)
                } else if compact && !s.banner.isEmpty {
                    Text(s.banner).font(.caption).lineLimit(1)
                }
                Spacer(minLength: 5)
                Image(systemName: "line.3.horizontal").font(.caption)
                Spacer(minLength: 5)
            }.frame(maxWidth: .infinity, minHeight: 26).overlay(DragRegion())
            if !compact {
                Button {
                    s.settings.stealth.toggle()
                } label: {
                    Label(
                        s.settings.stealth
                            ? tr("隐身模式", en: "Stealth", fr: "Discret", es: "Oculto", pt: "Discreto", in: l)
                            : tr("正常模式", en: "Normal", fr: "Normal", es: "Normal", pt: "Normal", in: l),
                        systemImage: s.settings.stealth ? "eye.slash" : "eye")
                }
                Button {
                    s.windows?.setPassThrough(!s.passThrough)
                } label: {
                    Image(systemName: "cursorarrow")
                }.accessibilityLabel(tr("鼠标直通", en: "Click-Through", fr: "Clic traversant", es: "Paso de clic", pt: "Clique atravessante", in: l))
                Button {
                    s.windows?.toggleZeroFocus()
                } label: {
                    Image(systemName: s.settings.zeroFocus ? "lock.shield.fill" : "lock.open")
                        .foregroundStyle(s.settings.zeroFocus ? (s.settings.light ? Color.jade : Color.mintInk) : .primary)
                }.accessibilityLabel(tr("切换零焦点模式", en: "Toggle Zero-Focus", fr: "Basculer Zero-Focus", es: "Alternar Zero-Focus", pt: "Alternar Zero-Focus (impede perder foco do navegador)", in: l))
            }
            Button {
                s.toggleTranslation()
            } label: {
                Image(systemName: s.settings.translationVisible ? "captions.bubble.fill" : "captions.bubble")
            }.accessibilityLabel(tr("切换翻译", en: "Toggle Translation", fr: "Basculer la traduction", es: "Alternar traducción", pt: "Alternar tradução", in: l))
            Button {
                s.windows?.hideBriefly()
            } label: {
                Image(systemName: "timer")
            }.accessibilityLabel(tr("限时隐藏", en: "Hide Briefly", fr: "Masquer brièvement", es: "Ocultar brevemente", pt: "Ocultar por instantes", in: l))
            Button {
                s.windows?.togglePanelMenu()
            } label: {
                Image(systemName: "slider.horizontal.3")
            }.accessibilityLabel(tr("小窗设置", en: "Panel Settings", fr: "Réglages de la fenêtre", es: "Ajustes del panel", pt: "Ajustes do painel", in: l))
            if !compact {
                Button {
                    s.windows?.toggleHidden()
                } label: {
                    Image(systemName: "minus")
                }.accessibilityLabel(tr("隐藏", en: "Hide", fr: "Masquer", es: "Ocultar", pt: "Ocultar", in: l))
            }
            Button(
                s.changing
                    ? (s.savingCurrentMeeting
                        ? tr("保存中", en: "Saving", fr: "Enreg.", es: "Guard.", pt: "Salvando", in: l)
                        : tr("停止中", en: "Stopping", fr: "Arrêt", es: "Parando", pt: "Parando", in: l))
                    : tr("结束", en: "End", fr: "Fin", es: "Fin", pt: "Encerrar", in: l)
            ) { Task { await s.stop() } }.disabled(s.changing)
        }.buttonStyle(HoverButton()).font(.callout)
    }
}
struct PanelMenu: View {
    @ObservedObject var s: Session
    var body: some View {
        let l = s.lang
        let isSubtitles = s.settings.subtitles
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(
                    isSubtitles
                        ? tr("字幕设置", en: "Captions Settings", fr: "Réglages sous-titres", es: "Ajustes de subtítulos", pt: "Ajustes de legendas", in: l)
                        : tr("会议小窗设置", en: "Meeting Panel Settings", fr: "Réglages réunion", es: "Ajustes de reunión", pt: "Ajustes do painel da reunião", in: l)
                ).font(.headline)
                Spacer()
                Button(tr("主窗口", en: "Main Window", fr: "Fenêtre principale", es: "Ventana principal", pt: "Janela principal", in: l)) { s.windows?.showMain() }
                Button {
                    s.windows?.closePanelMenu()
                } label: {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel(tr("关闭设置", en: "Close Settings", fr: "Fermer les réglages", es: "Cerrar ajustes", pt: "Fechar ajustes", in: l)).keyboardShortcut(.escape, modifiers: [])
            }
            Divider()
            PanelControls(s: s, scope: isSubtitles ? .subtitles : .meeting)
        }.padding(16).frame(width: 320)
            .background(.white, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.black.opacity(0.15)))
            .foregroundStyle(.black).tint(.black).environment(\.colorScheme, .light)
    }
}
struct SubtitleOverlay: View {
    @ObservedObject var s: Session
    var body: some View {
        VStack(spacing: 5) {
            PanelHeader(s: s, compact: true); MicChoice(s: s); AutoStopBanner(s: s); CaptionAreas(s: s, subtitles: true)
        }
        .modifier(PanelSurface(settings: s.settings))
    }
}
struct Overlay: View {
    @ObservedObject var s: Session
    @State private var hint = ""
    var body: some View {
        let l = s.lang
        VStack(alignment: .leading, spacing: 7) {
            PanelHeader(s: s, compact: false)
            MicChoice(s: s)
            AutoStopBanner(s: s)
            CaptionAreas(s: s, subtitles: false)
            Divider()
            HStack(spacing: 2.5) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2.5) {
                        ForEach(Action.meeting, id: \.self) { a in
                            Button {
                                s.ask(a)
                            } label: {
                                Text(a.buttonTitle(in: l)).lineLimit(1).fixedSize()
                            }.disabled(s.busy || s.changing)
                                .accessibilityLabel(a.title(in: l))
                                .accessibilityHint(Shortcut.label(a, s.settings, in: l))
                                .help(a == .webResearch ? Self.webResearchNote(in: l) : a.title(in: l))
                        }
                    }
                }
                Button {
                    s.toggleWebSearch()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "globe")
                        Text(tr("联网", en: "Web", fr: "Web", es: "Web", pt: "Web", in: l)).lineLimit(1)
                    }
                    .foregroundStyle(s.webSearch ? (s.settings.light ? Color.jade : Color.mintInk) : .primary)
                    .padding(.horizontal, 5).frame(minHeight: 25)
                    .background(
                        s.webSearch ? Color.jade.opacity(s.settings.light ? 0.16 : 0.28) : Color.primary.opacity(0.055),
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6).stroke(
                            s.webSearch ? (s.settings.light ? Color.jade.opacity(0.7) : Color.mintInk.opacity(0.75)) : .clear,
                            lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(s.busy || s.changing)
                    .accessibilityLabel(tr("联网搜索", en: "Web Search", fr: "Recherche web", es: "Búsqueda web", pt: "Busca na web", in: l))
                    .onHover {
                        hint = $0
                            ? (s.webSearch
                                ? tr("联网搜索 · 已开启（点击关闭）", en: "Web Search · On (click to turn off)", fr: "Recherche web · Activée (cliquer pour couper)", es: "Búsqueda web · Activa (clic para desactivar)", pt: "Busca na web · Ativada (clique para desativar)", in: l)
                                : Self.webResearchNote(in: l))
                            : ""
                    }
                Button {
                    s.toggleConceptWatch()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: s.conceptWatchActive ? "lightbulb.fill" : "lightbulb")
                        Text(tr("哨兵", en: "Auto", fr: "Auto", es: "Auto", pt: "Auto", in: l)).lineLimit(1)
                    }
                    .foregroundStyle(s.conceptWatchActive ? (s.settings.light ? Color.jade : Color.mintInk) : .primary)
                    .padding(.horizontal, 5).frame(minHeight: 25)
                    .background(
                        s.conceptWatchActive ? Color.jade.opacity(s.settings.light ? 0.16 : 0.28) : Color.primary.opacity(0.055),
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6).stroke(
                            s.conceptWatchActive ? (s.settings.light ? Color.jade.opacity(0.7) : Color.mintInk.opacity(0.75)) : .clear,
                            lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(s.changing)
                    .accessibilityLabel(tr("自动概念哨兵", en: "Auto Concept Watch", fr: "Veille de concepts", es: "Vigilancia de conceptos", pt: "Monitor automático de conceitos", in: l))
                    .onHover {
                        hint = $0
                            ? (s.conceptWatchActive
                                ? tr("自动概念哨兵 · 已开启", en: "Auto Concepts · On", fr: "Auto Concepts · Activé", es: "Auto Conceptos · Activo", pt: "Conceitos automáticos · Ativo", in: l)
                                : tr("自动概念哨兵（检测新术语并弹出卡片）", en: "Auto Concepts (detects new terms and shows cards)", fr: "Auto Concepts (détecte les termes)", es: "Auto Conceptos (detecta términos)", pt: "Conceitos automáticos (exibe cards para termos novos)", in: l))
                            : ""
                    }
                HStack(spacing: 0) {
                    Button {
                        s.toggleScreenWatch()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: s.screenWatchActive ? "eye.fill" : "eye")
                            Text(tr("屏幕", en: "Screen", fr: "Écran", es: "Pantalla", pt: "Tela", in: l)).lineLimit(1)
                        }
                        .foregroundStyle(s.screenWatchActive ? (s.settings.light ? Color.jade : Color.mintInk) : .primary)
                        .padding(.leading, 5).padding(.trailing, 3).frame(minHeight: 25)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(s.changing)
                        .accessibilityLabel(tr("屏幕观察助手", en: "Screen Watch", fr: "Veille écran", es: "Vigilancia pantalla", pt: "Observação de tela (⌃⌥W)", in: l))
                        .onHover {
                            hint = $0
                                ? "\(tr("屏幕观察", en: "Screen Watch", fr: "Veille écran", es: "Vigilancia", pt: "Observação de tela", in: l)) · \(s.screenWatchPhase.label(in: l)) (⌃⌥W)"
                                : ""
                        }
                    Button {
                        s.windows?.toggleScreenWatchMenu()
                    } label: {
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(s.screenWatchActive ? (s.settings.light ? Color.jade : Color.mintInk) : .secondary)
                            .padding(.horizontal, 4).frame(minHeight: 25)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(s.changing)
                        .accessibilityLabel(tr("屏幕观察设置", en: "Screen Watch Menu", fr: "Menu veille écran", es: "Menú pantalla", pt: "Configurar alvo e perfil de tela", in: l))
                }
                .background(
                    s.screenWatchActive ? Color.jade.opacity(s.settings.light ? 0.16 : 0.28) : Color.primary.opacity(0.055),
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6).stroke(
                        s.screenWatchActive ? (s.settings.light ? Color.jade.opacity(0.7) : Color.mintInk.opacity(0.75)) : .clear,
                        lineWidth: 1)
                )
                if s.settings.ragModuleEnabled {
                    HStack(spacing: 0) {
                        Button {
                            s.toggleRAGSearch()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "books.vertical")
                                Text("RAG").lineLimit(1)
                            }
                            .foregroundStyle(s.ragSearch ? (s.settings.light ? Color.jade : Color.mintInk) : .primary)
                            .padding(.leading, 5).padding(.trailing, 3).frame(minHeight: 25)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(s.busy || s.changing)
                            .accessibilityLabel(tr("知识库 RAG 检索", en: "RAG Knowledge Search", fr: "Recherche RAG", es: "Búsqueda RAG", pt: "Busca na base de conhecimento (RAG)", in: l))
                            .onHover {
                                let target = s.rag.activeTargetSummary(settings: s.settings, in: l)
                                hint = $0
                                    ? (s.ragSearch
                                        ? tr("知识库 RAG · 已开启（\(target.isEmpty ? "未选项目" : target)，点击关闭）", en: "RAG · On (\(target.isEmpty ? "No project" : target), click to turn off)", fr: "RAG · Activé (\(target.isEmpty ? "Aucun projet" : target))", es: "RAG · Activo (\(target.isEmpty ? "Sin proyecto" : target))", pt: "RAG · Ativada (\(target.isEmpty ? "Nenhum projeto" : target), clique para desativar)", in: l)
                                        : tr("知识库 RAG（点击开启后提问才会查询本地文档）", en: "RAG Search (only queries local docs when enabled)", fr: "Recherche RAG (interroge les documents uniquement si activé)", es: "Búsqueda RAG (solo consulta documentos cuando está activo)", pt: "Busca RAG (só consulta documentos locais quando ativada)", in: l))
                                    : ""
                            }
                        Button {
                            s.windows?.toggleRAGMenu()
                        } label: {
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(s.ragSearch ? (s.settings.light ? Color.jade : Color.mintInk) : .secondary)
                                .padding(.horizontal, 4).frame(minHeight: 25)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(s.busy || s.changing)
                            .accessibilityLabel(tr("切换 RAG 项目", en: "Switch RAG Project", fr: "Changer de projet RAG", es: "Cambiar proyecto RAG", pt: "Trocar projeto RAG", in: l))
                    }
                    .background(
                        s.ragSearch ? Color.jade.opacity(s.settings.light ? 0.16 : 0.28) : Color.primary.opacity(0.055),
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6).stroke(
                            s.ragSearch ? (s.settings.light ? Color.jade.opacity(0.7) : Color.mintInk.opacity(0.75)) : .clear,
                            lineWidth: 1)
                    )
                }
                Spacer(minLength: 0)
                Divider().frame(height: 18)
                ForEach(Action.pictures, id: \.self) { a in
                    Button {
                        s.ask(a)
                    } label: {
                        Image(
                            systemName: a == .solve
                                ? "chevron.left.forwardslash.chevron.right"
                                : a == .bilingual
                                    ? "character.bubble"
                                    : a == .explainSlide
                                        ? "rectangle.and.text.magnifyingglass"
                                        : "camera")
                    }
                    .disabled(s.busy || s.changing).accessibilityLabel(a.title(in: l)).onHover {
                        hint = $0 ? a.title(in: l) + "  " + Shortcut.label(a, s.settings, in: l) : ""
                    }
                }
                Button {
                    s.windows?.selectRegion()
                } label: {
                    Image(systemName: "viewfinder")
                }.disabled(s.busy || s.changing).accessibilityLabel(Action.region.title(in: l)).onHover {
                    hint = $0 ? Action.region.title(in: l) + "  " + Shortcut.binding(3, s.settings).label(in: l) : ""
                }
                Button {
                    s.collapsed.toggle()
                } label: {
                    Image(systemName: s.collapsed ? "chevron.down" : "chevron.up")
                }
            }.font(.callout).buttonStyle(HoverButton())
                .overlay(alignment: .topTrailing) {
                    if !hint.isEmpty {
                        Text(hint).font(.caption).padding(5)
                            .background(
                                s.settings.light ? Color.white : .black, in: RoundedRectangle(cornerRadius: 5)
                            )
                            .offset(y: -28).allowsHitTesting(false)
                    }
                }
            if !s.collapsed {
                SlideCards(s: s).layoutPriority(1)
                if !s.slideTimeline.isEmpty {
                    SlideTimelineStrip(s: s)
                }
                if !s.conceptCards.isEmpty {
                    ConceptCardStrip(s: s)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(s.replies) { reply in
                                AnswerView(reply: reply, folder: s.meeting?.folder, size: s.settings.fontSize, lang: l).id(
                                    reply.id)
                                Divider()
                            }
                            if s.busy && (!s.streamingAnswer.isEmpty || !s.progress.isEmpty) {
                                StreamingReplyCardView(s: s)
                                    .id("live-streaming-reply")
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    // Answers stay reachable below tall slide cards.
                    .frame(minHeight: s.replies.isEmpty && !s.busy ? 0 : 72)
                    .onChange(of: s.replies.last?.id, initial: true) { _, id in
                        if let id { proxy.scrollTo(id, anchor: .top) }
                    }.onChange(of: s.streamingAnswer) { _, value in
                        if !value.isEmpty { proxy.scrollTo("live-streaming-reply", anchor: .bottom) }
                    }
                }
                if s.settings.asr == .nemo { PreparationView(model: s.preparation, lang: l) }
                if s.settings.asr.localModel != nil && !s.mlxStatus.isEmpty { Text(s.mlxStatus).font(.callout) }
                if !s.hyMTStatus.isEmpty { Text(s.hyMTStatus).font(.callout) }
                if !s.banner.isEmpty { Text(s.banner).font(.caption).lineLimit(2) }
                if let message = s.notices.last {
                    HStack(alignment: .top) {
                        Image(systemName: "exclamationmark.circle")
                        Text(message).font(.callout).lineLimit(3).textSelection(.enabled)
                        Spacer()
                        Button {
                            s.notices.removeAll { $0 == message }
                        } label: {
                            Image(systemName: "xmark")
                        }
                    }.buttonStyle(.plain)
                }
            }
            AskBar(s: s, inPanel: true)
        }.modifier(PanelSurface(settings: s.settings))
            .onChange(of: s.replies.count) { _, _ in s.collapsed = false }
            .onChange(of: s.notices.last) { _, value in if value != nil { s.collapsed = false } }

    }
}

extension Overlay {
    /// Unlike the research card, this asks about the discussion, so it needs the meeting.
    fileprivate static func webResearchNote(in l: AppLanguage) -> String {
        tr(
            "联网搜索正在讨论的内容。会发送会议字幕，失败时可能改用其他模型。",
            en: "Searches the web about the discussion. Sends the transcript and may try other models.",
            fr: "Recherche sur le web à propos de la discussion. Envoie la transcription et peut essayer d'autres modèles.",
            es: "Busca en la web sobre la conversación. Envía la transcripción y puede probar otros modelos.",
            pt: "Pesquisa na web sobre a conversa. Envia a transcrição e pode tentar outros modelos.", in: l)
    }
}

struct ScreenInsightCardView: View {
    @ObservedObject var s: Session
    let insight: ScreenInsight

    var body: some View {
        let l = s.lang
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.and.text.magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(s.settings.light ? Color.jade : Color.mintInk)
                Text(insight.headline)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(insight.lod.rawValue.uppercased())
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 4))
                if !s.screenInsightIsCurrent {
                    PreviousSlideLabel(lang: l)
                }
                Spacer(minLength: 4)
                Button {
                    s.researchScreenInsight()
                } label: {
                    Label(tr("深挖", en: "Deepen", fr: "Web", es: "Web", pt: "Aprofundar", in: l), systemImage: "globe")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
                Button {
                    s.dismissScreenInsight()
                } label: {
                    Image(systemName: "xmark").font(.caption2)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("关闭", en: "Dismiss", fr: "Fermer", es: "Cerrar", pt: "Silenciar", in: l))
            }
            ForEach(Array(insight.bullets.prefix(3).enumerated()), id: \.offset) { _, bullet in
                HStack(alignment: .top, spacing: 5) {
                    Text("•").font(.caption).foregroundStyle(.secondary)
                    Text(bullet).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.jade.opacity(s.settings.light ? 0.08 : 0.16), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.jade.opacity(0.35)))
    }
}

struct SlideTimelineStrip: View {
    @ObservedObject var s: Session

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(s.slideTimeline) { slide in
                    Button {
                        s.askAboutSlide(slide)
                    } label: {
                        HStack(spacing: 4) {
                            Text(clockText(slide.timestamp))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Text(slide.title)
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                                .frame(maxWidth: 150, alignment: .leading)
                        }
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .disabled(s.busy)
                }
            }
        }
    }
}

struct StreamingReplyCardView: View {
    @ObservedObject var s: Session

    var body: some View {
        let l = s.lang
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(s.streamingQuestion.isEmpty ? tr("正在生成…", en: "Generating...", fr: "Génération…", es: "Generando…", pt: "Gerando resposta…", in: l) : s.streamingQuestion)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: l)) {
                    s.cancelQuestion()
                }
                .font(.caption2.weight(.medium))
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            if !s.streamingAnswer.isEmpty {
                Text(s.streamingAnswer)
                    .font(.system(size: s.settings.fontSize))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if !s.progress.isEmpty {
                Text(s.progress)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.jade.opacity(0.32)))
    }
}

struct ScreenWatchQuickMenu: View {
    @ObservedObject var s: Session

    var body: some View {
        let l = s.lang
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr("屏幕视觉助手", en: "Screen Watch", fr: "Veille écran", es: "Vigilancia pantalla", pt: "Assistente Visual de Tela", in: l))
                    .font(.headline)
                Spacer()
                Text(s.screenWatchPhase.label(in: l))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(s.screenWatchActive ? Color.jade : .secondary)
                Button { s.windows?.closePanelMenu() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
            }
            Divider()
            Picker(tr("模式", en: "Profile", fr: "Profil", es: "Perfil", pt: "Perfil", in: l), selection: $s.settings.screenWatch.profile) {
                ForEach(ScreenWatchProfile.allCases, id: \.self) { p in
                    Text(p.title(in: l)).tag(p)
                }
            }
            Picker(tr("目标", en: "Target", fr: "Cible", es: "Objetivo", pt: "Alvo", in: l), selection: $s.settings.screenWatch.targetKind) {
                ForEach(ScreenTargetKind.allCases, id: \.self) { k in
                    Text(k.title(in: l)).tag(k)
                }
            }
            if s.settings.screenWatch.targetKind == .window {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(tr("选择窗口", en: "Window", fr: "Fenêtre", es: "Ventana", pt: "Janela", in: l))
                            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        Spacer()
                        Button(tr("刷新", en: "Refresh", fr: "Actualiser", es: "Refrescar", pt: "Atualizar", in: l)) {
                            Task { await s.refreshShareableWindows() }
                        }.controlSize(.mini)
                    }
                    if s.availableWindows.isEmpty {
                        Text(tr("未检测到可用窗口", en: "No shareable windows found", fr: "Aucune fenêtre", es: "Sin ventanas", pt: "Nenhuma janela encontrada", in: l))
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(s.availableWindows.prefix(12)) { win in
                                    let active = s.selectedWindowInfo?.id == win.id
                                    Button {
                                        s.selectScreenWindow(win)
                                    } label: {
                                        HStack {
                                            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(active ? Color.jade : .secondary)
                                            Text(win.displayLabel).font(.caption).lineLimit(1).truncationMode(.tail)
                                            Spacer()
                                        }
                                        .padding(.vertical, 3)
                                    }.buttonStyle(.plain)
                                }
                            }
                        }.frame(maxHeight: 150)
                    }
                }
            } else if s.settings.screenWatch.targetKind == .region {
                Button(tr("框选观察区域 (ROI)", en: "Pick Watch Region (ROI)", fr: "Choisir la zone", es: "Elegir área", pt: "Selecionar região (ROI)", in: l)) {
                    s.windows?.selectScreenWatchRegion()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Divider()
            HStack {
                Button(tr("立即分析", en: "Analyze Now", fr: "Analyser", es: "Analizar", pt: "Analisar agora", in: l)) {
                    s.analyzeScreenNow()
                    s.windows?.closePanelMenu()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer()
                Button(s.screenWatchActive
                    ? tr("停止观察", en: "Stop", fr: "Arrêter", es: "Parar", pt: "Parar", in: l)
                    : tr("开始观察", en: "Start", fr: "Démarrer", es: "Iniciar", pt: "Iniciar", in: l)
                ) {
                    s.toggleScreenWatch()
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.jade)
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 310)
        .background(.white, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.black.opacity(0.15)))
        .foregroundStyle(.black).tint(.black).environment(\.colorScheme, .light)
    }
}

struct ConceptCardStrip: View {
    @ObservedObject var s: Session
    var body: some View {
        let l = s.lang
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(s.conceptCards) { card in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(card.term)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Button {
                                s.researchConcept(card)
                            } label: {
                                Label(tr("联网", en: "Web", fr: "Web", es: "Web", pt: "Web", in: l), systemImage: "globe")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            Button {
                                s.dismissConcept(card.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(tr("关闭卡片", en: "Dismiss card", fr: "Fermer la carte", es: "Cerrar tarjeta", pt: "Dispensar card", in: l))
                        }
                        Text(card.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(width: 240, alignment: .leading)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.14)))
                }
            }
        }
    }
}
