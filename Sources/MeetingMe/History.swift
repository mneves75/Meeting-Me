import AVFoundation
import SwiftUI

enum LyricsSync {
    static let timeTolerance = 0.05

    /// Return the currently active line matching music-player lyrics behavior:
    /// the latest line whose timestamp has been reached at `position`.
    static func activeLineID(in lines: [Line], at position: Double) -> UUID? {
        guard !lines.isEmpty else { return nil }
        let threshold = position + timeTolerance
        var active: UUID?
        for line in lines {
            if line.time <= threshold {
                active = line.id
            } else {
                break
            }
        }
        return active
    }

    /// Decide whether the transcript view should scroll to keep `activeID` in view:
    /// - If `activeID` is comfortably inside the current viewport and before the last visible row, do not scroll.
    /// - If `activeID` is on the last visible row (with more rows below) or outside the viewport, scroll to it.
    static func shouldAutoScroll(
        activeID: UUID, lines: [Line], rowFrames: [UUID: CGRect], viewportHeight: CGFloat
    ) -> Bool {
        guard viewportHeight > 1 else { return false }
        guard let activeRect = rowFrames[activeID] else { return true }
        if activeRect.minY < 0 || activeRect.maxY > viewportHeight { return true }
        let visible = rowFrames.filter { $0.value.maxY > 4 && $0.value.minY < viewportHeight - 4 }
        guard let lastVisibleID = visible.max(by: { $0.value.maxY < $1.value.maxY })?.key else { return true }
        if activeID == lastVisibleID && lines.last?.id != activeID { return true }
        return false
    }
}

private struct LyricRowFramesKey: PreferenceKey {
    static let defaultValue = [UUID: CGRect]()
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

@MainActor private final class LyricScrollState: ObservableObject {
    var rowFrames = [UUID: CGRect]()
    var viewportHeight: CGFloat = 0
    var programmaticScrollUntil: TimeInterval = 0
    var userBrowsingUntil: TimeInterval = 0
    var suppressedLineID: UUID?
    var lastScrolledID: UUID?
    var lastTapID: UUID?
    var lastTapTime: TimeInterval = 0
}

@MainActor final class Playback: ObservableObject {
    private var players = [AVAudioPlayer]()
    private var timer: Timer?
    private var resumeUntil: TimeInterval = 0
    @Published var position = 0.0
    @Published var duration = 0.0
    @Published var playing = false

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] activeTimer in
            guard let self else { activeTimer.invalidate(); return }
            Task { @MainActor in self.tick() }
        }
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    func load(_ m: Meeting) {
        stop()
        players = m.mode.sources.compactMap { try? AVAudioPlayer(contentsOf: m.audio($0)) }
        duration = players.map(\.duration).max() ?? 0
    }

    func toggle() {
        if playing {
            pause()
            return
        }
        play(from: position >= duration ? 0 : position)
    }

    func pause() {
        stopTimer()
        players.forEach { $0.pause() }
        playing = false
    }

    func play(from t: Double) {
        guard !players.isEmpty else { return }
        let clamped = max(0, min(t, duration))
        position = clamped
        players.forEach { $0.pause() }
        let startAt = (players.first?.deviceCurrentTime ?? 0) + 0.03
        var started = false
        for p in players {
            if clamped < p.duration {
                p.currentTime = clamped
                p.prepareToPlay()
                p.play(atTime: startAt)
                started = true
            } else {
                p.currentTime = p.duration
            }
        }
        resumeUntil = ProcessInfo.processInfo.systemUptime + 0.07
        playing = started
        if started { startTimer() } else { stopTimer() }
    }

    func seek(_ t: Double) {
        let clamped = max(0, min(t, duration))
        position = clamped
        resumeUntil = ProcessInfo.processInfo.systemUptime + 0.12
        if playing {
            let needsRestart = players.contains { clamped < $0.duration && !$0.isPlaying }
            if needsRestart {
                play(from: clamped)
            } else {
                for p in players {
                    if clamped >= p.duration {
                        p.pause()
                        p.currentTime = p.duration
                    } else {
                        p.currentTime = clamped
                    }
                }
            }
        } else {
            players.forEach { $0.currentTime = min(clamped, $0.duration) }
        }
    }

    func tick() {
        guard playing else { stopTimer(); return }
        if ProcessInfo.processInfo.systemUptime < resumeUntil { return }
        let activePlayers = players.filter(\.isPlaying)
        if !activePlayers.isEmpty {
            let current = activePlayers.map(\.currentTime).max() ?? position
            if abs(current - position) >= 0.02 { position = current }
        } else {
            playing = false; position = duration; stopTimer()
        }
    }

    func stop() {
        stopTimer()
        players.forEach { $0.stop() }
        players = []; playing = false; position = 0; duration = 0; resumeUntil = 0
    }
}

