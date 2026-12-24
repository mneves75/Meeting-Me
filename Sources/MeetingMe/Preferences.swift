import Speech
import SwiftUI
import Translation

enum PrefTab: CaseIterable, Hashable {
    case audio, speech, translation, models, prompts, appearance, shortcuts, secrets, general
    var icon: String {
        switch self {
        case .audio: return "waveform"
        case .speech: return "text.bubble"
        case .translation: return "translate"
        case .models: return "cpu"
        case .prompts: return "text.alignleft"
        case .appearance: return "macwindow"
        case .shortcuts: return "keyboard"
        case .secrets: return "key"
        case .general: return "gearshape"
        }
    }
    func title(in lang: AppLanguage) -> String {
        switch self {
        case .audio: return tr("声音", en: "Audio", fr: "Audio", es: "Audio", pt: "Áudio", in: lang)
        case .speech: return tr("转录", en: "Speech", fr: "Dictée", es: "Voz", pt: "Fala", in: lang)
        case .translation: return tr("翻译", en: "Translate", fr: "Traduire", es: "Traducir", pt: "Traduzir", in: lang)
        case .models: return tr("回答模型", en: "Models", fr: "Modèles", es: "Modelos", pt: "Modelos", in: lang)
        case .prompts: return tr("提示词", en: "Prompts", fr: "Prompts", es: "Prompts", pt: "Prompts", in: lang)
        case .appearance: return tr("小窗与截图", en: "Panel", fr: "Fenêtre", es: "Panel", pt: "Painel", in: lang)
        case .shortcuts: return tr("快捷键", en: "Shortcuts", fr: "Raccourcis", es: "Atajos", pt: "Atalhos", in: lang)
        case .secrets: return tr("密钥", en: "Keys", fr: "Clés", es: "Claves", pt: "Chaves", in: lang)
        case .general: return tr("通用", en: "General", fr: "Général", es: "General", pt: "Geral", in: lang)
        }
    }
}

