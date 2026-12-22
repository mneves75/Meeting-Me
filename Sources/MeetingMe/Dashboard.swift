import AVFoundation
import SwiftUI

extension Color {
    static let jade = Color(red: 0.02, green: 0.49, blue: 0.40)
    static let mintInk = Color(red: 0.45, green: 0.94, blue: 0.76)
}
struct PrivacySwitch: View {
    @ObservedObject var s: Session
    var body: some View {
        let l = s.lang
        Picker(tr("窗口模式", en: "Window Mode", fr: "Mode de fenêtre", es: "Modo de ventana", pt: "Modo da janela", in: l), selection: $s.settings.stealth) {
            Label(tr("正常模式", en: "Normal", fr: "Normal", es: "Normal", pt: "Normal", in: l), systemImage: "eye").tag(false)
            Label(tr("隐身模式", en: "Stealth", fr: "Discret", es: "Oculto", pt: "Discreto", in: l), systemImage: "eye.slash").tag(true)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 220)
            .help(Shortcut.sharingAdvice(s.settings, in: l))
    }
}
struct Alerts: View {
    @ObservedObject var s: Session
    var body: some View {
        let l = s.lang
        if !s.banner.isEmpty {
            Label(s.banner, systemImage: "arrow.triangle.2.circlepath").font(.callout).lineLimit(2)
        }
        if s.silent.contains(.system) && s.settings.output.isEmpty {
            Button(tr("切换系统音频采集方式", en: "Switch System Audio Capture", fr: "Changer la capture audio système", es: "Cambiar captura de audio del sistema", pt: "Alternar captura de áudio do sistema", in: l)) { s.alternateAudio() }
                .help(tr(
                    "在 Core Audio 和 ScreenCaptureKit 之间切换，后者需要屏幕录制权限",
                    en: "Switch between Core Audio and ScreenCaptureKit (requires Screen Recording permission)",
                    fr: "Basculer entre Core Audio et ScreenCaptureKit (requiert l'autorisation d'enregistrement d'écran)",
                    es: "Alternar entre Core Audio y ScreenCaptureKit (requiere permiso de grabación de pantalla)",
                    pt: "Alterne entre Core Audio e ScreenCaptureKit (requer permissão para gravar a tela)",
                    in: l))
        }
        ForEach(s.silent, id: \.self) { src in
            Label(
                tr(
                    "\(src.label(in: l))已连续 \(s.settings.silence) 秒没有收到声音，请检查设备、静音和权限。",
                    en: "No audio from \(src.label(in: l)) for \(s.settings.silence)s. Check your device, mute state, and permissions.",
                    fr: "Aucun son sur \(src.label(in: l)) depuis \(s.settings.silence) s. Vérifie le périphérique, le volume et les autorisations.",
                    es: "Sin audio en \(src.label(in: l)) durante \(s.settings.silence) s. Revisa el dispositivo, el silencio y los permisos.",
                    pt: "Sem áudio de \(src.label(in: l)) há \(s.settings.silence) s. Verifique o dispositivo, o modo mudo e as permissões.",
                    in: l),
                systemImage: "speaker.slash.fill"
            )
            .foregroundStyle(.orange).font(.callout)
        }
        ForEach(s.notices.suffix(2), id: \.self) { message in
            HStack(alignment: .top) {
                Image(systemName: "exclamationmark.circle")
                Text(message).textSelection(.enabled).lineLimit(4).frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    s.notices.removeAll { $0 == message }
                } label: {
                    Image(systemName: "xmark")
                }.buttonStyle(.plain)
            }.font(.callout).padding(8).background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
struct Dashboard: View {
    @ObservedObject var s: Session
    var body: some View {
        let l = s.lang
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Image(systemName: "waveform.circle.fill").font(.system(size: 32)).foregroundStyle(Color.jade)
                    Text("Meeting Me").font(.system(size: 19, weight: .bold))
                }.padding(.bottom, 24)
                nav(.home, tr("会议", en: "Meeting", fr: "Réunion", es: "Reunión", pt: "Reunião", in: l), "waveform")
                Button {
                    s.windows?.showChat()
                } label: {
                    Label(Chat.title(l), systemImage: "bubble.left.and.text.bubble.right")
                        .font(.system(size: 14, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(11).contentShape(Rectangle())
                }.buttonStyle(.plain)
                nav(.history, tr("会议记录", en: "History", fr: "Historique", es: "Historial", pt: "Histórico", in: l), "clock.arrow.circlepath")
                if s.settings.showsDocumentsTab {
                    nav(.documents, tr("文档", en: "Documents", fr: "Documents", es: "Documentos", pt: "Documentos", in: l), "doc.text.magnifyingglass")
                }
                nav(.settings, tr("设置", en: "Settings", fr: "Réglages", es: "Ajustes", pt: "Ajustes", in: l), "slider.horizontal.3")
                Spacer()
                Button {
                    try? Store.prepare(Store.meetingsDirectory)
                    NSWorkspace.shared.open(Store.meetingsDirectory)
                } label: {
                    Label(tr("打开会议文件夹", en: "Open Meetings Folder", fr: "Dossier des réunions", es: "Abrir carpeta", pt: "Abrir pasta de reuniões", in: l), systemImage: "folder")
                }.buttonStyle(.plain)
            }.padding(.horizontal, 18).padding(.top, 32).padding(.bottom, 24).frame(width: 210).background(
                .quaternary.opacity(0.45))
            Divider()
            VStack(spacing: 0) {
                HStack {
                    Text(
                        s.page == .home
                            ? tr("会议", en: "Meeting", fr: "Réunion", es: "Reunión", pt: "Reunião", in: l)
                            : s.page == .history
                                ? tr("会议记录", en: "History", fr: "Historique", es: "Historial", pt: "Histórico", in: l)
                                : s.page == .documents
                                    ? tr("文档", en: "Documents", fr: "Documents", es: "Documentos", pt: "Documentos", in: l)
                                    : tr("设置", en: "Settings", fr: "Réglages", es: "Ajustes", pt: "Ajustes", in: l)
                    ).font(.title2.bold())
                    Spacer()
                    if s.recording {
                        Button(tr("返回小窗", en: "Show Panel", fr: "Fenêtre flottante", es: "Volver al panel", pt: "Mostrar painel", in: l)) { s.windows?.showOverlay() }
                    }
                    PrivacySwitch(s: s)
                }.padding(.horizontal, 26).padding(.vertical, 16)
                Divider()
                VStack(spacing: 5) {
                    MicChoice(s: s)
                    AutoStopBanner(s: s)
                    Alerts(s: s)
                }.padding(.horizontal, 24)
                Group {
                    switch s.page {
                    case .home: Home(s: s)
                    case .documents: DocumentsView(s: s)
                    case .settings: Preferences(s: s)
                    case .history: History(s: s)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.tint(.jade).frame(minWidth: 840, minHeight: 565)
    }
    func nav(_ page: Page, _ title: String, _ icon: String) -> some View {
        Button {
            if s.preview && page != .settings { Task { await s.stop() } }
            if page == .history { s.detail = false }
            s.page = page
        } label: {
            Label(title, systemImage: icon).font(.system(size: 14, weight: .medium)).frame(
                maxWidth: .infinity, alignment: .leading
            )
            .padding(11).contentShape(Rectangle()).background(
                s.page == page ? Color.jade.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain)
    }
}
struct Home: View {
    @ObservedObject var s: Session
    var body: some View {
        let l = s.lang
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(
                            s.recording
                                ? tr("会议进行中", en: "Meeting in Progress", fr: "Réunion en cours", es: "Reunión en curso", pt: "Reunião em andamento", in: l)
                                : tr("准备会议", en: "Ready to Meet", fr: "Préparer la réunion", es: "Preparar reunión", pt: "Tudo pronto para a reunião", in: l)
                        ).font(.system(size: 26, weight: .semibold))
                        Group {
                            if s.recording {
                                MeetingClock(meters: s.meters)
                            } else {
                                Text(tr("选择要录制的声音，按需补充背景资料。", en: "Choose audio sources and optionally add background notes.", fr: "Choisis les sources audio et ajoute des notes de contexte si besoin.", es: "Elige las fuentes de audio y añade notas de contexto si lo deseas.", pt: "Escolha as fontes de áudio e, se quiser, adicione notas de contexto.", in: l))
                            }
                        }.foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { if s.recording { await s.stop() } else { await s.start(test: false) } }
                    } label: {
                        Label(
                            s.changing
                                ? tr("请稍候…", en: "Please wait...", fr: "Patiente…", es: "Espera…", pt: "Aguarde…", in: l)
                                : s.recording
                                    ? (s.savingCurrentMeeting
                                        ? tr("结束并保存", en: "End & Save", fr: "Terminer", es: "Finalizar", pt: "Encerrar e salvar", in: l)
                                        : tr("结束", en: "Stop", fr: "Arrêter", es: "Detener", pt: "Parar", in: l))
                                    : tr("开始会议", en: "Start Meeting", fr: "Démarrer", es: "Iniciar", pt: "Iniciar reunião", in: l),
                            systemImage: s.recording ? "stop.fill" : "record.circle"
                        )
                        .frame(minWidth: 104)
                    }.controlSize(.large).buttonStyle(.borderedProminent).tint(s.recording ? .red : .jade).disabled(
                        s.changing || s.preview || s.importing)
                }
                HStack(spacing: 12) {
                    ForEach(Mode.allCases, id: \.self) { mode in
                        let selected = mode == s.settings.mode
                        Button {
                            s.settings.mode = mode
                        } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Image(
                                        systemName: mode == .both
                                            ? "headphones" : mode == .room ? "mic" : "captions.bubble"
                                    ).font(.title2)
                                    Spacer()
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selected ? Color.jade : Color.secondary)
                                }
                                Text(mode.title(in: l)).font(.headline)
                                Text(mode.shortDetail(in: l)).font(.callout)
                                    .foregroundStyle(.secondary)
                            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    selected ? Color.jade.opacity(0.09) : Color.primary.opacity(0.025),
                                    in: RoundedRectangle(cornerRadius: 13)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13).stroke(
                                        selected ? Color.jade : Color.secondary.opacity(0.24),
                                        lineWidth: selected ? 1.6 : 1)
                                )
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(s.active || s.changing)
                    }
                }
                HStack(spacing: 16) {
                    Toggle(
                        tr("字幕模式 · 使用独立字幕窗口", en: "Captions Mode · Standalone caption window", fr: "Mode sous-titres · Fenêtre dédiée", es: "Modo subtítulos · Ventana independiente", pt: "Modo de legendas · Janela independente", in: l),
                        isOn: $s.settings.subtitles
                    ).toggleStyle(.switch)
                    Spacer()
                    if s.settings.mode == .both {
                        Toggle(
                            tr("麦克风去回声", en: "Echo Cancellation", fr: "Annulation d'écho", es: "Cancelación de eco", pt: "Cancelamento de eco", in: l),
                            isOn: $s.settings.echoCancellation
                        ).toggleStyle(.switch)
                            .disabled(s.active || s.changing || !EchoCanceller.available)
                            .help(
                                EchoCanceller.available
                                    ? tr(
                                        "使用 WebRTC AEC3 消除电脑外放传回麦克风的回声与降噪（外放开会时建议开启，戴耳机可关闭）。",
                                        en: "Uses WebRTC AEC3 to cancel speaker echo bleeding into your microphone (recommended on speakers; keep off on headphones).",
                                        fr: "Utilise WebRTC AEC3 pour supprimer l'écho des haut-parleurs dans le micro (recommandé sans casque).",
                                        es: "Usa WebRTC AEC3 para eliminar el eco de los altavoces en el micrófono (recomendado sin auriculares).",
                                        pt: "Usa o WebRTC AEC3 para remover o eco dos alto-falantes captado pelo microfone. Ative ao usar alto-falantes e desative ao usar fones.",
                                        in: l)
                                    : tr(
                                        "此构建未包含 WebRTC AEC3，请运行 scripts/build-aec3.sh 后重新构建。",
                                        en: "WebRTC AEC3 is not bundled in this build. Run scripts/build-aec3.sh and rebuild.",
                                        fr: "WebRTC AEC3 n'est pas inclus dans cette version. Lance scripts/build-aec3.sh puis recompile.",
                                        es: "WebRTC AEC3 no está incluido en esta compilación. Ejecuta scripts/build-aec3.sh y recompila.",
                                        pt: "Esta versão não inclui o WebRTC AEC3. Execute scripts/build-aec3.sh e compile o app novamente.",
                                        in: l)
                            )
                    } else if s.settings.mode == .listen {
                        Toggle(
                            tr("保存会议记录", en: "Save Meeting Record", fr: "Enregistrer la réunion", es: "Guardar registro", pt: "Salvar registro da reunião", in: l),
                            isOn: $s.settings.saveListenHistory
                        ).toggleStyle(.switch).disabled(s.active || s.changing)
                    }
                }
                HStack {
                    Label(s.settings.asr.title(in: l), systemImage: "waveform")
                    if s.settings.translationVisible {
                        Label(s.settings.translator.title(in: l), systemImage: "translate")
                    }
                    Spacer()
                    Button(tr("设备与服务设置", en: "Audio & Service Settings", fr: "Audio et services", es: "Ajustes de audio y servicios", pt: "Ajustes de áudio e serviços", in: l)) { s.page = .settings }
                }.font(.callout)
                if s.settings.asr == .nemo { PreparationView(model: s.preparation, lang: l) }
                Divider()
                if s.settings.ragModuleEnabled {
                    MeetingRAGSetupBar(s: s)
                }
                if s.recording {
                    ForEach(s.settings.mode.sources, id: \.self) { Meter(meters: s.meters, src: $0, lang: s.lang) }
                    ContextEditor(s: s, live: true)
                } else {
                    TextField(tr("会议名称（留空按日期命名）", en: "Meeting title (leave blank to use date)", fr: "Titre de la réunion (vide = date)", es: "Título de la reunión (vacío = fecha)", pt: "Título da reunião (deixe em branco para usar a data)", in: l), text: $s.draft.title).textFieldStyle(.roundedBorder).controlSize(
                        .large)
                    ContextEditor(s: s, live: false)
                }
                Label(
                    (s.recording ? !s.savingCurrentMeeting : !s.settings.shouldSaveCurrentMeeting)
                        ? tr(
                            "当前为实时翻译不保存模式：不会录制音频，也不会写入会议记录。",
                            en: "No-save Live Translate mode: audio and meeting history will not be saved.",
                            fr: "Mode traduction sans enregistrement : aucun audio ni historique ne sera sauvegardé.",
                            es: "Modo de traducción sin guardado: no se guardará el audio ni el historial.",
                            pt: "No modo de tradução ao vivo sem salvamento, o áudio e o histórico da reunião não serão salvos.",
                            in: l)
                        : tr(
                            "全程分轨录音，保存在「文稿 / Meeting Me / Meetings」。开始前请确认参会者同意录音和所选服务处理会议内容。",
                            en: "Audio is recorded per track in Documents / Meeting Me / Meetings. Confirm participant consent for recording and selected services before starting.",
                            fr: "L'audio est enregistré par piste dans Documents / Meeting Me / Meetings. Vérifie le consentement des participants avant de démarrer.",
                            es: "El audio se graba por pistas en Documentos / Meeting Me / Meetings. Confirma el consentimiento de los participantes antes de comenzar.",
                            pt: "O áudio é gravado em faixas separadas em Documentos / Meeting Me / Meetings. Antes de começar, confirme o consentimento dos participantes para a gravação e o uso dos serviços selecionados.",
                            in: l),
                    systemImage: "externaldrive"
                ).font(.caption).foregroundStyle(.secondary)
                if !s.settings.routes.contains(where: { $0.enabled && !$0.model.clean.isEmpty }) {
                    Button(tr("尚未启用回答模型，前往设置", en: "No AI answer model enabled — open Settings", fr: "Aucun modèle IA activé — ouvrir les Réglages", es: "No hay ningún modelo de IA activado — ir a Ajustes", pt: "Nenhum modelo de resposta de IA ativo. Abra os Ajustes.", in: l)) { s.page = .settings }.buttonStyle(.link)
                }
            }.padding(28)
        }
    }
}
struct ContextEditor: View {
    @ObservedObject var s: Session
    let live: Bool
    var body: some View {
        let l = s.lang
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr("会议背景", en: "Meeting Context", fr: "Contexte de la réunion", es: "Contexto de la reunión", pt: "Contexto da reunião", in: l)).font(.headline)
                Spacer()
                Button {
                    s.addFiles(live: live)
                } label: {
                    Label(tr("添加文件", en: "Add Files", fr: "Ajouter des fichiers", es: "Añadir archivos", pt: "Adicionar arquivos", in: l), systemImage: "paperclip")
                }
            }
            TextEditor(
                text: Binding(
                    get: { live ? s.meeting?.context ?? "" : s.draft.context },
                    set: { value in
                        if live { s.meeting?.context = value; s.saveCurrent() } else { s.draft.context = value }
                    })
            ).font(.body).scrollContentBackground(.hidden).padding(8).frame(minHeight: 92)
                .background(.background, in: RoundedRectangle(cornerRadius: 9)).overlay(
                    RoundedRectangle(cornerRadius: 9).stroke(.secondary.opacity(0.25)))
            ForEach(live ? s.meeting?.files ?? [] : s.draft.files) { file in
                HStack {
                    Label(file.name, systemImage: "doc.text")
                    Text(tr("\(file.text.count) 字", en: "\(file.text.count) chars", fr: "\(file.text.count) car.", es: "\(file.text.count) car.", pt: "\(file.text.count) caracteres", in: l)).foregroundStyle(.secondary)
                    Spacer()
                    Button(tr("移除", en: "Remove", fr: "Retirer", es: "Quitar", pt: "Remover", in: l)) {
                        if live {
                            s.meeting?.files.removeAll { $0.id == file.id }; s.saveCurrent()
                        } else {
                            s.draft.files.removeAll { $0.id == file.id }
                        }
                    }
                }
            }
            Text(tr(
                "可填写议程、术语或个人经历。提问时会发送完整转录、背景和文件文字给启用的模型。",
                en: "Add an agenda, glossary, or background notes. Full transcript, context, and extracted file text are sent to the active model when you ask.",
                fr: "Ajoute un ordre du jour, un glossaire ou tes notes. La transcription complète, le contexte et les fichiers extraits sont envoyés au modèle actif.",
                es: "Añade agenda, glosario o notas personales. Al preguntar, se envían la transcripción completa, el contexto y el texto de los archivos al modelo activo.",
                pt: "Inclua uma pauta, um glossário ou notas. Ao fazer uma pergunta, você envia ao modelo ativo a transcrição completa, o contexto e o texto extraído dos arquivos.",
                in: l)).font(.caption).foregroundStyle(.secondary)
        }
    }
}
struct Meter: View {
    @ObservedObject var meters: Meters
    let src: Source
    let lang: AppLanguage
    var body: some View {
        let level = meters.levels[src] ?? 0
        HStack {
            Label(src.label(in: lang), systemImage: src == .mic ? "mic" : "speaker.wave.2").frame(
                width: 112, alignment: .leading)
            ProgressView(value: level).tint(.jade)
            Text("\(Int((level * 100).rounded()))%").monospacedDigit().frame(width: 44, alignment: .trailing)
        }
    }
}