private enum HistoryTab: CaseIterable, Hashable {
    case transcript, translation, summary, qa, context
    func title(in lang: AppLanguage) -> String {
        switch self {
        case .transcript: return tr("转录", en: "Transcript", fr: "Transcription", es: "Transcripción", pt: "Transcrição", in: lang)
        case .translation: return tr("译文", en: "Translation", fr: "Traduction", es: "Traducción", pt: "Tradução", in: lang)
        case .summary: return tr("总结", en: "Summary", fr: "Compte rendu", es: "Resumen", pt: "Resumo", in: lang)
        case .qa: return tr("问答", en: "Q&A", fr: "Q&R", es: "Preguntas", pt: "Perguntas e respostas", in: lang)
        case .context: return tr("背景", en: "Context", fr: "Contexte", es: "Contexto", pt: "Contexto", in: lang)
        }
    }
}

private struct LyricLineRow: View {
    let line: Line
    let active: Bool
    let lang: AppLanguage
    let onTap: () -> Void
    let onPlayFromHere: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    private var activeInk: Color { scheme == .dark ? Color.mintInk : Color.jade }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(active ? Color.jade : Color.clear)
                .frame(width: 3, height: 14)
                .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + 3 }
            Text(clockText(line.time))
                .font(.callout.monospacedDigit().weight(active ? .semibold : .regular))
                .foregroundStyle(active ? activeInk : Color.accentColor)
            Text(SpeakerLabel.display(line.speaker))
                .font(.caption.weight(active ? .bold : .semibold))
                .foregroundStyle(active ? activeInk.opacity(0.9) : .secondary)
            Text(line.text)
                .font(.body.weight(active ? .semibold : .regular))
                .foregroundStyle(active ? activeInk : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(
                    active
                        ? Color.jade.opacity(scheme == .dark ? 0.18 : 0.10)
                        : hovered ? Color.primary.opacity(0.045) : Color.clear
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(active ? Color.jade.opacity(scheme == .dark ? 0.35 : 0.26) : Color.clear, lineWidth: 1)
        )
        .shadow(
            color: active ? Color.jade.opacity(scheme == .dark ? 0.24 : 0.14) : .clear,
            radius: active ? 6 : 0, x: 0, y: active ? 2 : 0
        )
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .animation(.easeInOut(duration: 0.18), value: active)
        .onHover { hovered = $0 }
        .onTapGesture { onTap() }
        .contextMenu {
            Button(tr("从此处播放", en: "Play from Here", fr: "Lire à partir d'ici", es: "Reproducir desde aquí", pt: "Reproduzir daqui", in: lang)) {
                onPlayFromHere()
            }
            Button(tr("复制此句", en: "Copy Line", fr: "Copier la ligne", es: "Copiar línea", pt: "Copiar linha", in: lang)) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(line.text, forType: .string)
            }
        }
    }
}

struct History: View {
    @ObservedObject var s: Session
    @StateObject private var player = Playback()
    @State private var tab: HistoryTab = .transcript
    @State private var deleting: Meeting?
    @State private var selecting = false
    @State private var selectedIDs = Set<UUID>()
    @State private var confirmingBatchDelete = false
    @State private var trashFiles = false
    @State private var folded = Set<Date>()
    @State private var scrubEpoch = 0
    @State private var showJumpToCurrent = false
    @StateObject private var scrollState = LyricScrollState()