struct Preferences: View {
    @ObservedObject var s: Session
    var body: some View {
        let l = s.lang
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(PrefTab.allCases, id: \.self) { item in
                    Button {
                        s.prefTab = item
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: item.icon).font(.title3)
                            Text(item.title(in: l)).font(.callout.weight(.medium)).lineLimit(1)
                        }.frame(maxWidth: .infinity).padding(.vertical, 10)
                            .foregroundStyle(s.prefTab == item ? Color.jade : Color.secondary)
                            .background(
                                s.prefTab == item ? Color.jade.opacity(0.12) : .clear,
                                in: RoundedRectangle(cornerRadius: 10)
                            ).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            switch s.prefTab {
            case .audio: AudioSettings(s: s)
            case .speech: SpeechSettings(s: s).disabled(s.active || s.changing || s.importing)
            case .translation: TranslationSettings(s: s).disabled(s.active || s.changing)
            case .models: ModelSettings(s: s, onOpenSecrets: { s.prefTab = .secrets })
            case .shortcuts: if let keys = s.windows?.keys { ShortcutEditor(s: s, keys: keys) }
            case .prompts: PromptSettings(s: s)
            case .appearance: Form { AppearanceSettings(s: s) }.formStyle(.grouped)
            case .general:
                Form {
                    Section(tr("界面语言", en: "Interface Language", fr: "Langue de l'interface", es: "Idioma de la interfaz", pt: "Idioma da interface", in: l)) {
                        Picker(tr("应用界面语言", en: "App Interface Language", fr: "Langue de l'application", es: "Idioma de la aplicación", pt: "Idioma da interface do app", in: l), selection: $s.settings.uiLanguage) {
                            ForEach(AppLanguage.allCases) { choice in
                                Text(choice.pickerLabel(in: l)).tag(choice)
                            }
                        }
                        Text(tr(
                            "仅控制界面文案与默认提示词模板语言，不影响单独设置的 AI 回答语言。",
                            en: "Controls app interface labels and default prompt templates independently of your AI reply language.",
                            fr: "Contrôle la langue de l'interface et des modèles de prompts, indépendamment de la langue des réponses IA.",
                            es: "Controla la interfaz y las plantillas de prompts de forma independiente del idioma de respuesta de la IA.",
                            pt: "Define os textos da interface e os modelos de prompt padrão, independentemente do idioma das respostas da IA.",
                            in: l)).font(.caption).foregroundStyle(.secondary)
                    }
                    Section(tr("AI 默认回答语言", en: "Default AI Reply Language", fr: "Langue par défaut des réponses IA", es: "Idioma predeterminado de respuestas IA", pt: "Idioma padrão das respostas da IA", in: l)) {
                        ReplyLanguagePicker(replyLanguage: $s.settings.replyLanguage, uiLanguage: l)
                        Text(tr(
                            "通过 {targetlanguage} 变量传入提示词；手动修改某条提示词并去掉 {targetlanguage} 时，可直接覆盖此设置。",
                            en: "Passed to prompts via {targetlanguage}. Editing a prompt without {targetlanguage} overrides this setting.",
                            fr: "Transmis aux prompts via {targetlanguage}. Modifier un prompt sans {targetlanguage} remplace ce réglage.",
                            es: "Se pasa a los prompts mediante {targetlanguage}. Editar un prompt sin {targetlanguage} anula este ajuste.",
                            pt: "Os prompts recebem o idioma em {targetlanguage}. Se o prompt não incluir {targetlanguage}, ele terá prioridade sobre este ajuste.",
                            in: l)).font(.caption).foregroundStyle(.secondary)
                    }
                    Section(tr("自动结束", en: "Auto-Stop", fr: "Arrêt automatique", es: "Cierre automático", pt: "Encerramento automático", in: l)) {
                        Toggle(
                            tr("长时间无转录和操作时自动结束会议", en: "Auto-end meeting after inactivity", fr: "Terminer automatiquement après inactivité", es: "Finalizar reunión automáticamente por inactividad", pt: "Encerrar a reunião após um período de inatividade", in: l),
                            isOn: Binding(
                                get: { s.settings.autoStopMinutes > 0 },
                                set: { s.settings.autoStopMinutes = $0 ? 5 : 0 }
                            )
                        )
                        if s.settings.autoStopMinutes > 0 {
                            Stepper(
                                tr(
                                    "无活动 \(s.settings.autoStopMinutes) 分钟后开始 1 分钟倒计时",
                                    en: "Start 1-min countdown after \(s.settings.autoStopMinutes) min of inactivity",
                                    fr: "Compte à rebours d'1 min après \(s.settings.autoStopMinutes) min d'inactivité",
                                    es: "Cuenta regresiva de 1 min tras \(s.settings.autoStopMinutes) min sin actividad",
                                    pt: "Iniciar contagem regressiva de 1 minuto após \(s.settings.autoStopMinutes) min de inatividade",
                                    in: l),
                                value: $s.settings.autoStopMinutes, in: 1...60)
                        }
                        Text(tr(
                            "倒计时期间可随时取消并重置计时；隐身模式下自动结束后静默保存，不会弹出主窗口。",
                            en: "You can cancel and reset the timer during the countdown. In Stealth Mode, auto-stop saves silently without popping up the main window.",
                            fr: "Tu peux annuler et réinitialiser pendant le compte à rebours. En mode discret, l'arrêt automatique enregistre sans ouvrir la fenêtre principale.",
                            es: "Puedes cancelar y reiniciar durante la cuenta regresiva. En modo oculto, el cierre automático guarda en silencio sin abrir la ventana principal.",
                            pt: "Durante a contagem, você pode cancelar e reiniciar o temporizador. No modo discreto, a reunião é salva automaticamente sem abrir a janela principal.",
                            in: l)).font(.caption).foregroundStyle(.secondary)
                    }
                    Section(tr("会议记录", en: "Meeting History", fr: "Historique des réunions", es: "Historial de reuniones", pt: "Histórico de reuniões", in: l)) {
                        Toggle(tr("删除记录时将会议文件夹一起移到废纸篓", en: "Move meeting folder to Trash when deleting a record", fr: "Déplacer le dossier dans la Corbeille lors de la suppression", es: "Mover la carpeta de la reunión a la Papelera al eliminar", pt: "Mover a pasta da reunião para o Lixo ao excluir um registro", in: l), isOn: $s.settings.trashMeetingFiles)
                        Text(tr(
                            "默认仅从历史中移除。开启后会同时移走录音、转录、截图和会议资料。导入前的源文件保留。",
                            en: "By default, records are only hidden from history. Enabling this also trashes recordings, transcripts, screenshots, and notes. Original imported files remain untouched.",
                            fr: "Par défaut, la réunion est seulement retirée de l'historique. Cette option déplace aussi l'audio, la transcription, les captures et notes. Les fichiers importés d'origine sont conservés.",
                            es: "Por defecto solo se oculta del historial. Si lo activas, también se envían a la Papelera el audio, la transcripción, las capturas y notas. Los archivos importados originales se conservan.",
                            pt: "Por padrão, os registros só deixam de aparecer no histórico. Com esta opção, gravações, transcrições, capturas de tela e notas também vão para o Lixo. Os arquivos originais importados são mantidos.",
                            in: l))
                    }
                    IconSettings(s: s)
                    CompanionSettingsSection(s: s)
                    Section(tr("本地文档知识库（RAG）", en: "Knowledge Base (RAG)", fr: "Base documentaire (RAG)", es: "Base documental (RAG)", pt: "Base de conhecimento (RAG)", in: l)) {
                        Toggle(
                            tr("启用 RAG 知识库模块", en: "Enable RAG Knowledge Module", fr: "Activer le module RAG", es: "Activar módulo RAG", pt: "Ativar base de conhecimento RAG", in: l),
                            isOn: $s.settings.ragModuleEnabled
                        )
                        if !s.settings.ragModuleEnabled {
                            Toggle(
                                tr("在侧边栏显示「文档」", en: "Show \"Documents\" in Sidebar", fr: "Afficher « Documents » dans la barre latérale", es: "Mostrar «Documentos» en la barra lateral", pt: "Mostrar “Documentos” na barra lateral", in: l),
                                isOn: $s.settings.showDocumentsWhenRAGDisabled
                            )
                            Text(tr(
                                "关闭后将从左侧栏完全隐藏「文档」入口，彻底隐藏 RAG 功能。",
                                en: "Turn off to completely hide the Documents tab from the sidebar.",
                                fr: "Désactive pour masquer totalement l'onglet Documents de la barre latérale.",
                                es: "Desactívalo para ocultar por completo la pestaña Documentos de la barra lateral.",
                                pt: "Desative para ocultar a aba Documentos da barra lateral.",
                                in: l)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    UpdateSettingsSection(s: s)
                    Section(tr("关于", en: "About", fr: "À propos", es: "Acerca de", pt: "Sobre", in: l)) {
                        let version = s.updater.currentVersion
                        LabeledContent("Meeting Me", value: "v\(version)")
                        Text("Meeting Me")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }.formStyle(.grouped)
            case .secrets: Secrets(s: s)
            }
        }.onChange(of: s.prefTab) { _, _ in if s.preview { Task { await s.stop() } } }
    }
}
struct AudioSettings: View {
    @ObservedObject var s: Session
    @State private var inputs = [Device]()
    @State private var outputs = [Device]()
    private func refreshDevices() async {
        let pair = await Task.detached { (Device.list(.mic), Device.list(.system)) }.value
        inputs = pair.0; outputs = pair.1
    }
    var body: some View {
        let l = s.lang
        Form {
            Section(tr("采集范围", en: "Capture Sources", fr: "Sources audio", es: "Fuentes de captura", pt: "Fontes de captura", in: l)) {
                Picker(tr("会议模式", en: "Meeting Mode", fr: "Mode de réunion", es: "Modo de reunión", pt: "Modo de reunião", in: l), selection: $s.settings.mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.title(in: l)).tag($0) }
                }.disabled(s.active || s.changing)
                Text(s.settings.mode.detail(in: l)).foregroundStyle(.secondary)
                if s.settings.mode != .listen {
                    Picker(tr("输入设备", en: "Input Device", fr: "Périphérique d'entrée", es: "Dispositivo de entrada", pt: "Dispositivo de entrada", in: l), selection: $s.settings.mic) {
                        Text(tr("系统默认麦克风", en: "System Default Microphone", fr: "Micro système par défaut", es: "Micrófono predeterminado del sistema", pt: "Microfone padrão do sistema", in: l)).tag("")
                        ForEach(inputs) { Text($0.name).tag($0.id) }
                    }.disabled(s.changing)
                    Toggle(tr("开始时优先从 Core Audio 直接读取麦克风", en: "Prefer direct Core Audio microphone input on start", fr: "Préférer l'entrée micro directe Core Audio au démarrage", es: "Preferir entrada directa de micrófono Core Audio al iniciar", pt: "Preferir entrada direta do microfone pelo Core Audio ao iniciar", in: l), isOn: $s.settings.directMic).disabled(
                        s.changing || s.active)
                    if s.active {
                        HStack {
                            Text(
                                s.directMic
                                    ? tr("采集方式 · Core Audio 直接输入", en: "Capture · Core Audio Direct", fr: "Capture · Core Audio directe", es: "Captura · Core Audio directa", pt: "Captura · Core Audio direto", in: l)
                                    : tr("采集方式 · 共享输入", en: "Capture · Shared Input", fr: "Capture · Entrée partagée", es: "Captura · Entrada compartida", pt: "Captura · Entrada compartilhada", in: l))
                            Spacer()
                            Button(tr("切换采集方式", en: "Switch Mode", fr: "Changer de mode", es: "Cambiar modo", pt: "Trocar modo", in: l)) { s.switchMicrophone() }
                            Button(tr("重新连接麦克风", en: "Reconnect Mic", fr: "Reconnecter le micro", es: "Reconectar mic", pt: "Reconectar microfone", in: l)) { s.restart(.mic) }
                        }.disabled(s.changing)
                    }
                }
                if s.settings.mode != .room {
                    Picker(tr("输出设备", en: "Output Device", fr: "Périphérique de sortie", es: "Dispositivo de salida", pt: "Dispositivo de saída", in: l), selection: $s.settings.output) {
                        Text(tr("所有系统输出", en: "All System Output", fr: "Toute la sortie système", es: "Toda la salida del sistema", pt: "Toda a saída do sistema", in: l)).tag("")
                        ForEach(outputs) { Text($0.name).tag($0.id) }
                    }.disabled(s.active || s.changing)
                    if s.settings.output.isEmpty {
                        Toggle(tr("使用 ScreenCaptureKit 采集系统声音", en: "Capture system audio with ScreenCaptureKit", fr: "Capturer l'audio système avec ScreenCaptureKit", es: "Capturar audio del sistema con ScreenCaptureKit", pt: "Capturar áudio do sistema com o ScreenCaptureKit", in: l), isOn: $s.settings.useScreenAudio).disabled(
                            s.active || s.changing)
                    }
                }
                Button(tr("刷新设备", en: "Refresh Devices", fr: "Actualiser les périphériques", es: "Actualizar dispositivos", pt: "Atualizar dispositivos", in: l)) {
                    Task { await refreshDevices() }
                }
            }
            Section(tr("实时电平", en: "Live Levels", fr: "Niveaux en direct", es: "Niveles en vivo", pt: "Níveis ao vivo", in: l)) {
                ForEach(s.settings.mode.sources, id: \.self) { src in
                    Meter(meters: s.meters, src: src, lang: s.lang)
                    if s.recording {
                        LabeledContent(
                            src.label(in: l) + tr("转录", en: " ASR", fr: " · Transcription", es: " · Transcripción", pt: " ASR", in: l),
                            value: s.currentASR[src]?.title(in: l) ?? tr("未连接", en: "Disconnected", fr: "Déconnecté", es: "Desconectado", pt: "Desconectado", in: l))
                    }
                }
                if !s.recording {
                    Button(
                        s.preview
                            ? tr("停止测试", en: "Stop Test", fr: "Arrêter le test", es: "Detener prueba", pt: "Parar teste", in: l)
                            : tr("测试声音", en: "Test Audio", fr: "Tester l'audio", es: "Probar audio", pt: "Testar áudio", in: l)
                    ) {
                        Task { if s.preview { await s.stop() } else { await s.start(test: true) } }
                    }.disabled(s.changing)
                    Text(tr("测试期间不录音、不上传。", en: "Nothing is recorded or uploaded during testing.", fr: "Aucun enregistrement ni envoi pendant le test.", es: "No se graba ni se sube nada durante la prueba.", pt: "Durante o teste, nada é gravado ou enviado.", in: l)).font(.caption)
                }
                Stepper(
                    tr("连续 \(s.settings.silence) 秒无声时提醒", en: "Warn after \(s.settings.silence)s of silence", fr: "Alerter après \(s.settings.silence) s de silence", es: "Avisar tras \(s.settings.silence) s de silencio", pt: "Avisar após \(s.settings.silence) s de silêncio", in: l),
                    value: $s.settings.silence, in: 5...180, step: 5)
            }
        }.formStyle(.grouped).task { await refreshDevices() }
    }
}
struct SpeechSettings: View {
    @ObservedObject var s: Session
    @State private var reserved = Set<String>()
    @State private var installed = Set<String>()
    @State private var resolved = [String: Locale]()
    @State private var checked = Set<String>()
    @State private var status = ""
    @State private var working = false
    @State private var configuringSecret: SecretTarget?
    @State private var secretRevision = 0
    func refresh() async {
        let choices = s.settings.speechPacks
        guard #available(macOS 26.0, *) else {
            resolved = [:]
            installed = []
            reserved = []
            checked = Set(choices)
            return
        }
        var locales = [String: Locale]()
        for code in choices {
            locales[code] = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: code))
        }
        let local = await SpeechTranscriber.installedLocales
        let kept = await AssetInventory.reservedLocales
        guard !Task.isCancelled, choices == s.settings.speechPacks else { return }
        resolved = locales
        installed = Set(choices.filter { code in locales[code].map { local.contains($0) } ?? false })
        reserved = Set(choices.filter { code in locales[code].map { kept.contains($0) } ?? false })
        checked = Set(choices)
    }
    func release(_ code: String) {
        guard #available(macOS 26.0, *) else { return }
        let l = s.lang
        guard let locale = resolved[code] else { return }
        working = true
        Task {
            let removed = await AssetInventory.release(reservedLocale: locale)
            status = removed
                ? tr("已取消保留，macOS 将按需清理。", en: "Reservation released; macOS will reclaim space as needed.", fr: "Réservation libérée ; macOS nettoiera au besoin.", es: "Reserva liberada; macOS limpiará el espacio si lo necesita.", pt: "Reserva liberada. O macOS recuperará o espaço quando precisar.", in: l)
                : tr("未能取消保留，请刷新后重试。", en: "Could not release reservation. Refresh and try again.", fr: "Impossible de libérer la réservation. Actualise et réessaie.", es: "No se pudo liberar la reserva. Actualiza e inténtalo de nuevo.", pt: "Não foi possível liberar a reserva. Atualize e tente de novo.", in: l)
            await refresh()
            working = false
        }
    }
    func install(_ code: String) {
        let l = s.lang
        working = true; status = tr("正在安装 ", en: "Installing ", fr: "Installation de ", es: "Instalando ", pt: "Instalando ", in: l) + code
        Task {
            do {
                try await Recognition.install(code)
                status = tr("安装完成", en: "Installed", fr: "Installé", es: "Instalado", pt: "Instalado", in: l)
            } catch {
                status = error.localizedDescription
            }
            await refresh(); working = false
        }
    }
    var body: some View {
        let l = s.lang
        let _ = secretRevision
        let selectable = s.settings.selectableASRChoices()
        let configuredOnline = ASR.onlineChoices.filter { s.settings.isOnlineASRConfigured($0) }
        Form {
            Section(tr("语音识别", en: "Speech Recognition", fr: "Reconnaissance vocale", es: "Reconocimiento de voz", pt: "Reconhecimento de fala", in: l)) {
                Picker(tr("转录服务", en: "Transcription Engine", fr: "Moteur de transcription", es: "Motor de transcripción", pt: "Serviço de transcrição", in: l), selection: $s.settings.asr) {
                    ForEach(selectable, id: \.self) { Text($0.title(in: l)).tag($0) }
                }
                LanguageChoice(
                    title: tr("主要语言", en: "Primary Language", fr: "Langue principale", es: "Idioma principal", pt: "Idioma principal", in: l),
                    code: $s.settings.speech, apple: s.settings.asr == .apple,
                    installed: installed, lang: l)
                LanguageChoice(
                    title: tr("麦克风语言", en: "Microphone Language", fr: "Langue du micro", es: "Idioma del micrófono", pt: "Idioma do microfone", in: l),
                    code: $s.settings.micSpeech, apple: s.settings.asr == .apple,
                    installed: installed, inherit: true, lang: l)
                switch s.settings.asr {
                case .whisper:
                    TextField(tr("whisper.cpp 服务地址", en: "whisper.cpp Server URL", fr: "URL du serveur whisper.cpp", es: "URL del servidor whisper.cpp", pt: "URL do servidor whisper.cpp", in: l), text: $s.settings.whisper)
                case .mlx, .qwenSmall, .qwenLarge:
                    if let model = s.settings.asr.localModel { MLXControls(s: s, model: model) }
                case .nemo:
                    PreparationView(model: s.preparation, controls: true, lang: l)
                case .soniox:
                    TextField(tr("流式模型", en: "Streaming Model", fr: "Modèle streaming", es: "Modelo en streaming", pt: "Modelo de streaming", in: l), text: $s.settings.sonioxModel)
                case .deepgram:
                    TextField(tr("Deepgram 模型", en: "Deepgram Model", fr: "Modèle Deepgram", es: "Modelo Deepgram", pt: "Modelo da Deepgram", in: l), text: $s.settings.deepgramModel)
                    HStack(spacing: 6) {
                        Text(tr("实时流式 WebSocket（自动识别使用 language=multi）", en: "Real-time streaming WebSocket (uses language=multi on Auto)", fr: "Streaming WebSocket temps réel (language=multi en Auto)", es: "WebSocket en tiempo real (usa language=multi en Auto)", pt: "WebSocket em tempo real (usa language=multi no modo automático)", in: l))
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        ForEach(["nova-3", "nova-2"], id: \.self) { m in
                            Button(m) { s.settings.deepgramModel = m }.controlSize(.mini)
                        }
                    }
                case .openai:
                    TextField(tr("OpenAI 转录模型", en: "OpenAI STT Model", fr: "Modèle STT OpenAI", es: "Modelo STT OpenAI", pt: "Modelo de transcrição da OpenAI", in: l), text: $s.settings.openaiSTTModel)
                    HStack(spacing: 6) {
                        Text(tr("复用「密钥」页中的 OpenAI API Key", en: "Shares the OpenAI API key configured in Keys", fr: "Partage la clé API OpenAI configurée dans Clés", es: "Comparte la clave API de OpenAI de Claves", pt: "Usa a chave de API da OpenAI configurada em Chaves", in: l))
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        ForEach(["gpt-4o-mini-transcribe", "gpt-4o-transcribe", "whisper-1"], id: \.self) { m in
                            Button(m) { s.settings.openaiSTTModel = m }.controlSize(.mini)
                        }
                    }
                case .elevenlabs:
                    TextField(tr("ElevenLabs 模型", en: "ElevenLabs Model", fr: "Modèle ElevenLabs", es: "Modelo ElevenLabs", pt: "Modelo da ElevenLabs", in: l), text: $s.settings.elevenlabsModel)
                    Text(tr("使用 Scribe API（/v1/speech-to-text），请在「密钥」页配置 ElevenLabs API Key。", en: "Uses Scribe API (/v1/speech-to-text). Set ElevenLabs key in Keys.", fr: "Utilise l'API Scribe (/v1/speech-to-text). Renseigne la clé dans Clés.", es: "Usa la API Scribe (/v1/speech-to-text). Configura la clave en Claves.", pt: "Usa a API Scribe (/v1/speech-to-text). Configure a chave da ElevenLabs em Chaves.", in: l))
                        .font(.caption).foregroundStyle(.secondary)
                case .azure:
                    TextField(tr("Azure 服务区域（如 eastus）", en: "Azure Region (e.g. eastus)", fr: "Région Azure (ex. eastus)", es: "Región Azure (p. ej. eastus)", pt: "Região do Azure (por exemplo, eastus)", in: l), text: $s.settings.azureSpeechRegion)
                    HStack(spacing: 6) {
                        Text(tr("使用 Azure Fast Transcription API，密钥在「密钥」页配置", en: "Uses Azure Fast Transcription API; set key in Keys", fr: "Utilise Azure Fast Transcription ; clé dans Clés", es: "Usa Azure Fast Transcription; clave en Claves", pt: "Usa a API de transcrição rápida do Azure. Configure a chave em Chaves.", in: l))
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        ForEach(["eastus", "westeurope", "eastasia", "japaneast"], id: \.self) { r in
                            Button(r) { s.settings.azureSpeechRegion = r }.controlSize(.mini)
                        }
                    }
                case .ibmWatson:
                    TextField(tr("IBM Watson 实例地址", en: "IBM Watson Instance URL", fr: "URL d'instance IBM Watson", es: "URL de instancia IBM Watson", pt: "URL da instância do IBM Watson", in: l), text: $s.settings.ibmWatsonURL)
                    TextField(tr("语言模型（留空自动匹配）", en: "Language Model (blank = auto)", fr: "Modèle de langue (vide = auto)", es: "Modelo de idioma (vacío = auto)", pt: "Modelo de idioma (em branco para seleção automática)", in: l), text: $s.settings.ibmWatsonModel)
                    Text(tr("例：https://api.us-south.speech-to-text.watson.cloud.ibm.com/instances/<id>，密钥在「密钥」页配置。", en: "e.g. https://api.us-south.speech-to-text.watson.cloud.ibm.com/instances/<id>. Set IAM key in Keys.", fr: "Ex. https://api.us-south.speech-to-text.watson.cloud.ibm.com/instances/<id>. Clé IAM dans Clés.", es: "Ej. https://api.us-south.speech-to-text.watson.cloud.ibm.com/instances/<id>. Clave IAM en Claves.", pt: "Exemplo de URL da instância — https://api.us-south.speech-to-text.watson.cloud.ibm.com/instances/<id>. Configure a chave IAM em Chaves.", in: l))
                        .font(.caption).foregroundStyle(.secondary)
                case .nvidiaRiva:
                    TextField(tr("NVIDIA Riva / NIM 地址", en: "NVIDIA Riva / NIM Endpoint", fr: "Endpoint NVIDIA Riva / NIM", es: "Endpoint NVIDIA Riva / NIM", pt: "Endpoint NVIDIA Riva / NIM", in: l), text: $s.settings.nvidiaRivaURL)
                    TextField(tr("模型名称（可选）", en: "Model Name (optional)", fr: "Nom du modèle (optionnel)", es: "Nombre del modelo (opcional)", pt: "Nome do modelo (opcional)", in: l), text: $s.settings.nvidiaRivaModel)
                    Text(tr("支持本地 Riva/NIM HTTP 端点（默认 http://127.0.0.1:9000/v1/audio/transcriptions）。Riva 转录仅向 nvidia.com 子域名的 HTTPS 地址发送 NVIDIA 密钥。", en: "Supports local Riva/NIM HTTP REST endpoints (default http://127.0.0.1:9000/v1/audio/transcriptions). Riva transcription sends the NVIDIA key only to HTTPS subdomains of nvidia.com.", fr: "Compatible avec Riva/NIM HTTP REST (défaut http://127.0.0.1:9000/v1/audio/transcriptions). La transcription Riva envoie la clé NVIDIA uniquement aux sous-domaines de nvidia.com via HTTPS.", es: "Compatible con endpoints HTTP REST de Riva/NIM (por defecto http://127.0.0.1:9000/v1/audio/transcriptions). La transcripción con Riva solo envía la clave de NVIDIA a subdominios de nvidia.com por HTTPS.", pt: "Aceita endpoints HTTP REST locais do Riva/NIM (por padrão, http://127.0.0.1:9000/v1/audio/transcriptions). A transcrição Riva só envia a chave da NVIDIA a subdomínios de nvidia.com por HTTPS.", in: l))
                        .font(.caption).foregroundStyle(.secondary)
                default: EmptyView()
                }
            }
            Section {
                if configuredOnline.isEmpty {
                    Text(tr(
                        "尚未配置任何联网转录服务。点击右上角「添加联网转录」按需配置，打开后才会出现在上方转录服务菜单中。",
                        en: "No online STT services configured yet. Click Add Online STT to configure one; only configured & enabled engines appear in the engine picker above.",
                        fr: "Aucun service STT en ligne configuré. Clique sur Ajouter STT en ligne pour en activer.",
                        es: "Sin servicios STT en línea configurados. Pulsa Añadir STT en línea para activar los que necesites.",
                        pt: "Nenhum serviço de transcrição online configurado. Clique em Adicionar transcrição online para configurar um. O seletor acima mostra apenas os serviços configurados e ativos.",
                        in: l))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(configuredOnline, id: \.self) { engine in
                        HStack {
                            Toggle(
                                engine.title(in: l),
                                isOn: Binding(
                                    get: { s.settings.enabledOnlineASR.contains(engine) },
                                    set: { s.settings.setOnlineASR(engine, enabled: $0) }
                                )
                            )
                            Spacer()
                            if let target = SecretTarget.forOnlineASR(engine) {
                                Button(tr("配置", en: "Edit", fr: "Modifier", es: "Editar", pt: "Editar", in: l)) {
                                    configuringSecret = target
                                }
                                .buttonStyle(.link)
                                .font(.caption)
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text(tr("联网转录服务（仅已配置且打开项可选）", en: "Online STT Services (Configured & Enabled Only)", fr: "Services STT en ligne (configurés et activés)", es: "Servicios STT en línea (configurados y activos)", pt: "Transcrição online (somente serviços configurados e ativos)", in: l))
                    Spacer()
                    Menu {
                        ForEach(ASR.onlineChoices, id: \.self) { engine in
                            let configured = s.settings.isOnlineASRConfigured(engine)
                            Button {
                                if engine == .whisper || (engine == .nvidiaRiva && configured) {
                                    s.settings.setOnlineASR(engine, enabled: true)
                                    s.settings.asr = engine
                                } else if configured {
                                    s.settings.setOnlineASR(engine, enabled: true)
                                    s.settings.asr = engine
                                } else if engine == .nvidiaRiva {
                                    s.settings.setOnlineASR(.nvidiaRiva, enabled: true)
                                    s.settings.asr = .nvidiaRiva
                                } else if let target = SecretTarget.forOnlineASR(engine) {
                                    configuringSecret = target
                                }
                            } label: {
                                Text((configured ? "✓ " : "") + engine.title(in: l))
                            }
                        }
                    } label: {
                        Label(tr("添加联网转录", en: "Add Online STT", fr: "Ajouter STT en ligne", es: "Añadir STT en línea", pt: "Adicionar transcrição online", in: l), systemImage: "plus")
                            .font(.caption)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            if (SystemCapabilities.supportsAppleSpeechAnalyzer && s.settings.asr != .apple) || !s.settings.asr.isLocal {
                Section(tr("备用转录", en: "Fallback Transcription", fr: "Transcription de secours", es: "Transcripción de respaldo", pt: "Transcrição alternativa", in: l)) {
                    if !s.settings.asr.isLocal {
                        Picker(tr("联网失败时", en: "On Cloud Failure", fr: "En cas d'erreur cloud", es: "Si falla la nube", pt: "Se o serviço em nuvem falhar", in: l), selection: $s.settings.backupASR) {
                            ForEach(ASR.availableLocalChoices, id: \.self) { Text($0.title(in: l)).tag($0) }
                        }
                        if let model = s.settings.backupASR.localModel { MLXControls(s: s, model: model) }
                        if s.settings.backupASR == .nemo { PreparationView(model: s.preparation, controls: true, lang: l) }
                    }
                    if SystemCapabilities.supportsAppleSpeechAnalyzer {
                        LanguageChoice(
                            title: tr("Apple 备用语言", en: "Apple Fallback Language", fr: "Langue de secours Apple", es: "Idioma de respaldo Apple", pt: "Idioma alternativo da Apple", in: l),
                            code: $s.settings.appleBackupLanguage,
                            apple: true, installed: installed, inherit: true, backup: true, lang: l)
                    }
                }
            }
            if SystemCapabilities.supportsAppleSpeechAnalyzer && s.settings.asr == .apple && [s.settings.speech, s.settings.micSpeech].contains("auto") {
                Section(tr("自动识别所需模型", en: "Model Required for Auto-Detect", fr: "Modèle requis pour l'auto-détection", es: "Modelo necesario para detección automática", pt: "Modelo necessário para detecção automática", in: l)) {
                    MLXControls(s: s, model: .small)
                }
            }
            if SystemCapabilities.supportsAppleSpeechAnalyzer {
                Section {
                    ForEach(s.settings.speechPacks, id: \.self) { code in
                        HStack {
                            Text(SpeechLanguages.name(code, in: l))
                            Spacer()
                            if !checked.contains(code) {
                                ProgressView().controlSize(.small)
                            } else if resolved[code] == nil {
                                Text(tr("不支持此语言", en: "Unsupported", fr: "Non pris en charge", es: "No compatible", pt: "Incompatível", in: l)).foregroundStyle(.secondary)
                            } else if installed.contains(code) {
                                Text(tr("已离线", en: "Offline Ready", fr: "Hors ligne", es: "Sin conexión", pt: "Pronto para uso offline", in: l)).foregroundStyle(.secondary)
                                Menu {
                                    if reserved.contains(code) {
                                        Button(tr("取消保留，由系统按需清理", en: "Release Reservation", fr: "Libérer la réservation", es: "Liberar reserva", pt: "Liberar reserva", in: l)) { release(code) }
                                    } else {
                                        Button(tr("保持离线可用", en: "Keep Available Offline", fr: "Garder hors ligne", es: "Mantener sin conexión", pt: "Manter disponível offline", in: l)) { install(code) }
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(working)
                            } else {
                                Button(tr("下载", en: "Download", fr: "Télécharger", es: "Descargar", pt: "Baixar", in: l)) { install(code) }.disabled(working)
                            }
                        }
                    }
                    if !status.isEmpty { Text(status).font(.callout) }
                } header: {
                    HStack {
                        Text(tr("Apple Speech 离线语言", en: "Apple Speech Offline Languages", fr: "Langues hors ligne Apple Speech", es: "Idiomas sin conexión de Apple Speech", pt: "Idiomas offline do reconhecimento de fala da Apple", in: l))
                        Spacer()
                        Button {
                            Task { await refresh() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.plain).accessibilityLabel(tr("刷新语言包", en: "Refresh Language Packs", fr: "Actualiser les packs", es: "Actualizar idiomas", pt: "Atualizar pacotes de idiomas", in: l))
                    }
                }
            } else {
                Section("Apple Speech") {
                    Text(tr(
                        "Apple Speech 离线转录需要 macOS 26 及以上版本。在 macOS 15 上可使用 Nemotron 3.5（Core ML / MLX）、Qwen3-ASR（MLX）、本地 Whisper 或云端转录服务。",
                        en: "Apple Speech offline transcription requires macOS 26 or later. On macOS 15, use Nemotron 3.5 (Core ML / MLX), Qwen3-ASR (MLX), Local Whisper, or a cloud transcription engine.",
                        fr: "La transcription hors ligne Apple Speech nécessite macOS 26 ou ultérieur. Sous macOS 15, utilise Nemotron 3.5 (Core ML / MLX), Qwen3-ASR (MLX), Whisper local ou un service cloud.",
                        es: "La transcripción sin conexión de Apple Speech requiere macOS 26 o posterior. En macOS 15, usa Nemotron 3.5 (Core ML / MLX), Qwen3-ASR (MLX), Whisper local o un motor en la nube.",
                        pt: "A transcrição offline da Apple requer o macOS 26 ou posterior. No macOS 15, use Nemotron 3.5 (Core ML ou MLX), Qwen3-ASR (MLX), Whisper local ou um serviço de transcrição na nuvem.",
                        in: l)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }.formStyle(.grouped).task(id: s.settings.speechPacks) { await refresh() }
            .sheet(item: $configuringSecret) { target in
                SecretEditorSheet(s: s, target: target, lang: l, enableSTTOnSave: true) {
                    secretRevision += 1
                    if let asr = target.associatedOnlineASR, s.settings.isOnlineASRConfigured(asr) {
                        s.settings.setOnlineASR(asr, enabled: true)
                    }
                }
            }
    }
}
struct MLXControls: View {
    @ObservedObject var s: Session
    let model: LocalModel
    @State private var confirming = false
    var body: some View {
        let l = s.lang
        HStack {
            Text(model.rawValue)
            Spacer()
            Text(ByteCountFormatter.string(fromByteCount: Int64(model.bytes), countStyle: .file)).foregroundStyle(
                .secondary)
            if model.installed {
                Text(tr("已安装", en: "Installed", fr: "Installé", es: "Instalado", pt: "Instalado", in: l))
                Button(tr("删除模型", en: "Remove", fr: "Supprimer", es: "Eliminar", pt: "Remover", in: l)) { confirming = true }
            } else {
                Button(tr("下载模型", en: "Download", fr: "Télécharger", es: "Descargar", pt: "Baixar", in: l)) { s.manage(model, remove: false) }
            }
        }.disabled(s.managingModel != nil)
            .alert(
                tr(
                    "将 \(model.rawValue) 移到废纸篓？",
                    en: "Move \(model.rawValue) to Trash?",
                    fr: "Placer \(model.rawValue) dans la Corbeille ?",
                    es: "¿Mover \(model.rawValue) a la Papelera?",
                    pt: "Mover \(model.rawValue) para o Lixo?",
                    in: l),
                isPresented: $confirming
            ) {
                Button(tr("删除", en: "Remove", fr: "Supprimer", es: "Eliminar", pt: "Remover", in: l), role: .destructive) { s.manage(model, remove: true) }
                Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: l), role: .cancel) {}
            }
        if s.managingModel == model {
            TimelineView(.periodic(from: .now, by: 0.4)) { _ in
                let fraction = model.downloadFraction
                let downloaded = model.downloadedBytes
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(s.modelStage.isEmpty ? tr("正在准备下载…", en: "Preparing download...", fr: "Préparation…", es: "Preparando…", pt: "Preparando download…", in: l) : s.modelStage)
                            .font(.caption).lineLimit(2)
                        Spacer()
                        if fraction > 0 {
                            Text("\(ByteCountFormatter.string(fromByteCount: Int64(downloaded), countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: Int64(model.bytes), countStyle: .file)) (\(Int(fraction * 100))%)")
                                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    if fraction > 0 {
                        ProgressView(value: fraction).tint(.jade)
                    } else {
                        ProgressView().progressViewStyle(.linear).tint(.jade)
                    }
                }
                .padding(10)
                .background(Color.jade.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        if !s.modelMessage.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(s.modelMessage).font(.caption).textSelection(.enabled)
                if !model.installed {
                    HStack(spacing: 10) {
                        Button(tr("复制 uv 安装命令", en: "Copy uv Install Cmd", fr: "Copier commande uv", es: "Copiar comando uv", pt: "Copiar comando para instalar o uv", in: l)) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("curl -LsSf https://astral.sh/uv/install.sh | sh", forType: .string)
                        }.controlSize(.small)
                        Button(tr("查看 GitHub 排查文档", en: "Open GitHub Guide", fr: "Guide GitHub", es: "Guía en GitHub", pt: "Abrir guia no GitHub", in: l)) {
                            NSWorkspace.shared.open(MLXSpeech.guideURL(in: l))
                        }.buttonStyle(.link).font(.caption)
                    }
                }
            }
        }
        if !s.mlxStatus.isEmpty { Text(s.mlxStatus) }
    }
}
struct HyMTControls: View {
    @ObservedObject var s: Session
    @State private var confirming = false
    var body: some View {
        let l = s.lang
        let spec = HyMTLocal.spec
        let modelExists = HyMTLocal.isModelFileInstalled
        let ready = s.hyMTInstalled && HyMTLocal.ready
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(spec.displayName)
                Text(tr(
                    "本地 Metal GPU 推理 · 支持 102 语种",
                    en: "Local Metal GPU · 102 languages",
                    fr: "GPU Metal local · 102 langues",
                    es: "GPU Metal local · 102 idiomas",
                    pt: "GPU local com Metal · 102 idiomas",
                    in: l))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(ByteCountFormatter.string(fromByteCount: spec.expectedBytes, countStyle: .file))
                .foregroundStyle(.secondary)
            if ready {
                Text(tr("已安装", en: "Installed", fr: "Installé", es: "Instalado", pt: "Instalado", in: l))
                Button(tr("删除模型", en: "Remove", fr: "Supprimer", es: "Eliminar", pt: "Remover", in: l)) { confirming = true }
            } else {
                Button(
                    modelExists
                        ? tr("补全运行时", en: "Install Runtime", fr: "Installer moteur", es: "Instalar motor", pt: "Instalar ambiente de execução", in: l)
                        : tr("下载模型", en: "Download", fr: "Télécharger", es: "Descargar", pt: "Baixar", in: l)
                ) { s.manageHyMT(remove: false) }
                if modelExists {
                    Button(tr("删除模型", en: "Remove", fr: "Supprimer", es: "Eliminar", pt: "Remover", in: l)) { confirming = true }
                }
            }
            if modelExists {
                Button(tr("目录", en: "Folder", fr: "Dossier", es: "Carpeta", pt: "Pasta", in: l)) {
                    try? Store.prepare(HyMTLocal.modelsRoot)
                    NSWorkspace.shared.open(HyMTLocal.modelsRoot)
                }.controlSize(.small)
            }
        }
        .disabled(s.managingAnyModel || s.active)
        .onAppear { s.refreshHyMTState() }
        .alert(
            tr(
                "将 \(spec.displayName) 移到废纸篓？",
                en: "Move \(spec.displayName) to Trash?",
                fr: "Placer \(spec.displayName) dans la Corbeille ?",
                es: "¿Mover \(spec.displayName) a la Papelera?",
                pt: "Mover \(spec.displayName) para o Lixo?",
                in: l),
            isPresented: $confirming
        ) {
            Button(tr("删除", en: "Remove", fr: "Supprimer", es: "Eliminar", pt: "Remover", in: l), role: .destructive) { s.manageHyMT(remove: true) }
            Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: l), role: .cancel) {}
        }
        if s.managingHyMT {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(s.hyMTStage.isEmpty ? tr("正在准备下载…", en: "Preparing download...", fr: "Préparation…", es: "Preparando…", pt: "Preparando download…", in: l) : s.hyMTStage)
                        .font(.caption).lineLimit(2)
                    Spacer()
                    if let frac = s.hyMTProgress, frac > 0 {
                        Text("\(Int(min(100, frac * 100)))%")
                            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: l)) { s.cancelHyMTDownload() }
                        .controlSize(.small)
                }
                if let frac = s.hyMTProgress, frac > 0 {
                    ProgressView(value: min(1.0, frac)).tint(.jade)
                } else {
                    ProgressView().progressViewStyle(.linear).tint(.jade)
                }
            }
            .padding(10)
            .background(Color.jade.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
        if !s.hyMTMessage.isEmpty {
            Text(s.hyMTMessage).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
        if !s.hyMTStatus.isEmpty {
            Text(s.hyMTStatus).font(.caption).foregroundStyle(.secondary)
        }
    }
}
struct TranslationSettings: View {
    @ObservedObject var s: Session
    @State private var languages = [String]()
    @State private var installed = Set<String>()
    @State private var status = ""
    @State private var models = [String]()
    @State private var download: TranslationSession.Configuration?
    @State private var fallbackDownloadSource = "en"
    @State private var promptDraft = ""
    func refresh() async {
        let list = await Offline.languages(s.settings.target)
        languages = list.map { $0.0 }; installed = Set(list.filter { $0.1 }.map { $0.0 })
    }
    var body: some View {
        let l = s.lang
        Form {
            Section(tr("实时字幕", en: "Live Captions", fr: "Sous-titres en direct", es: "Subtítulos en vivo", pt: "Legendas ao vivo", in: l)) {
                Picker(tr("翻译方式", en: "Translation Engine", fr: "Moteur de traduction", es: "Motor de traducción", pt: "Serviço de tradução", in: l), selection: $s.settings.translator) {
                    ForEach(Translator.availableCases, id: \.self) { Text($0.title(in: l)).tag($0) }
                }
                Toggle(tr("同时翻译麦克风转录", en: "Also translate microphone transcript", fr: "Traduire aussi le micro", es: "Traducir también el micrófono", pt: "Traduzir também a transcrição do microfone", in: l), isOn: $s.settings.translateMic)
                if (s.settings.translateMic || s.settings.mode == .room) && s.settings.translator == .live {
                    Picker(tr("麦克风文本翻译", en: "Microphone Text Translation", fr: "Traduction texte du micro", es: "Traducción de texto del micrófono", pt: "Tradução do texto do microfone", in: l), selection: $s.settings.micTranslator) {
                        ForEach(Translator.availableMicChoices, id: \.self) { Text($0.title(in: l)).tag($0) }
                    }
                }
                if s.settings.translator.usesSourceLanguage {
                    Picker(tr("原文语言", en: "Source Language", fr: "Langue source", es: "Idioma de origen", pt: "Idioma de origem", in: l), selection: $s.settings.source) {
                        Text(tr("自动识别", en: "Auto-Detect", fr: "Automatique", es: "Automático", pt: "Detectar automaticamente", in: l)).tag("auto")
                        ForEach(Array(Set(languages + ["en", "fr", "es", "zh-Hans"])).sorted(), id: \.self) {
                            Text(L10n.languageName($0, in: l))
                        }
                    }
                }
                Picker(tr("译文语言", en: "Target Language", fr: "Langue cible", es: "Idioma de destino", pt: "Idioma de destino", in: l), selection: $s.settings.target) {
                    ForEach(Array(Set(languages + ["zh-Hans", "en", "fr", "es"])).sorted(), id: \.self) {
                        Text(L10n.languageName($0, in: l))
                    }
                }
                if s.settings.translator.isLocalEngine
                    || (s.settings.translator == .live && (s.settings.translateMic || s.settings.mode == .room)
                        && s.settings.micTranslator.isLocalEngine)
                {
                    Stepper(
                        tr(
                            "本地翻译无句号切分阈值：\(s.settings.localTranslationSoftLimit) 字符",
                            en: "Local translation clause split threshold: \(s.settings.localTranslationSoftLimit) chars",
                            fr: "Seuil de découpe sans point (local) : \(s.settings.localTranslationSoftLimit) car.",
                            es: "Umbral de corte sin punto (local): \(s.settings.localTranslationSoftLimit) car.",
                            pt: "Limite para dividir frases na tradução local · \(s.settings.localTranslationSoftLimit) caracteres",
                            in: l),
                        value: $s.settings.localTranslationSoftLimit, in: 160...400, step: 10)
                    Text(tr(
                        "本地转录出现超长无句号文本时，超过该长度即在逗号/分号（, ， ; ；）处切出前段并保留残尾继续粘合；建议 260–300。",
                        en: "When local ASR outputs long text without periods, splits at a comma/semicolon (, ， ; ；) past this limit and keeps the tail to stitch with the next chunk (recommended: 260–300).",
                        fr: "Lorsque la transcription locale dépasse ce seuil sans point, coupe à une virgule/point-virgule (, ， ; ；) et conserve la fin pour la recoller au segment suivant (recommandé : 260–300).",
                        es: "Si la transcripción local supera este límite sin punto, corta en una coma/punto y coma (, ， ; ；) y conserva el final para unirlo con el siguiente fragmento (recomendado: 260–300).",
                        pt: "Se a transcrição local produzir um texto longo sem ponto final, o app divide o texto na primeira vírgula ou ponto e vírgula após o limite e junta o restante ao trecho seguinte. Recomenda-se de 260 a 300 caracteres.",
                        in: l))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if s.usesHyMTTranslator {
                    HyMTControls(s: s)
                }
                if s.settings.translator == .live {
                    Accounts(s: s)
                    TextField(tr("Vertex AI 模型", en: "Vertex AI Model", fr: "Modèle Vertex AI", es: "Modelo Vertex AI", pt: "Modelo do Vertex AI", in: l), text: $s.settings.liveModel)
                }
                if s.settings.translator == .ollama
                    || (s.settings.translator == .live && (s.settings.translateMic || s.settings.mode == .room)
                        && s.settings.micTranslator == .ollama)
                {
                    TextField(tr("Ollama 地址", en: "Ollama URL", fr: "URL Ollama", es: "URL de Ollama", pt: "URL do Ollama", in: l), text: $s.settings.ollama)
                    TextField(tr("翻译模型", en: "Translation Model", fr: "Modèle de traduction", es: "Modelo de traducción", pt: "Modelo de tradução", in: l), text: $s.settings.translationModel)
                    HStack {
                        Button(tr("获取模型", en: "Fetch Models", fr: "Lister les modèles", es: "Obtener modelos", pt: "Buscar modelos", in: l)) {
                            Task {
                                do {
                                    let json = try await HTTP.json(s.settings.ollama + "/api/tags")
                                    models = (json["models"] as? [JSON] ?? []).compactMap { $0["name"] as? String }
                                    if s.settings.translationModel.isEmpty {
                                        s.settings.translationModel = models.first ?? ""
                                    }
                                } catch { status = error.localizedDescription }
                            }
                        }
                        Menu(tr("选择模型", en: "Select Model", fr: "Choisir un modèle", es: "Elegir modelo", pt: "Selecionar modelo", in: l)) {
                            ForEach(models, id: \.self) { name in
                                Button(name) { s.settings.translationModel = name }
                            }
                        }.disabled(models.isEmpty)
                    }
                    HStack {
                        Text(tr("翻译提示词 · {target} 会替换成目标语言", en: "Translation prompt · {target} is replaced with the target language", fr: "Prompt de traduction · {target} est remplacé par la langue cible", es: "Prompt de traducción · {target} se reemplaza por el idioma destino", pt: "Prompt de tradução · {target} será substituído pelo idioma de destino", in: l))
                        Spacer()
                        Button(tr("恢复默认", en: "Reset", fr: "Réinitialiser", es: "Restablecer", pt: "Redefinir", in: l)) {
                            s.settings.translationPrompt = ""
                            promptDraft = s.settings.effectiveTranslationPrompt
                        }.buttonStyle(.link)
                    }
                    TextEditor(
                        text: Binding(
                            get: { promptDraft },
                            set: { value in
                                promptDraft = value
                                s.settings.translationPrompt =
                                    L10n.allDefaultTranslationPrompts.contains(value.clean) ? "" : value
                            })
                    ).frame(height: 82)
                    .onAppear { promptDraft = s.settings.effectiveTranslationPrompt }
                    .onChange(of: s.lang) { _, _ in
                        let trimmed = s.settings.translationPrompt.clean
                        if trimmed.isEmpty || L10n.allDefaultTranslationPrompts.contains(trimmed) {
                            promptDraft = s.settings.effectiveTranslationPrompt
                        }
                    }
                }
            }
            if !s.usesHyMTTranslator {
                Section(tr("本地翻译模型", en: "Local Translation Model", fr: "Modèle de traduction local", es: "Modelo de traducción local", pt: "Modelo de tradução local", in: l)) {
                    HyMTControls(s: s)
                }
            }
            Section(tr("Apple 离线备用", en: "Apple Offline Fallback", fr: "Secours hors ligne Apple", es: "Respaldo sin conexión de Apple", pt: "Tradução offline da Apple como alternativa", in: l)) {
                if SystemCapabilities.supportsHeadlessAppleTranslation {
                    Text(tr(
                        "已安装且能译为 \(s.settings.target) 的语言",
                        en: "Installed languages that can translate to \(s.settings.target)",
                        fr: "Langues installées pouvant traduire vers \(s.settings.target)",
                        es: "Idiomas instalados que pueden traducir a \(s.settings.target)",
                        pt: "Idiomas instalados com tradução para \(s.settings.target)",
                        in: l))
                    Text(
                        installed.isEmpty
                            ? tr("未检测到可用语言对", en: "No installed language pairs found", fr: "Aucune paire de langues installée", es: "No se encontraron pares instalados", pt: "Nenhum par de idiomas instalado", in: l)
                            : installed.sorted().map { L10n.languageName($0, in: l) }.joined(separator: tr("、", en: ", ", fr: ", ", es: ", ", pt: ", ", in: l)))
                    let pairSource = s.settings.translator.usesSourceLanguage ? s.settings.source : fallbackDownloadSource
                    if !s.settings.translator.usesSourceLanguage {
                        Picker(tr("下载语言包原文", en: "Pack Source Language", fr: "Langue source du pack", es: "Idioma origen del paquete", pt: "Idioma de origem do pacote", in: l), selection: $fallbackDownloadSource) {
                            ForEach(Array(Set(languages + ["en", "fr", "es", "zh-Hans"])).sorted(), id: \.self) {
                                Text(L10n.languageName($0, in: l))
                            }
                        }
                    }
                    HStack {
                        Button(tr("下载所选语言对", en: "Download Language Pair", fr: "Télécharger la paire", es: "Descargar par de idiomas", pt: "Baixar par de idiomas", in: l)) {
                            if #available(macOS 26.4, *) {
                                download = .init(
                                    source: .init(identifier: pairSource),
                                    target: .init(identifier: s.settings.target), preferredStrategy: .lowLatency)
                            } else {
                                download = .init(
                                    source: .init(identifier: pairSource),
                                    target: .init(identifier: s.settings.target))
                            }
                            download?.invalidate()
                        }.disabled(pairSource == "auto" || pairSource == s.settings.target)
                        Button(tr("刷新", en: "Refresh", fr: "Actualiser", es: "Actualizar", pt: "Atualizar", in: l)) { Task { await refresh() } }
                    }
                    if s.settings.translator.usesSourceLanguage {
                        Text(tr(
                            "下载时先指定原文语言，完成后可切回自动识别。",
                            en: "Pick a specific source language to download; you can switch back to Auto-Detect afterward.",
                            fr: "Choisis d'abord une langue source pour télécharger, puis repasse en Automatique.",
                            es: "Elige primero un idioma de origen para descargar; luego puedes volver a Automático.",
                            pt: "Escolha um idioma de origem para baixar o pacote. Depois, você pode voltar à detecção automática.",
                            in: l)).font(.caption)
                    }
                } else {
                    Text(tr(
                        "Apple 离线翻译需要 macOS 26 及以上版本。在 macOS 15 上可使用 Hy-MT3 1.8B、Google Live Translate、Google 翻译、DeepL 或本地 Ollama 翻译。",
                        en: "Apple offline translation requires macOS 26 or later. On macOS 15, use Hy-MT3 1.8B, Google Live Translate, Google Translate, DeepL, or local Ollama.",
                        fr: "La traduction hors ligne Apple nécessite macOS 26 ou ultérieur. Sous macOS 15, utilise Hy-MT3 1.8B, Google Live Translate, Google Traduction, DeepL ou Ollama en local.",
                        es: "La traducción sin conexión de Apple requiere macOS 26 o posterior. En macOS 15, usa Hy-MT3 1.8B, Google Live Translate, Google Traductor, DeepL u Ollama local.",
                        pt: "A tradução offline da Apple requer o macOS 26 ou posterior. No macOS 15, use Hy-MT3 1.8B, Google Live Translate, Google Tradutor, DeepL ou Ollama local.",
                        in: l)).font(.caption).foregroundStyle(.secondary)
                }
                if !status.isEmpty { Text(status) }
            }
        }.formStyle(.grouped).task(id: s.settings.target) { await refresh() }
            .translationTask(download) { session in
                do {
                    try await session.prepareTranslation()
                    status = tr("离线语言已就绪", en: "Offline language pack ready", fr: "Pack hors ligne prêt", es: "Idioma sin conexión listo", pt: "Pacote de idiomas offline pronto", in: s.lang)
                } catch {
                    status = error.localizedDescription
                }
                await refresh()
            }
    }
}
struct PromptSettings: View {
    @ObservedObject var s: Session
    var body: some View {
        let l = s.lang
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(
                            tr("回答语言变量 · {targetlanguage}", en: "Reply Language Variable · {targetlanguage}", fr: "Variable de langue · {targetlanguage}", es: "Variable de idioma · {targetlanguage}", pt: "Variável de idioma da resposta · {targetlanguage}", in: l),
                            systemImage: "globe.badge.chevron.backward"
                        )
                        .font(.headline)
                        Spacer()
                        BadgePill(
                            text: s.settings.effectiveReplyLanguage,
                            tint: Color.jade, filled: true)
                    }
                    ReplyLanguagePicker(replyLanguage: $s.settings.replyLanguage, uiLanguage: l, compact: true)
                    Text(tr(
                        "在下方任意提示词中使用 {targetlanguage} 即可自动替换为当前回答语言；若手动改写提示词并去掉 {targetlanguage}（例如指定特定语言或双语格式），将优先以你的自定义提示词为准。",
                        en: "Use {targetlanguage} in any prompt below to inject your reply language dynamically. If you customize a prompt without {targetlanguage} (e.g. requesting a specific language or bilingual output), your custom prompt overrides this variable.",
                        fr: "Utilise {targetlanguage} dans n'importe quel prompt ci-dessous pour injecter la langue de réponse. Si tu personnalises un prompt sans {targetlanguage}, ta consigne remplace la variable.",
                        es: "Usa {targetlanguage} en cualquier prompt para inyectar dinámicamente el idioma de respuesta. Si personalizas un prompt sin {targetlanguage}, tu instrucción anula esta variable.",
                        pt: "Use {targetlanguage} em qualquer prompt abaixo para inserir o idioma da resposta. Se você personalizar um prompt sem {targetlanguage}, por exemplo, para pedir uma resposta bilíngue ou em outro idioma, o prompt terá prioridade.",
                        in: l))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(14)
                .background(Color.jade.opacity(0.065), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.jade.opacity(0.22)))

                DisclosureGroup {
                    Text(Prompt.policy(in: l, targetLanguage: s.settings.effectiveReplyLanguage))
                        .font(.callout)
                        .textSelection(.enabled)
                        .padding(.top, 6)
                } label: {
                    Text(tr("查看基础系统策略（默认使用 \(s.settings.effectiveReplyLanguage)，可被单条提示词覆盖）", en: "View Base System Policy (defaults to \(s.settings.effectiveReplyLanguage), overridable per prompt)", fr: "Voir la politique système de base (par défaut : \(s.settings.effectiveReplyLanguage))", es: "Ver política base del sistema (por defecto: \(s.settings.effectiveReplyLanguage))", pt: "Ver instruções básicas do sistema (idioma padrão \(s.settings.effectiveReplyLanguage), ajustável em cada prompt)", in: l))
                        .font(.callout.weight(.medium))
                }
                .padding(12)
                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))

                ForEach(Action.allCases, id: \.self) { action in
                    let customized = s.settings.hasCustomPrompt(action)
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 8) {
                            Text(action.title(in: l)).font(.headline)
                            if customized {
                                BadgePill(text: tr("已自定义", en: "Custom", fr: "Perso", es: "Personalizado", pt: "Personalizado", in: l), tint: Color.jade, filled: true)
                            }
                            Spacer()
                            Button {
                                let current = s.settings.promptTemplate(action)
                                s.settings.prompts[action.rawValue] = current + " " + ReplyLanguages.token
                            } label: {
                                Text("+ \(ReplyLanguages.token)")
                                    .font(.system(.caption, design: .monospaced))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            Button(tr("恢复默认", en: "Restore Default", fr: "Réinitialiser", es: "Restablecer", pt: "Restaurar padrão", in: l)) {
                                s.settings.prompts[action.rawValue] = nil
                            }.buttonStyle(.link)
                        }
                        TextField(
                            tr("系统提示词", en: "Prompt instruction", fr: "Instruction du prompt", es: "Instrucción del prompt", pt: "Instrução do prompt", in: l),
                            text: Binding(
                                get: {
                                    if let stored = s.settings.prompts[action.rawValue] {
                                        if stored.isEmpty || !Action.isBuiltInDefault(stored, for: action) {
                                            return stored
                                        }
                                    }
                                    return action.instruction(in: l)
                                },
                                set: { value in
                                    s.settings.prompts[action.rawValue] =
                                        Action.isBuiltInDefault(value, for: action)
                                        ? nil : value
                                }), axis: .vertical
                        )
                        .textFieldStyle(.plain).lineLimit(2...).padding(12).background(
                            .background, in: RoundedRectangle(cornerRadius: 9)
                        )
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(.secondary.opacity(0.2)))
                    }
                }
            }.padding(24)
        }
    }
}
struct CompanionSettingsSection: View {
    @ObservedObject var s: Session
    @State private var copied = false
    var body: some View {
        let l = s.lang
        Section(tr("远程 Companion（手机 / iPad）", en: "Remote Companion (Phone / iPad)", fr: "Companion distant (Mobile)", es: "Companion remoto (Móvil)", pt: "Companion Remoto (Celular / iPad)", in: l)) {
            Toggle(
                tr("启用本地 Companion HTTP 服务", en: "Enable Local Companion Server", fr: "Activer le serveur Companion local", es: "Activar servidor Companion local", pt: "Ativar servidor Companion local", in: l),
                isOn: $s.settings.remoteCompanionEnabled
            )
            Toggle(
                tr("允许局域网设备连接（0.0.0.0）", en: "Allow LAN devices (0.0.0.0)", fr: "Autoriser le réseau local (0.0.0.0)", es: "Permitir dispositivos en LAN (0.0.0.0)", pt: "Permitir dispositivos na rede Wi-Fi (0.0.0.0)", in: l),
                isOn: $s.settings.remoteCompanionBindLAN
            )
            .disabled(!s.settings.remoteCompanionEnabled)
            if s.settings.remoteCompanionEnabled, s.settings.remoteCompanionBindLAN {
                Text(tr(
                    "局域网连接未加密：同一网络中的其他人可能读到转录内容。请只在可信网络或手机热点上使用。",
                    en: "The connection over the local network is not encrypted: other people on it could read the transcript. Use a network you trust or your phone's hotspot.",
                    fr: "La connexion sur le réseau local n'est pas chiffrée : d'autres personnes sur ce réseau pourraient lire la transcription. Utilise un réseau de confiance ou le partage de connexion de ton téléphone.",
                    es: "La conexión en la red local no está cifrada: otras personas de la red podrían leer la transcripción. Usa una red de confianza o el punto de acceso de tu móvil.",
                    pt: "A conexão pela rede local não é criptografada: outras pessoas na mesma rede poderiam ler a transcrição. Use uma rede de confiança ou o hotspot do celular.",
                    in: l))
                    .font(.caption).foregroundStyle(.orange)
            }
            Stepper(
                tr("端口 \(Int(s.settings.remoteCompanionPort))", en: "Port \(Int(s.settings.remoteCompanionPort))", fr: "Port \(Int(s.settings.remoteCompanionPort))", es: "Puerto \(Int(s.settings.remoteCompanionPort))", pt: "Porta \(Int(s.settings.remoteCompanionPort))", in: l),
                value: Binding(
                    get: { Int(s.settings.remoteCompanionPort) },
                    set: { s.settings.remoteCompanionPort = UInt16(min(max($0, 1024), 65535)) }
                ),
                in: 1024...65535
            )
            .disabled(!s.settings.remoteCompanionEnabled)
            if !s.companionError.isEmpty {
                Text(s.companionError).font(.caption).foregroundStyle(.red)
            }
            if s.companionRunning, let baseURL = s.companionBaseURL, let pairingURL = s.companionPairingURL {
                LabeledContent(
                    tr("地址", en: "URL", fr: "URL", es: "URL", pt: "Endereço", in: l),
                    value: baseURL
                )
                HStack(spacing: 12) {
                    if let qr = QRCodeRenderer.image(for: pairingURL, size: 132) {
                        Image(nsImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 132, height: 132)
                            .id(s.companionTokenVersion)
                            .padding(6)
                            .background(.white, in: RoundedRectangle(cornerRadius: 8))
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(tr(
                            "仅绑定内存随机令牌，重启或点击「重新生成」后旧链接立即失效。令牌通过 #fragment 传递并在浏览器中立刻清除。",
                            en: "Uses an ephemeral in-memory random token invalidated on restart or rotation. Passed via URL #fragment and cleared immediately in the browser.",
                            fr: "Utilise un jeton éphémère en mémoire invalidé au redémarrage. Transmis via #fragment et aussitôt effacé.",
                            es: "Usa un token efímero en memoria invalidado al reiniciar. Se envía vía #fragment y se borra al instante.",
                            pt: "Usa token aleatório em memória (nunca salvo em disco). Enviado via #fragment e removido imediatamente pelo navegador ao autenticar.",
                            in: l))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            Button(copied
                                ? tr("已复制", en: "Copied", fr: "Copié", es: "Copiado", pt: "Copiado", in: l)
                                : tr("复制配对链接", en: "Copy Pairing URL", fr: "Copier le lien", es: "Copiar enlace", pt: "Copiar link de pareamento", in: l)
                            ) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(pairingURL, forType: .string)
                                // The link opens the session. Clipboard managers leave text marked like this out of
                                // their history (nspasteboard.org).
                                NSPasteboard.general.setString("", forType: .init("org.nspasteboard.ConcealedType"))
                                copied = true
                                Task {
                                    try? await Task.sleep(for: .seconds(1.5))
                                    copied = false
                                }
                            }
                            Button(tr("重新生成令牌", en: "Rotate Token", fr: "Régénérer le jeton", es: "Regenerar token", pt: "Regerar token", in: l)) {
                                s.regenerateCompanionToken()
                            }
                        }
                    }
                }
            } else {
                Text(tr(
                    "默认关闭且仅绑定本机 127.0.0.1。共享全屏时可按 ⌃⌥M 隐藏 Mac 小窗，用手机扫码观看转录与提问。",
                    en: "Off by default and loopback-only (127.0.0.1). During full-display sharing, hide the Mac overlay (⌃⌥M) and use your phone to read transcripts and ask AI.",
                    fr: "Désactivé par défaut (127.0.0.1 uniquement). Masque le panneau Mac (⌃⌥M) et utilise ton téléphone pour suivre et poser des questions.",
                    es: "Desactivado por defecto (solo 127.0.0.1). Oculta el panel en Mac (⌃⌥M) y usa el móvil para leer y preguntar.",
                    pt: "Desativado por padrão e restrito a 127.0.0.1. Ao compartilhar tela inteira, oculte o painel no Mac (⌃⌥M) e use o celular para acompanhar e perguntar sem tocar no foco.",
                    in: l))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct IconSettings: View {
    @ObservedObject var s: Session
    var body: some View {
        let l = s.lang
        Section(tr("隐身与焦点保护", en: "Stealth & Focus Protection", fr: "Mode discret et focus", es: "Modo oculto y foco", pt: "Foco e privacidade da janela", in: l)) {
            Toggle(
                tr("严格零焦点模式（Zero-Focus）", en: "Strict Zero-Focus Mode", fr: "Mode Zero-Focus strict", es: "Modo Zero-Focus estricto", pt: "Modo Zero-Focus estrito", in: l),
                isOn: $s.settings.zeroFocus
            )
            Text(tr(
                "开启后悬浮窗与弹出菜单不会成为活动窗口，点击按钮不会触发浏览器 window.onblur。需要打字提问时按 ⌃⌥F 临时解锁，或使用手机 Companion。",
                en: "Prevents the floating overlay and popovers from becoming key windows so clicks never trigger browser window.onblur. Press ⌃⌥F to unlock typing temporarily, or use the LAN Companion.",
                fr: "Empêche la fenêtre flottante de prendre le focus clavier du navigateur. Utilise ⌃⌥F pour saisir temporairement ou le Companion LAN.",
                es: "Evita que el panel robe el foco del navegador. Pulsa ⌃⌥F para escribir temporalmente o usa el Companion LAN.",
                pt: "Impede que o painel flutuante e os popovers virem janela ativa, evitando disparar window.onblur no navegador. Pressione ⌃⌥F para liberar digitação temporariamente ou use o Companion no celular.",
                in: l)).font(.caption).foregroundStyle(.secondary)
            Toggle(
                tr("隐身模式下隐藏 Dock 图标", en: "Hide Dock Icon in Stealth Mode", fr: "Masquer l'icône du Dock en mode discret", es: "Ocultar icono del Dock en modo oculto", pt: "Ocultar ícone do Dock no modo oculto", in: l),
                isOn: $s.settings.hideDockIcon
            )
            .help(
                tr(
                    "此设置适用于所有窗口。强制退出列表由 macOS 管理。",
                    en: "Applies to all windows. macOS controls the Force Quit list.",
                    fr: "Ce réglage concerne toutes les fenêtres. macOS gère la liste Forcer à quitter.",
                    es: "Se aplica a todas las ventanas. macOS controla la lista Forzar salida.",
                    pt: "Vale para todas as janelas. O macOS controla a lista de Forçar Encerrar.",
                    in: l))
            Picker(
                tr("普通模式图标", en: "Normal Mode Icon", fr: "Icône mode normal", es: "Icono modo normal", pt: "Ícone no modo normal", in: l),
                selection: Binding(
                    get: { DockIcon.cleanCases.contains(s.settings.normalIcon) ? s.settings.normalIcon : .launch },
                    set: { s.settings.normalIcon = $0 }
                )
            ) {
                ForEach(DockIcon.cleanCases, id: \.self) { Text($0.title(in: l)).tag($0) }
            }
            Text(Shortcut.sharingAdvice(s.settings, in: l))
                .font(.caption).foregroundStyle(.orange)
        }
    }
}
struct AppearanceSettings: View {
    @ObservedObject var s: Session
    var body: some View {
        let l = s.lang
        Section(tr("通用悬浮显示", en: "Shared Floating Display", fr: "Affichage flottant commun", es: "Pantalla flotante común", pt: "Ajustes comuns das janelas flutuantes", in: l)) {
            PanelSharedControls(s: s)
        }
        Section(tr("会议模式", en: "Meeting Mode", fr: "Mode réunion", es: "Modo reunión", pt: "Modo de reunião", in: l)) {
            PanelModeControls(s: s, scope: .meeting)
            Stepper(
                tr(
                    "小窗最窄 \(s.settings.minimumPanelWidth) 点",
                    en: "Minimum width \(s.settings.minimumPanelWidth) pt",
                    fr: "Largeur minimale \(s.settings.minimumPanelWidth) pt",
                    es: "Ancho mínimo \(s.settings.minimumPanelWidth) pt",
                    pt: "Largura mínima de \(s.settings.minimumPanelWidth) pt",
                    in: l),
                value: $s.settings.minimumPanelWidth, in: 620...1000, step: 20)
        }
        Section(tr("字幕模式", en: "Captions Mode", fr: "Mode sous-titres", es: "Modo subtítulos", pt: "Modo de legendas", in: l)) {
            PanelModeControls(s: s, scope: .subtitles)
        }
        Section(tr("截图发送范围", en: "Screenshot Capture", fr: "Capture d'écran", es: "Captura de pantalla", pt: "Captura de tela", in: l)) {
            Picker(tr("显示器", en: "Display", fr: "Écran", es: "Pantalla", pt: "Tela", in: l), selection: $s.settings.display) {
                Text(tr("跟随会议小窗所在显示器", en: "Follow Display with Floating Panel", fr: "Suivre l'écran de la fenêtre flottante", es: "Seguir la pantalla del panel flotante", pt: "Usar a tela do painel flutuante", in: l)).tag(ScreenShot.follow)
                Text(tr("主显示器", en: "Main Display", fr: "Écran principal", es: "Pantalla principal", pt: "Tela principal", in: l)).tag(UInt32(0))
                ForEach(NSScreen.screens, id: \.self) { screen in Text(screen.localizedName).tag(screen.displayID) }
            }
            Picker(tr("发送尺寸", en: "Image Size", fr: "Taille d'envoi", es: "Tamaño de envío", pt: "Tamanho da imagem", in: l), selection: $s.settings.originalImage) {
                Text(tr("原始像素", en: "Original Resolution", fr: "Résolution d'origine", es: "Resolución original", pt: "Resolução original", in: l)).tag(true)
                Text(tr("压缩 · 长边最多 1920 像素", en: "Compressed · Max 1920 px", fr: "Compressée · 1920 px max", es: "Comprimida · Máx. 1920 px", pt: "Comprimida · Até 1920 px", in: l)).tag(false)
            }
        }
        IconSettings(s: s)
        Section(tr("屏幕视觉助手（Screen Watch）", en: "Live Screen Copilot (Screen Watch)", fr: "Copilote écran en direct", es: "Copiloto de pantalla en vivo", pt: "Assistente Visual de Tela (Screen Watch)", in: l)) {
            Picker(tr("捕获目标", en: "Capture Target", fr: "Cible de capture", es: "Objetivo", pt: "Alvo de captura", in: l), selection: $s.settings.screenWatch.targetKind) {
                ForEach(ScreenTargetKind.allCases, id: \.self) { kind in
                    Text(kind.title(in: l)).tag(kind)
                }
            }
            Picker(tr("捕获引擎", en: "Capture Engine", fr: "Moteur", es: "Motor", pt: "Motor de captura", in: l), selection: $s.settings.screenWatch.captureMode) {
                ForEach(ScreenCaptureMode.allCases, id: \.self) { mode in
                    Text(mode.title(in: l)).tag(mode)
                }
            }
            Picker(tr("辅助模式", en: "Assistant Profile", fr: "Profil", es: "Perfil", pt: "Perfil de assistência", in: l), selection: $s.settings.screenWatch.profile) {
                ForEach(ScreenWatchProfile.allCases, id: \.self) { profile in
                    Text(profile.title(in: l)).tag(profile)
                }
            }
            Toggle(
                tr("隐藏小窗（⌃⌥M）时自动暂停屏幕捕获", en: "Auto-pause capture when overlay is hidden (⌃⌥M)", fr: "Pause auto si masqué (⌃⌥M)", es: "Pausar al ocultar (⌃⌥M)", pt: "Pausar automaticamente ao ocultar painel (⌃⌥M)", in: l),
                isOn: $s.settings.screenWatch.autoPauseWhenHidden
            )
            Toggle(
                tr("主动观察使用 low 推理强度（省额度/更快）", en: "Use low effort for proactive watch ticks", fr: "Effort faible en veille", es: "Esfuerzo bajo en vigilancia", pt: "Usar esforço 'low' no monitoramento proativo", in: l),
                isOn: $s.settings.screenWatch.useLowEffortForWatch
            )
            Stepper(
                tr("冷却时间 \(s.settings.screenWatch.cooldownSeconds) 秒", en: "Cooldown \(s.settings.screenWatch.cooldownSeconds)s", fr: "Délai \(s.settings.screenWatch.cooldownSeconds) s", es: "Enfriamiento \(s.settings.screenWatch.cooldownSeconds) s", pt: "Cooldown \(s.settings.screenWatch.cooldownSeconds)s", in: l),
                value: $s.settings.screenWatch.cooldownSeconds, in: 5...180, step: 5
            )
            Stepper(
                tr("每分钟最多自动分析 \(s.settings.screenWatch.maxAnalysesPerMinute) 次", en: "Max \(s.settings.screenWatch.maxAnalysesPerMinute) auto-analyses/min", fr: "Max \(s.settings.screenWatch.maxAnalysesPerMinute) analyses/min", es: "Máx \(s.settings.screenWatch.maxAnalysesPerMinute) análisis/min", pt: "Máximo \(s.settings.screenWatch.maxAnalysesPerMinute) análises/min", in: l),
                value: $s.settings.screenWatch.maxAnalysesPerMinute, in: 1...12
            )
            Stepper(
                tr("画面稳定等待 \(String(format: "%.1f", s.settings.screenWatch.dwellSeconds)) 秒", en: "Dwell settle \(String(format: "%.1f", s.settings.screenWatch.dwellSeconds))s", fr: "Stabilité \(String(format: "%.1f", s.settings.screenWatch.dwellSeconds)) s", es: "Estabilidad \(String(format: "%.1f", s.settings.screenWatch.dwellSeconds)) s", pt: "Estabilização (dwell) \(String(format: "%.1f", s.settings.screenWatch.dwellSeconds))s", in: l),
                value: $s.settings.screenWatch.dwellSeconds, in: 0.3...5.0, step: 0.3
            )
            Text(tr(
                "仅将变化后的关键帧发送给所选视觉模型。按 ⌃⌥W 随时开关；在全屏共享前开启「隐藏时自动暂停」可立即消除 macOS 状态栏紫色捕获指示。",
                en: "Only changed, settled keyframes are sent to your vision model. Press ⌃⌥W to toggle anytime; auto-pause on hide clears macOS's menu-bar capture indicator immediately.",
                fr: "Seules les images clés modifiées sont envoyées. ⌃⌥W pour basculer.",
                es: "Solo se envían fotogramas clave modificados. ⌃⌥W para alternar.",
                pt: "Apenas keyframes alterados e estabilizados são enviados ao modelo. Atalho global: ⌃⌥W. Pausar ao ocultar remove o indicador roxo da barra de menus do macOS.",
                in: l)).font(.caption).foregroundStyle(.secondary)
        }
        ScreenResearchSettings(s: s)
        Section(tr("自动概念哨兵（Proactive Concept Watch）", en: "Proactive Concept Watch", fr: "Veille de concepts", es: "Vigilancia proactiva de conceptos", pt: "Monitor proativo de conceitos", in: l)) {
            Toggle(
                tr("开始时默认开启概念哨兵", en: "Enable Concept Watch by default when starting", fr: "Activer la veille de concepts au démarrage", es: "Activar vigilancia de conceptos al iniciar", pt: "Ativar monitor de conceitos ao iniciar apresentação", in: l),
                isOn: $s.settings.conceptWatch.enabled
            )
            Stepper(
                tr("冷却时间 \(s.settings.conceptWatch.cooldownSeconds) 秒", en: "Cooldown \(s.settings.conceptWatch.cooldownSeconds)s", fr: "Délai \(s.settings.conceptWatch.cooldownSeconds) s", es: "Enfriamiento \(s.settings.conceptWatch.cooldownSeconds) s", pt: "Intervalo mínimo \(s.settings.conceptWatch.cooldownSeconds)s", in: l),
                value: $s.settings.conceptWatch.cooldownSeconds, in: 5...300, step: 5
            )
            Stepper(
                tr("触发最少新字符 \(s.settings.conceptWatch.minNewChars)", en: "Minimum new chars \(s.settings.conceptWatch.minNewChars)", fr: "Caractères min \(s.settings.conceptWatch.minNewChars)", es: "Caracteres mínimos \(s.settings.conceptWatch.minNewChars)", pt: "Mínimo de novos caracteres \(s.settings.conceptWatch.minNewChars)", in: l),
                value: $s.settings.conceptWatch.minNewChars, in: 20...600, step: 20
            )
            Stepper(
                tr("最多保留卡片 \(s.settings.conceptWatch.maxCards)", en: "Max cards \(s.settings.conceptWatch.maxCards)", fr: "Cartes max \(s.settings.conceptWatch.maxCards)", es: "Máximo de tarjetas \(s.settings.conceptWatch.maxCards)", pt: "Máximo de cards \(s.settings.conceptWatch.maxCards)", in: l),
                value: $s.settings.conceptWatch.maxCards, in: 1...12
            )
        }
    }
}
extension NSScreen {
    var displayID: UInt32 {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}
struct LanguageChoice: View {
    let title: String
    @Binding var code: String
    let apple: Bool, installed: Set<String>
    var inherit = false, backup = false
    var lang: AppLanguage = L10n.current
    @State private var custom = false
    var body: some View {
        let choices = SpeechLanguages.common
        let manual = (custom || (!choices.contains(code) && !["", "auto"].contains(code)))
        Picker(
            title,
            selection: Binding(
                get: { manual ? "other" : code },
                set: { value in
                    custom = value == "other"
                    if !custom { code = value }
                })
        ) {
            if inherit {
                Text(
                    backup
                        ? tr("跟随声道（自动时用美国英语）", en: "Follow Track (en-US when Auto)", fr: "Suivre la piste (en-US si Auto)", es: "Seguir pista (en-US si Auto)", pt: "Seguir a faixa (en-US no modo automático)", in: lang)
                        : tr("跟随主要语言", en: "Follow Primary Language", fr: "Suivre la langue principale", es: "Seguir idioma principal", pt: "Seguir o idioma principal", in: lang)
                ).tag("")
            }
            if !backup {
                Text(tr("自动识别", en: "Auto-Detect", fr: "Automatique", es: "Automático", pt: "Detectar automaticamente", in: lang)).tag("auto")
            }
            ForEach(choices, id: \.self) { id in
                Text((apple && installed.contains(id) ? "✓ " : "") + SpeechLanguages.name(id, in: lang)).tag(id)
            }
            Text(tr("其他…", en: "Other...", fr: "Autre…", es: "Otro…", pt: "Outro…", in: lang)).tag("other")
        }
        if manual { TextField(tr("语言代码，例如 de-DE", en: "Language code, e.g. es-ES or de-DE", fr: "Code langue, ex. es-ES ou de-DE", es: "Código de idioma, p. ej. es-ES o de-DE", pt: "Código de idioma, como es-ES ou de-DE", in: lang), text: $code) }
    }
}
struct PreparationView: View {
    @ObservedObject var model: ModelPreparation
    var controls = false
    var lang: AppLanguage = L10n.current
    @State private var confirming = false
    var body: some View {
        if controls {
            HStack {
                Button(
                    model.installed
                        ? (model.ready
                            ? tr("已加载", en: "Loaded", fr: "Chargé", es: "Cargado", pt: "Carregado", in: lang)
                            : tr("提前加载模型", en: "Preload Model", fr: "Précharger", es: "Precargar modelo", pt: "Pré-carregar modelo", in: lang))
                        : tr("下载 Nemotron 3.5", en: "Download Nemotron 3.5", fr: "Télécharger Nemotron 3.5", es: "Descargar Nemotron 3.5", pt: "Baixar Nemotron 3.5", in: lang)
                ) {
                    model.prepare(download: true)
                }.disabled(model.loading || model.ready)
                if model.installed {
                    Button(tr("删除模型", en: "Remove", fr: "Supprimer", es: "Eliminar", pt: "Remover", in: lang)) { confirming = true }.disabled(model.loading)
                        .alert(
                            tr("将 Nemotron Core ML 模型移到废纸篓？", en: "Move Nemotron Core ML model to Trash?", fr: "Déplacer le modèle Core ML Nemotron dans la Corbeille ?", es: "¿Mover el modelo Core ML Nemotron a la Papelera?", pt: "Mover o modelo Nemotron Core ML para o Lixo?", in: lang),
                            isPresented: $confirming
                        ) {
                            Button(tr("删除", en: "Remove", fr: "Supprimer", es: "Eliminar", pt: "Remover", in: lang), role: .destructive) { Task { await model.remove() } }
                            Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: lang), role: .cancel) {}
                        }
                }
                Button(tr("打开模型目录", en: "Open Models Folder", fr: "Ouvrir le dossier", es: "Abrir carpeta", pt: "Abrir pasta de modelos", in: lang)) {
                    do { try Store.prepare(Nemo.root); NSWorkspace.shared.open(Nemo.root) } catch {
                        model.message = error.localizedDescription
                    }
                }
            }
        }
        if let fraction = model.progress {
            ProgressView(value: fraction) {
                Text(tr("下载进度 \(Int(fraction*100))%", en: "Downloading \(Int(fraction*100))%", fr: "Téléchargement \(Int(fraction*100)) %", es: "Descargando \(Int(fraction*100)) %", pt: "Baixando \(Int(fraction*100))%", in: lang))
            }
        }
        if controls || model.loading {
            HStack {
                if model.loading && model.progress == nil { ProgressView().controlSize(.small) }
                Text(model.message).font(.callout)
            }
        }
    }
}
struct Accounts: View {
    @ObservedObject var s: Session
    @State private var projects = [Int: String]()
    @State private var message = ""
    @State private var removing: Int?
    func refresh() { for slot in 0...1 { projects[slot] = try? GoogleAuth.project(slot) } }
    var body: some View {
        let l = s.lang
        Picker(tr("首选服务账号", en: "Primary Service Account", fr: "Compte de service principal", es: "Cuenta de servicio principal", pt: "Conta de serviço principal", in: l), selection: $s.settings.primaryAccount) {
            Text(tr("账号 1", en: "Account 1", fr: "Compte 1", es: "Cuenta 1", pt: "Conta 1", in: l)).tag(0)
            Text(tr("账号 2", en: "Account 2", fr: "Compte 2", es: "Cuenta 2", pt: "Conta 2", in: l)).tag(1)
        }.disabled(s.active).onAppear { refresh() }
        ForEach(0...1, id: \.self) { slot in
            HStack {
                Text(
                    slot == s.settings.primaryAccount
                        ? tr("主用", en: "Primary", fr: "Principal", es: "Principal", pt: "Principal", in: l)
                        : tr("备用", en: "Backup", fr: "Secours", es: "Respaldo", pt: "Reserva", in: l)
                ).foregroundStyle(.secondary)
                Text(projects[slot] ?? tr("未导入", en: "Not imported", fr: "Non importé", es: "No importado", pt: "Não importada", in: l)).lineLimit(1)
                Spacer()
                Button(tr("导入 JSON", en: "Import JSON", fr: "Importer JSON", es: "Importar JSON", pt: "Importar JSON", in: l)) { importAccount(slot) }
                Button(tr("移除", en: "Remove", fr: "Retirer", es: "Quitar", pt: "Remover", in: l)) { removing = slot }
                    .disabled(projects[slot] == nil)
                    .confirmsKeyRemoval(
                        "Google " + String(slot + 1),
                        isPresented: Binding(get: { removing == slot }, set: { if !$0 { removing = nil } }), lang: l
                    ) {
                        do {
                            try Vault.put(GoogleAuth.slots[slot], ""); refresh()
                            Task { await GoogleAuth.shared.reset() }
                        } catch { message = error.localizedDescription }
                    }
            }.disabled(s.active)
        }
        if !message.isEmpty { Text(message).font(.callout) }
    }
    func importAccount(_ slot: Int) {
        let l = s.lang
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]
        if s.settings.stealth { panel.sharingType = .none }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url), json = try object(data)
            guard let id = json["project_id"] as? String, json["private_key"] is String,
                json["client_email"] is String
            else {
                throw Failure(tr("不是 Google Cloud 服务账号 JSON", en: "Not a valid Google Cloud service account JSON", fr: "Fichier JSON de compte de service Google Cloud invalide", es: "No es un JSON válido de cuenta de servicio de Google Cloud", pt: "O JSON da conta de serviço do Google Cloud é inválido", in: l))
            }
            try Vault.put(GoogleAuth.slots[slot], String(decoding: data, as: UTF8.self))
            message = tr("已导入 ", en: "Imported ", fr: "Importé : ", es: "Importado: ", pt: "Importado ", in: l) + id
            refresh(); Task { await GoogleAuth.shared.reset() }
        } catch { message = error.localizedDescription }
    }
}
enum PanelSettingsScope { case meeting, subtitles }

struct PanelSharedControls: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ObservedObject var s: Session
    var body: some View {
        let l = s.lang
        Toggle(tr("字幕模式", en: "Captions Mode", fr: "Mode sous-titres", es: "Modo subtítulos", pt: "Modo de legendas", in: l), isOn: $s.settings.subtitles)
        Toggle(
            tr("显示翻译", en: "Show Translation", fr: "Afficher la traduction", es: "Mostrar traducción", pt: "Mostrar tradução", in: l),
            isOn: Binding(
                get: { s.settings.translationVisible },
                set: { if $0 != s.settings.translationVisible { s.toggleTranslation() } }))
        Toggle(
            tr("译文按句换行", en: "Line breaks in translation", fr: "Saut de ligne par phrase (traduction)", es: "Saltos de línea en la traducción", pt: "Quebras de linha na tradução", in: l),
            isOn: $s.settings.translationLineBreaks)
        Text(tr(
            "关闭后译文连续排布，句间以空格分隔，在有限行数内浏览更多译文。",
            en: "When off, translations flow continuously separated by spaces for faster reading in compact space.",
            fr: "Désactivé : les traductions s'enchaînent séparées par des espaces pour lire plus vite.",
            es: "Desactivado: las traducciones fluyen seguidas separadas por espacios para leer más rápido.",
            pt: "Se desativada, as traduções ficam em sequência, separadas por espaços, para facilitar a leitura em áreas pequenas.",
            in: l))
            .font(.caption).foregroundStyle(.secondary)
        Picker(tr("主题", en: "Theme", fr: "Thème", es: "Tema", pt: "Tema", in: l), selection: $s.settings.light) {
            Text(tr("深色", en: "Dark", fr: "Sombre", es: "Oscuro", pt: "Escuro", in: l)).tag(false)
            Text(tr("浅色", en: "Light", fr: "Clair", es: "Claro", pt: "Claro", in: l)).tag(true)
        }.pickerStyle(.segmented)
        Toggle(tr("线上会议显示麦克风转录", en: "Show mic transcript in online meetings", fr: "Afficher la transcription du micro en ligne", es: "Mostrar transcripción del mic en línea", pt: "Mostrar transcrição do microfone em reuniões online", in: l), isOn: $s.settings.showMic)
        if !reduceTransparency {
            Slider(value: $s.settings.opacity, in: 0...1, step: 0.01) {
                let percent = Int((s.settings.opacity * 100).rounded())
                Text(
                    tr(
                        "背景不透明度 \(percent)%", en: "Background Opacity \(percent)%",
                        fr: "Opacité du fond \(percent) %", es: "Opacidad de fondo \(percent)%",
                        pt: "Opacidade do fundo \(percent)%", in: l))
            }
        }
    }
}