    var days: [Date] { Array(Set(s.archives.map { Calendar.current.startOfDay(for: $0.start) })).sorted(by: >) }

    private var selectedMeetings: [Meeting] {
        s.archives.filter { selectedIDs.contains($0.id) }
    }

    private var displayedLines: [Line] {
        tab == .transcript ? s.lines : (tab == .translation ? s.translations : [])
    }

    private var activeLineID: UUID? {
        guard player.duration > 0, tab == .transcript || tab == .translation else { return nil }
        return LyricsSync.activeLineID(in: displayedLines, at: player.position)
    }

    private func requestRemoval(_ item: Meeting) {
        trashFiles = s.settings.trashMeetingFiles
        deleting = item
    }

    private func requestBatchRemoval() {
        guard !selectedMeetings.isEmpty else { return }
        trashFiles = s.settings.trashMeetingFiles
        confirmingBatchDelete = true
    }

    private func toggleSelection(_ id: UUID) {
        if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
    }

    private func handleLineTap(_ line: Line) {
        let now = ProcessInfo.processInfo.systemUptime
        let isDouble = scrollState.lastTapID == line.id && (now - scrollState.lastTapTime) <= NSEvent.doubleClickInterval
        scrollState.lastTapID = isDouble ? nil : line.id
        scrollState.lastTapTime = now
        let targetID = LyricsSync.activeLineID(in: displayedLines, at: line.time)
        scrollState.suppressedLineID = (targetID != activeLineID) ? targetID : nil
        scrollState.userBrowsingUntil = 0
        if isDouble {
            player.play(from: line.time)
        } else {
            player.seek(line.time)
        }
        updateJumpIndicator()
    }

    private func handleScrub(_ time: Double) {
        scrollState.userBrowsingUntil = 0
        scrollState.suppressedLineID = nil
        player.seek(time)
        scrubEpoch &+= 1
    }

    private func updateJumpIndicator() {
        guard let activeID = activeLineID, scrollState.viewportHeight > 1 else {
            if showJumpToCurrent { showJumpToCurrent = false }
            return
        }
        let rect = scrollState.rowFrames[activeID]
        let offScreen = rect == nil || (rect?.maxY ?? 0) < 0 || (rect?.minY ?? .infinity) > scrollState.viewportHeight
        let shouldShow = offScreen && ProcessInfo.processInfo.systemUptime < scrollState.userBrowsingUntil
        if showJumpToCurrent != shouldShow { showJumpToCurrent = shouldShow }
    }

    private func syncScrollIfNeeded(using proxy: ScrollViewProxy, forceReattach: Bool) {
        guard let activeID = activeLineID else {
            if showJumpToCurrent { showJumpToCurrent = false }
            return
        }
        if let suppressed = scrollState.suppressedLineID {
            scrollState.suppressedLineID = nil
            if suppressed == activeID && !forceReattach {
                updateJumpIndicator()
                return
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        if !forceReattach && now < scrollState.userBrowsingUntil {
            updateJumpIndicator()
            return
        }
        if activeID == scrollState.lastScrolledID && now < scrollState.programmaticScrollUntil {
            return
        }
        if LyricsSync.shouldAutoScroll(
            activeID: activeID, lines: displayedLines,
            rowFrames: scrollState.rowFrames, viewportHeight: scrollState.viewportHeight)
        {
            scrollState.lastScrolledID = activeID
            scrollState.programmaticScrollUntil = now + 0.45
            withAnimation(.easeInOut(duration: 0.24)) {
                proxy.scrollTo(activeID, anchor: UnitPoint(x: 0.5, y: 0.35))
            }
        }
        if showJumpToCurrent { showJumpToCurrent = false }
    }

    var body: some View {
        let l = s.lang
        content
            .alert(
                tr("删除会议记录？", en: "Delete meeting record?", fr: "Supprimer cette réunion ?", es: "¿Eliminar registro de reunión?", pt: "Excluir registro da reunião?", in: l),
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                presenting: deleting
            ) { item in
                Button(
                    trashFiles
                        ? tr("移到废纸篓", en: "Move to Trash", fr: "Placer dans la Corbeille", es: "Mover a la Papelera", pt: "Mover para o Lixo", in: l)
                        : tr("从历史移除", en: "Remove from History", fr: "Retirer de l'historique", es: "Quitar del historial", pt: "Remover do histórico", in: l),
                    role: .destructive
                ) {
                    player.stop()
                    s.removeMeetings([item], trashFiles: trashFiles)
                }
                Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: l), role: .cancel) {}
            } message: { item in
                Text(
                    item.displayTitle + "\n"
                        + (trashFiles
                            ? tr(
                                "整个会议文件夹将移到废纸篓，包括录音、转录和截图。导入的源文件保留。",
                                en: "The entire meeting folder will be moved to Trash, including recordings, transcripts, and screenshots. Original imported files stay untouched.",
                                fr: "Tout le dossier de la réunion sera déplacé dans la Corbeille, y compris les enregistrements, transcriptions et captures. Les fichiers importés d'origine restent intacts.",
                                es: "Toda la carpeta de la reunión se moverá a la Papelera, incluidas grabaciones, transcripciones y capturas. Los archivos originales importados no se borran.",
                                pt: "A pasta inteira da reunião será movida para o Lixo, incluindo gravações, transcrições e capturas de tela. Os arquivos originais importados serão mantidos.",
                                in: l)
                            : tr(
                                "录音、转录和其他文件保存在原目录。",
                                en: "Recordings, transcripts, and other files remain in their folder.",
                                fr: "Les enregistrements, transcriptions et autres fichiers restent dans leur dossier.",
                                es: "Las grabaciones, transcripciones y demás archivos se conservan en su carpeta.",
                                pt: "As gravações, transcrições e demais arquivos continuarão na pasta.",
                                in: l))
                )
            }
            .alert(
                tr(
                    "删除选中的 \(selectedMeetings.count) 条会议记录？",
                    en: "Delete \(selectedMeetings.count) selected meetings?",
                    fr: "Supprimer les \(selectedMeetings.count) réunions sélectionnées ?",
                    es: "¿Eliminar las \(selectedMeetings.count) reuniones seleccionadas?",
                    pt: "Excluir as \(selectedMeetings.count) reuniões selecionadas?",
                    in: l),
                isPresented: $confirmingBatchDelete
            ) {
                Button(
                    trashFiles
                        ? tr("全部移到废纸篓", en: "Move All to Trash", fr: "Tout placer dans la Corbeille", es: "Mover todo a la Papelera", pt: "Mover tudo para o Lixo", in: l)
                        : tr("批量从历史移除", en: "Remove Selected", fr: "Retirer la sélection", es: "Quitar seleccionadas", pt: "Remover selecionadas", in: l),
                    role: .destructive
                ) {
                    let targets = selectedMeetings
                    player.stop()
                    s.removeMeetings(targets, trashFiles: trashFiles)
                    selectedIDs.removeAll()
                    if s.archives.isEmpty { selecting = false }
                }
                Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: l), role: .cancel) {}
            } message: {
                Text(
                    trashFiles
                        ? tr(
                            "所选 \(selectedMeetings.count) 个会议文件夹都将移到废纸篓，包括录音、转录和截图。系统设置文件夹不受影响，导入的源文件保留。",
                            en: "All \(selectedMeetings.count) selected meeting folders will be moved to Trash, including recordings, transcripts, and screenshots. Settings and original imported files remain untouched.",
                            fr: "Les \(selectedMeetings.count) dossiers sélectionnés seront placés dans la Corbeille (audio, transcriptions, captures). Les réglages et fichiers importés d'origine restent intacts.",
                            es: "Las \(selectedMeetings.count) carpetas seleccionadas se moverán a la Papelera (audio, transcripciones, capturas). Los ajustes y archivos originales importados permanecen intactos.",
                            pt: "As pastas das \(selectedMeetings.count) reuniões selecionadas serão movidas para o Lixo, incluindo gravações, transcrições e capturas de tela. Os ajustes e os arquivos originais importados serão mantidos.",
                            in: l)
                        : tr(
                            "仅从历史记录中批量移除，录音、转录和会议文件仍保留在 Meetings 目录。",
                            en: "Removes selected entries from history only; recordings and files remain in the Meetings folder.",
                            fr: "Retire uniquement les éléments de l'historique ; les fichiers restent dans le dossier Meetings.",
                            es: "Solo quita los elementos del historial; las grabaciones y archivos siguen en la carpeta Meetings.",
                            pt: "Remove os itens selecionados apenas do histórico. As gravações e os arquivos ficam na pasta Meetings.",
                            in: l)
                )
            }
            .onChange(of: s.archives.map(\.id)) { _, ids in
                selectedIDs = selectedIDs.intersection(Set(ids))
                if ids.isEmpty { selecting = false }
            }
    }

    @ViewBuilder private var content: some View {
        let l = s.lang
        if s.active || s.changing {
            ContentUnavailableView(
                tr("请先结束采集", en: "Stop Capture First", fr: "Termine d'abord l'enregistrement", es: "Detén primero la captura", pt: "Pare a captura primeiro", in: l),
                systemImage: "waveform",
                description: Text(tr("保存后可回放录音和查看会议记录。", en: "End and save the session to play recordings and browse history.", fr: "Enregistre la session pour réécouter l'audio et consulter l'historique.", es: "Guarda la sesión para reproducir grabaciones y ver el historial.", pt: "Encerre e salve a sessão para ouvir as gravações e consultar o histórico.", in: l)))
        } else if !s.detail {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: "waveform.badge.plus").font(.title2)
                        VStack(alignment: .leading) {
                            Text(tr("导入音频", en: "Import Audio", fr: "Importer un fichier audio", es: "Importar audio", pt: "Importar áudio", in: l)).font(.headline)
                            Text(
                                tr("按当前设置转录并保存为会议 · ", en: "Transcribe with current settings and save as a meeting · ", fr: "Transcrire avec les réglages actuels et enregistrer · ", es: "Transcribir con los ajustes actuales y guardar como reunión · ", pt: "Transcrever com os ajustes atuais e salvar como reunião · ", in: l)
                                    + s.settings.asr.title(in: l) + " · " + s.settings.speech
                            ).font(.caption)
                        }
                        Spacer()
                        if s.importing {
                            ProgressView(value: s.importProgress).frame(width: 100)
                            Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: l)) { s.importJob?.cancel() }
                        } else {
                            Button(tr("选择文件…", en: "Choose File...", fr: "Choisir un fichier…", es: "Elegir archivo…", pt: "Escolher arquivo…", in: l)) { s.chooseImport() }.buttonStyle(.borderedProminent)
                        }
                    }.padding(15).background(Color.jade.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))

                    if !s.archives.isEmpty {
                        HStack(spacing: 10) {
                            if selecting {
                                let allSelected = selectedIDs.count == s.archives.count
                                Button(
                                    allSelected
                                        ? tr("取消全选", en: "Deselect All", fr: "Tout désélectionner", es: "Deseleccionar todo", pt: "Desmarcar tudo", in: l)
                                        : tr("全选", en: "Select All", fr: "Tout sélectionner", es: "Seleccionar todo", pt: "Selecionar tudo", in: l)
                                ) {
                                    if allSelected {
                                        selectedIDs.removeAll()
                                    } else {
                                        selectedIDs = Set(s.archives.map(\.id))
                                    }
                                }
                                Text(
                                    tr(
                                        "已选 \(selectedIDs.count) / \(s.archives.count) 条",
                                        en: "\(selectedIDs.count) of \(s.archives.count) selected",
                                        fr: "\(selectedIDs.count) sur \(s.archives.count) sélectionnée(s)",
                                        es: "\(selectedIDs.count) de \(s.archives.count) seleccionada(s)",
                                        pt: "\(selectedIDs.count) de \(s.archives.count) selecionadas",
                                        in: l)
                                ).font(.callout).foregroundStyle(.secondary)
                                Spacer()
                                Button(
                                    tr("删除所选", en: "Delete Selected", fr: "Supprimer", es: "Eliminar", pt: "Excluir selecionadas", in: l),
                                    role: .destructive
                                ) {
                                    requestBatchRemoval()
                                }.disabled(selectedIDs.isEmpty || s.importing || s.busy)
                                Button(tr("完成", en: "Done", fr: "Terminer", es: "Listo", pt: "Concluído", in: l)) {
                                    selecting = false
                                    selectedIDs.removeAll()
                                }
                            } else {
                                Text(
                                    tr(
                                        "共 \(s.archives.count) 条会议记录",
                                        en: "\(s.archives.count) meetings",
                                        fr: "\(s.archives.count) réunions",
                                        es: "\(s.archives.count) reuniones",
                                        pt: "\(s.archives.count) reuniões",
                                        in: l)
                                ).font(.callout).foregroundStyle(.secondary)
                                Spacer()
                                Button {
                                    selecting = true
                                    selectedIDs.removeAll()
                                } label: {
                                    Label(tr("批量管理", en: "Select", fr: "Sélectionner", es: "Seleccionar", pt: "Selecionar", in: l), systemImage: "checklist")
                                }.disabled(s.importing || s.busy)
                            }
                        }
                        .padding(.horizontal, 4)
                    }

                    if s.archives.isEmpty {
                        Text(tr("还没有会议记录", en: "No meeting records yet", fr: "Aucune réunion enregistrée", es: "Todavía no hay reuniones", pt: "Ainda não há reuniões salvas", in: l)).foregroundStyle(.secondary)
                    }
                    ForEach(days, id: \.self) { day in
                        let dayMeetings = s.archives.filter { Calendar.current.isDate($0.start, inSameDayAs: day) }
                        let dayIDs = Set(dayMeetings.map(\.id))
                        let allDaySelected = !dayIDs.isEmpty && dayIDs.isSubset(of: selectedIDs)
                        HStack(spacing: 8) {
                            if selecting {
                                Button {
                                    if allDaySelected {
                                        selectedIDs.subtract(dayIDs)
                                    } else {
                                        selectedIDs.formUnion(dayIDs)
                                    }
                                } label: {
                                    Image(systemName: allDaySelected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(allDaySelected ? Color.jade : .secondary)
                                }.buttonStyle(.plain)
                            }
                            Button {
                                if folded.contains(day) { folded.remove(day) } else { folded.insert(day) }
                            } label: {
                                Label(
                                    day.formatted(Date.FormatStyle(date: .long, time: .omitted).locale(Locale(identifier: l.localeIdentifier))),
                                    systemImage: folded.contains(day) ? "chevron.right" : "chevron.down"
                                ).font(.headline)
                            }.buttonStyle(.plain)
                        }.padding(.top, 7)
                        if !folded.contains(day) {
                            ForEach(dayMeetings) { m in
                                let isSelected = selectedIDs.contains(m.id)
                                HStack {
                                    Button {
                                        if selecting {
                                            toggleSelection(m.id)
                                        } else {
                                            tab = m.summary.isEmpty ? .transcript : .summary; s.open(m)
                                        }
                                    } label: {
                                        HStack(spacing: 14) {
                                            if selecting {
                                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                    .font(.title3)
                                                    .foregroundStyle(isSelected ? Color.jade : .secondary)
                                            }
                                            Image(systemName: "waveform").foregroundStyle(Color.jade).font(.title2)
                                                .frame(width: 42, height: 42).background(
                                                    Color.jade.opacity(0.09), in: RoundedRectangle(cornerRadius: 10)
                                                )
                                            VStack(alignment: .leading, spacing: 5) {
                                                Text(m.displayTitle).font(.headline).lineLimit(2)
                                                Text(
                                                    (m.imported == true
                                                        ? tr("导入音频", en: "Imported Audio", fr: "Audio importé", es: "Audio importado", pt: "Áudio importado", in: l)
                                                        : m.mode.title(in: l))
                                                        + "  ·  "
                                                        + (m.end.map { clockText($0.timeIntervalSince(m.start)) }
                                                            ?? tr("未正常结束", en: "Incomplete", fr: "Interrompue", es: "Sin finalizar", pt: "Incompleta", in: l))
                                                ).font(.caption).foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            if !m.summary.isEmpty {
                                                Image(systemName: "doc.text").foregroundStyle(Color.jade)
                                            }
                                            if !selecting {
                                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                            }
                                        }.padding(14).background(
                                            isSelected ? Color.jade.opacity(0.08) : Color(nsColor: .textBackgroundColor),
                                            in: RoundedRectangle(cornerRadius: 12)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12).stroke(
                                                isSelected ? Color.jade.opacity(0.55) : Color.clear, lineWidth: 1.2)
                                        )
                                        .contentShape(Rectangle())
                                    }.buttonStyle(.plain).disabled(s.importing)
                                    if !selecting {
                                        Button {
                                            requestRemoval(m)
                                        } label: {
                                            Image(systemName: "trash")
                                        }
                                        .disabled(s.importing || s.busy).help(tr("删除会议记录", en: "Delete meeting record", fr: "Supprimer la réunion", es: "Eliminar reunión", pt: "Excluir registro da reunião", in: l))
                                    }
                                }
                            }
                        }
                    }
                }.padding(24)
            }
        } else {
            ScrollViewReader { proxy in
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Button {
                            s.detail = false
                        } label: {
                            Label(tr("全部会议", en: "All Meetings", fr: "Toutes les réunions", es: "Todas", pt: "Todas as reuniões", in: l), systemImage: "chevron.left")
                        }
                        Text(s.meeting?.displayTitle ?? "").font(.headline).lineLimit(2)
                        Spacer()
                        Button(tr("查看文件", en: "Open Folder", fr: "Voir les fichiers", es: "Ver archivos", pt: "Abrir pasta", in: l)) { if let m = s.meeting { NSWorkspace.shared.open(m.folder) } }
                        Button(tr("删除记录", en: "Delete", fr: "Supprimer", es: "Eliminar", pt: "Excluir", in: l)) { if let m = s.meeting { requestRemoval(m) } }.disabled(s.busy)
                        Button(tr("总结会议", en: "Summarize", fr: "Résumer", es: "Resumir", pt: "Resumir", in: l)) {
                            tab = .summary; s.ask(.summary)
                        }.disabled(s.busy || s.lines.isEmpty).buttonStyle(.borderedProminent)
                    }
                    if player.duration > 0 {
                        VStack(spacing: 6) {
                            if let m = s.meeting {
                                Waveform(meeting: m, player: player, lang: l, onScrub: handleScrub)
                            }
                            AudioScrubBar(player: player, lang: l, onScrub: handleScrub)
                            HStack(spacing: 10) {
                                Button {
                                    player.toggle()
                                } label: {
                                    Image(systemName: player.playing ? "pause.fill" : "play.fill")
                                        .frame(width: 14)
                                }
                                Text(clockText(player.position)).monospacedDigit().font(.callout)
                                Spacer()
                                if showJumpToCurrent && (tab == .transcript || tab == .translation) {
                                    Button {
                                        scrollState.userBrowsingUntil = 0
                                        syncScrollIfNeeded(using: proxy, forceReattach: true)
                                    } label: {
                                        Label(
                                            tr("定位当前", en: "Sync", fr: "Synchroniser", es: "Sincronizar", pt: "Sincronizar", in: l),
                                            systemImage: "scope"
                                        ).font(.caption)
                                    }.buttonStyle(.bordered).controlSize(.small)
                                }
                                Text(clockText(player.duration)).monospacedDigit().font(.callout).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, Waveform.trackInset)
                        }
                        .padding(10)
                        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 12))
                    }
                    Picker(tr("记录", en: "Record", fr: "Détails", es: "Registro", pt: "Registro", in: l), selection: $tab) {
                        ForEach(HistoryTab.allCases, id: \.self) { Text($0.title(in: l)).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    if tab == .transcript {
                        HStack {
                            Spacer()
                            Button(tr("复制转录", en: "Copy Transcript", fr: "Copier la transcription", es: "Copiar transcripción", pt: "Copiar transcrição", in: l)) { s.exportTranscript(copy: true) }
                            Button(tr("导出 TXT…", en: "Export TXT...", fr: "Exporter en TXT…", es: "Exportar TXT…", pt: "Exportar TXT…", in: l)) { s.exportTranscript(copy: false) }
                        }.disabled(s.lines.isEmpty)
                    }
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            switch tab {
                            case .summary:
                                RichAnswer(
                                    text: (s.meeting?.summary.isEmpty == false)
                                        ? (s.meeting?.summary ?? "")
                                        : tr("点击「总结会议」生成整场会议总结。", en: "Click \"Summarize\" to generate a full meeting summary.", fr: "Clique sur « Résumer » pour générer le compte rendu complet.", es: "Haz clic en «Resumir» para generar un resumen completo de la reunión.", pt: "Clique em “Resumir” para gerar um resumo completo da reunião.", in: l),
                                    lang: l)
                            case .qa:
                                ForEach(s.replies.filter { $0.isSummary != true }) {
                                    AnswerView(reply: $0, folder: s.meeting?.folder, lang: l); Divider()
                                }
                            case .context: ContextEditor(s: s, live: true)
                            default:
                                let currentActiveID = activeLineID
                                ForEach(displayedLines) { line in
                                    LyricLineRow(
                                        line: line,
                                        active: currentActiveID == line.id,
                                        lang: l,
                                        onTap: { handleLineTap(line) },
                                        onPlayFromHere: {
                                            let targetID = LyricsSync.activeLineID(in: displayedLines, at: line.time)
                                            scrollState.suppressedLineID = (targetID != activeLineID) ? targetID : nil
                                            scrollState.userBrowsingUntil = 0
                                            player.play(from: line.time)
                                            updateJumpIndicator()
                                        }
                                    )
                                    .id(line.id)
                                    .background(
                                        GeometryReader { geo in
                                            Color.clear.preference(
                                                key: LyricRowFramesKey.self,
                                                value: [line.id: geo.frame(in: .named("lyricsScroll"))]
                                            )
                                        }
                                    )
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .coordinateSpace(name: "lyricsScroll")
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        scrollState.viewportHeight = height
                    }
                    .onPreferenceChange(LyricRowFramesKey.self) { frames in
                        scrollState.rowFrames = frames
                        updateJumpIndicator()
                    }
                    .onScrollPhaseChange { oldPhase, newPhase in
                        let now = ProcessInfo.processInfo.systemUptime
                        guard now >= scrollState.programmaticScrollUntil else { return }
                        if newPhase == .interacting || newPhase == .decelerating || oldPhase == .interacting {
                            scrollState.userBrowsingUntil = now + 5.0
                            updateJumpIndicator()
                        }
                    }
                    .onChange(of: activeLineID) { _, _ in
                        syncScrollIfNeeded(using: proxy, forceReattach: false)
                    }
                    .onChange(of: scrubEpoch) { _, _ in
                        syncScrollIfNeeded(using: proxy, forceReattach: true)
                    }
                    .onChange(of: tab) { _, _ in
                        scrollState.rowFrames = [:]
                        scrollState.lastScrolledID = nil
                        scrollState.suppressedLineID = nil
                        showJumpToCurrent = false
                    }
                    AskBar(s: s)
                }.padding(24)
                    .onAppear { if s.meeting == nil, let m = s.archives.first { s.open(m) } }
                    .task(id: s.meeting?.id) {
                        scrollState.rowFrames = [:]
                        scrollState.userBrowsingUntil = 0
                        scrollState.suppressedLineID = nil
                        showJumpToCurrent = false
                        if let m = s.meeting { player.load(m) }
                    }
                    .onChange(of: s.replies.count) { oldCount, newCount in
                        if newCount > oldCount, let last = s.replies.last, last.isSummary != true { tab = .qa }
                    }
                    .onDisappear { player.stop() }
            }
        }
    }
}