struct PanelModeControls: View {
    @ObservedObject var s: Session
    let scope: PanelSettingsScope
    var body: some View {
        let l = s.lang
        if scope == .subtitles {
            Stepper(tr("字幕字号 \(Int(s.settings.subtitleFontSize))", en: "Captions Font Size \(Int(s.settings.subtitleFontSize))", fr: "Taille (sous-titres) \(Int(s.settings.subtitleFontSize))", es: "Fuente (subtítulos) \(Int(s.settings.subtitleFontSize))", pt: "Tamanho da fonte das legendas · \(Int(s.settings.subtitleFontSize))", in: l), value: $s.settings.subtitleFontSize, in: 12...36)
            Stepper(tr("转录显示 \(s.settings.subtitleLines) 行", en: "Transcript Lines \(s.settings.subtitleLines)", fr: "Lignes de transcription \(s.settings.subtitleLines)", es: "Líneas de transcripción \(s.settings.subtitleLines)", pt: "Linhas de transcrição · \(s.settings.subtitleLines)", in: l), value: $s.settings.subtitleLines, in: 0...12)
            Stepper(tr("译文显示 \(s.settings.subtitleTranslatedLines) 行", en: "Translation Lines \(s.settings.subtitleTranslatedLines)", fr: "Lignes de traduction \(s.settings.subtitleTranslatedLines)", es: "Líneas de traducción \(s.settings.subtitleTranslatedLines)", pt: "Linhas de tradução · \(s.settings.subtitleTranslatedLines)", in: l), value: $s.settings.subtitleTranslatedLines, in: 0...12)
        } else {
            Stepper(tr("会议字号 \(Int(s.settings.fontSize))", en: "Meeting Font Size \(Int(s.settings.fontSize))", fr: "Taille (réunion) \(Int(s.settings.fontSize))", es: "Fuente (reunión) \(Int(s.settings.fontSize))", pt: "Tamanho da fonte da reunião · \(Int(s.settings.fontSize))", in: l), value: $s.settings.fontSize, in: 12...24)
            Stepper(tr("转录显示 \(s.settings.lines) 行", en: "Transcript Lines \(s.settings.lines)", fr: "Lignes de transcription \(s.settings.lines)", es: "Líneas de transcripción \(s.settings.lines)", pt: "Linhas de transcrição · \(s.settings.lines)", in: l), value: $s.settings.lines, in: 0...12)
            Stepper(tr("译文显示 \(s.settings.translatedLines) 行", en: "Translation Lines \(s.settings.translatedLines)", fr: "Lignes de traduction \(s.settings.translatedLines)", es: "Líneas de traducción \(s.settings.translatedLines)", pt: "Linhas de tradução · \(s.settings.translatedLines)", in: l), value: $s.settings.translatedLines, in: 0...12)
        }
    }
}

struct PanelControls: View {
    @ObservedObject var s: Session
    let scope: PanelSettingsScope
    var body: some View {
        PanelSharedControls(s: s)
        Divider()
        PanelModeControls(s: s, scope: scope)
    }
}
