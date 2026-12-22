import Foundation
import MeetingMeRAG

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ reason: String) { errorDescription = reason }
}
extension String {
    var clean: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var baseLanguage: String { String(split(separator: "-").first ?? "") }
}
enum Source: String, Codable, CaseIterable {
    case system, mic
    var label: String { label(in: L10n.current) }
    func label(in lang: AppLanguage) -> String {
        self == .system
            ? tr("系统", en: "System", fr: "Système", es: "Sistema", pt: "Sistema", in: lang)
            : tr("麦克风", en: "Microphone", fr: "Micro", es: "Micrófono", pt: "Microfone", in: lang)
    }
}
enum Mode: String, CaseIterable, Codable {
    case both = "线上会议", room = "线下会议", listen = "实时翻译"
    var sources: [Source] { self == .both ? [.system, .mic] : [self == .room ? .mic : .system] }
    var detail: String { detail(in: L10n.current) }
    func title(in lang: AppLanguage) -> String {
        switch self {
        case .both: return tr("线上会议", en: "Online Meeting", fr: "Réunion en ligne", es: "Reunión en línea", pt: "Reunião online", in: lang)
        case .room: return tr("线下会议", en: "In-Person", fr: "En présentiel", es: "Presencial", pt: "Presencial", in: lang)
        case .listen: return tr("实时翻译", en: "Live Translate", fr: "Traduction en direct", es: "Traducción en vivo", pt: "Tradução ao vivo", in: lang)
        }
    }
    func shortDetail(in lang: AppLanguage) -> String {
        switch self {
        case .both: return tr("系统 + 麦克风", en: "System + Mic", fr: "Système + Micro", es: "Sistema + Mic", pt: "Sistema + Mic", in: lang)
        case .room: return tr("仅麦克风", en: "Mic Only", fr: "Micro seul", es: "Solo micrófono", pt: "Só microfone", in: lang)
        case .listen: return tr("仅系统声音", en: "System Audio Only", fr: "Son système seul", es: "Solo audio del sistema", pt: "Só áudio do sistema", in: lang)
        }
    }
    func detail(in lang: AppLanguage) -> String {
        switch self {
        case .both:
            return tr(
                "系统声音和麦克风分别转录，默认翻译系统声音",
                en: "Transcribes system audio and microphone separately; translates system audio by default",
                fr: "Transcrit séparément le son système et le micro ; traduit le son système par défaut",
                es: "Transcribe el audio del sistema y el micrófono por separado; traduce el sistema por defecto",
                pt: "Transcreve áudio do sistema e microfone separadamente; traduz o sistema por padrão",
                in: lang)
        case .room:
            return tr(
                "只录麦克风，可实时翻译现场发言",
                en: "Records microphone only, with optional live translation for in-room speech",
                fr: "Enregistre uniquement le micro, avec traduction en direct de la salle",
                es: "Graba solo el micrófono, con traducción en vivo opcional",
                pt: "Grava apenas o microfone, com tradução ao vivo opcional",
                in: lang)
        case .listen:
            return tr(
                "只录系统声音，麦克风保持关闭",
                en: "Records system audio only; microphone stays off",
                fr: "Enregistre uniquement le son système ; le micro reste coupé",
                es: "Graba solo el audio del sistema; el micrófono permanece apagado",
                pt: "Grava apenas o áudio do sistema; o microfone fica desligado",
                in: lang)
        }
    }
    func speaker(_ source: Source, in lang: AppLanguage = L10n.current) -> String {
        if source == .system {
            return tr("对方 · 系统", en: "Other · System", fr: "Interlocuteur · Système", es: "Otro · Sistema", pt: "Apresentador · Sistema", in: lang)
        }
        if self == .room {
            return tr("现场 · 麦克风", en: "Room · Mic", fr: "Salle · Micro", es: "Sala · Mic", pt: "Sala · Microfone", in: lang)
        }
        return tr("我 · 麦克风", en: "Me · Mic", fr: "Moi · Micro", es: "Yo · Mic", pt: "Eu · Microfone", in: lang)
    }
    static let allBothMicSpeakers: Set<String> = Set(
        [AppLanguage.zh, .en, .fr, .es, .ptBR].map { Mode.both.speaker(.mic, in: $0) }
    )
}
enum SpeakerLabel {
    /// Strips internal capture-source suffixes (`" · 系统"`, `" · 麦克风"`, `" · System"`, `" · Mic"`, etc.)
    /// for UI display, LLM prompts, and transcript exports while leaving local saved records untouched.
    static func display(_ raw: String) -> String {
        let trimmed = raw.clean
        guard let range = trimmed.range(of: " · ") else { return trimmed }
        let head = String(trimmed[..<range.lowerBound]).clean
        return head.isEmpty ? trimmed : head
    }
}
enum ASR: String, CaseIterable, Codable {
    case apple = "Apple Speech", google = "Google Cloud", groq = "Groq", soniox = "Soniox",
        deepgram = "Deepgram", openai = "OpenAI Whisper", elevenlabs = "ElevenLabs",
        azure = "Azure Speech", ibmWatson = "IBM Watson", nvidiaRiva = "NVIDIA Riva",
        whisper = "本地 Whisper",
        nemo = "Nemotron 3.5 · Core ML", mlx = "Nemotron 3.5 · MLX",
        qwenSmall = "Qwen3-ASR 0.6B · MLX", qwenLarge = "Qwen3-ASR 1.7B · MLX"
    func title(in lang: AppLanguage) -> String {
        self == .whisper
            ? tr("本地 Whisper", en: "Local Whisper", fr: "Whisper local", es: "Whisper local", in: lang)
            : rawValue
    }
}
enum Translator: String, CaseIterable, Codable {
    case apple = "Apple 离线", hyMT = "Hy-MT3 1.8B", live = "Google Live Translate", google = "Google 翻译",
        deepl = "DeepL", ollama = "Ollama", off = "关闭"
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if raw == "内置 Hy-MT3 1.8B" {
            self = .hyMT
        } else if let value = Translator(rawValue: raw) {
            self = value
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown Translator: \(raw)"))
        }
    }
    func title(in lang: AppLanguage) -> String {
        switch self {
        case .apple: return tr("Apple 离线", en: "Apple Offline", fr: "Apple hors ligne", es: "Apple sin conexión", in: lang)
        case .hyMT: return "Hy-MT3 1.8B"
        case .live: return "Google Live Translate"
        case .google: return tr("Google 翻译", en: "Google Translate", fr: "Google Traduction", es: "Google Traductor", in: lang)
        case .deepl: return "DeepL"
        case .ollama: return "Ollama"
        case .off: return tr("关闭", en: "Off", fr: "Désactivé", es: "Desactivado", in: lang)
        }
    }
    var isLocalEngine: Bool { self == .apple || self == .hyMT || self == .ollama }
    var usesSourceLanguage: Bool { self != .hyMT && self != .ollama }
}
enum Provider: String, CaseIterable, Codable {
    case openai = "OpenAI"
    case anthropic = "Anthropic"
    case gemini = "Gemini"
    case deepseek = "DeepSeek"
    case openrouter = "OpenRouter"
    case groq = "Groq"
    case nvidia = "NVIDIA"
    case litellm = "LiteLLM"
    case sidrune = "Sidrune"
    case nineRouter = "9Router"
    case agentRouter = "AgentRouter"
    case custom = "OpenAI 兼容"
    case codexAppServer = "Codex App Server"
    case piCLI = "Pi CLI"

    static let webSearchPriority: [Provider] = [.deepseek, .gemini, .openai, .anthropic, .openrouter]

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .anthropic: return "Anthropic (Claude)"
        case .nvidia: return "NVIDIA NIM"
        case .codexAppServer:
            return tr("Codex App Server (ChatGPT)", en: "Codex App Server (ChatGPT)", fr: "Codex App Server (ChatGPT)", es: "Codex App Server (ChatGPT)", pt: "Codex App Server (ChatGPT)", in: lang)
        case .piCLI:
            return tr("Pi CLI (pi.dev)", en: "Pi CLI (pi.dev)", fr: "Pi CLI (pi.dev)", es: "Pi CLI (pi.dev)", pt: "Pi CLI (pi.dev)", in: lang)
        case .custom:
            return tr("OpenAI 第三方 / 兼容", en: "OpenAI-Compatible (3rd-Party)", fr: "Compatible OpenAI (Tiers)", es: "Compatible OpenAI (Terceros)", pt: "Compatível OpenAI (Terceiros)", in: lang)
        default:
            return rawValue
        }
    }

    func subtitle(in lang: AppLanguage) -> String {
        switch self {
        case .openai:
            return tr("OpenAI 原生 API · 支持联网搜索", en: "Native OpenAI API · Web search supported", fr: "API OpenAI native · Recherche web", es: "API nativa de OpenAI · Búsqueda web", in: lang)
        case .anthropic:
            return tr("Claude 原生 Messages API · 支持联网", en: "Native Claude Messages API · Web search", fr: "API Messages Claude native · Recherche web", es: "API Messages de Claude · Búsqueda web", in: lang)
        case .gemini:
            return tr("Google Gemini 原生 · 支持 Google 搜索", en: "Native Google Gemini · Google Search grounding", fr: "Google Gemini natif · Recherche Google", es: "Google Gemini nativo · Búsqueda Google", in: lang)
        case .deepseek:
            return tr("DeepSeek 官方 · 支持联网搜索与读网页", en: "Official DeepSeek · Web search & URL reader", fr: "DeepSeek officiel · Recherche web", es: "DeepSeek oficial · Búsqueda web", in: lang)
        case .openrouter:
            return tr("多模型统一聚合 · 支持联网插件", en: "Multi-model gateway · Web search plugin", fr: "Passerelle multi-modèles · Recherche web", es: "Pasarela multimodelo · Búsqueda web", in: lang)
        case .groq:
            return tr("超低延迟推理 · 与 Groq 转录共用密钥", en: "Ultra-fast inference · Shares key with Groq STT", fr: "Inférence rapide · Clé partagée avec Groq STT", es: "Inferencia rápida · Comparte clave con Groq STT", in: lang)
        case .nvidia:
            return tr("NVIDIA NIM 推理平台 · 支持自定义端点", en: "NVIDIA NIM platform · Customizable endpoint", fr: "Plateforme NVIDIA NIM · URL personnalisable", es: "Plataforma NVIDIA NIM · URL personalizable", in: lang)
        case .litellm:
            return tr("LiteLLM 统一代理 · 支持本地或自建网关", en: "LiteLLM Proxy · Local or self-hosted gateway", fr: "Proxy LiteLLM · Local ou auto-hébergé", es: "Proxy LiteLLM · Local o autoalojado", in: lang)
        case .sidrune:
            return tr("Sidrune AI 路由 · 可选国际或国内节点", en: "Sidrune AI router · Global or CN endpoint", fr: "Routeur Sidrune AI · Nœud global ou CN", es: "Router Sidrune AI · Nodo global o CN", in: lang)
        case .nineRouter:
            return tr("9Router 多商聚合代理 · 默认本地 20128 端口", en: "9Router proxy · Default localhost:20128", fr: "Proxy 9Router · Port local 20128 par défaut", es: "Proxy 9Router · Puerto local 20128 por defecto", in: lang)
        case .agentRouter:
            return tr("AgentRouter 聚合网关 · 支持自定义地址", en: "AgentRouter gateway · Customizable endpoint", fr: "Passerelle AgentRouter · URL personnalisable", es: "Pasarela AgentRouter · URL personalizable", in: lang)
        case .custom:
            return tr("任意 OpenAI 兼容中转、OneAPI、Ollama 或 vLLM", en: "Any 3rd-party OpenAI relay, Ollama, or vLLM", fr: "Tout relais compatible OpenAI, Ollama ou vLLM", es: "Cualquier relay OpenAI, Ollama o vLLM", pt: "Qualquer relay OpenAI, Ollama ou vLLM", in: lang)
        case .codexAppServer:
            return tr(
                "本机 codex app-server · 使用 ChatGPT 订阅（支持 codex-auto 轮换），只读沙箱无工具",
                en: "Local codex app-server · Uses ChatGPT subscription (codex-auto rotation), read-only no-tools",
                fr: "codex app-server local · Abonnement ChatGPT (rotation codex-auto), lecture seule",
                es: "codex app-server local · Suscripción ChatGPT (rotación codex-auto), solo lectura",
                pt: "codex app-server local · Usa assinatura ChatGPT (rotação codex-auto), somente leitura",
                in: lang)
        case .piCLI:
            return tr(
                "本机 pi --mode rpc (pi.dev) · 多商聚合，禁用工具/扩展/MCP，支持 non-ZDR 标记",
                en: "Local pi --mode rpc (pi.dev) · Multi-provider, tools/extensions/MCP disabled, non-ZDR badges",
                fr: "pi --mode rpc local (pi.dev) · Multi-fournisseurs, outils/MCP désactivés, badge non-ZDR",
                es: "pi --mode rpc local (pi.dev) · Multiproveedor, herramientas/MCP desactivados, aviso non-ZDR",
                pt: "pi --mode rpc local (pi.dev) · Multiprovedor, sem ferramentas/MCP, aviso non-ZDR",
                in: lang)
        }
    }

    var isLocalCLI: Bool {
        self == .codexAppServer || self == .piCLI
    }

    var supportsWebSearch: Bool {
        Self.webSearchPriority.contains(self)
    }

    var allowsOptionalKey: Bool {
        self == .custom || self == .litellm || self == .nineRouter || self.isLocalCLI
    }

    var hasCustomBaseURL: Bool {
        switch self {
        case .custom, .litellm, .sidrune, .nineRouter, .agentRouter, .nvidia:
            return true
        default:
            return false
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .openai: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
        case .deepseek: return "https://api.deepseek.com"
        case .openrouter: return "https://openrouter.ai/api/v1"
        case .groq: return "https://api.groq.com/openai/v1"
        case .nvidia: return "https://integrate.api.nvidia.com/v1"
        case .litellm: return "http://127.0.0.1:4000/v1"
        case .sidrune: return "https://global.sidrune.ai/v1"
        case .nineRouter: return "http://localhost:20128/v1"
        case .agentRouter: return "https://agentrouter.org/v1"
        case .custom: return "http://127.0.0.1:11434/v1"
        case .codexAppServer, .piCLI: return ""
        }
    }

    func base(_ s: Settings) -> String {
        if self == .custom {
            let trimmed = s.endpoint.clean
            return trimmed.isEmpty ? defaultBaseURL : trimmed
        }
        if hasCustomBaseURL, let custom = s.providerEndpoints[rawValue]?.clean, !custom.isEmpty {
            return custom
        }
        return defaultBaseURL
    }
}
enum Action: String, CaseIterable, Codable {
    case question = "要回答的问题", answer = "我应该回答什么", recap = "当前在讲什么", follow = "跟进问题", custom = "自定义"
    case explainConcept = "解释概念", webResearch = "联网研究概念"
    case solve = "截图解题", bilingual = "双语提示词", image = "自定义截图", explainSlide = "解析幻灯片"
    case region = "框选截图并发送"
    case chat = "自由提问", summary = "会议总结"
    static let meeting: [Action] = [.question, .answer, .recap, .follow, .custom, .explainConcept, .webResearch]
    static let pictures: [Action] = [.solve, .bilingual, .image, .explainSlide]
    var instruction: String { instruction(in: L10n.current) }
    func title(in lang: AppLanguage) -> String {
        switch self {
        case .question: return tr("要回答的问题", en: "Question to Answer", fr: "Question à répondre", es: "Pregunta a responder", pt: "Pergunta a responder", in: lang)
        case .answer: return tr("我应该回答什么", en: "What Should I Say", fr: "Que répondre", es: "Qué responder", pt: "O que responder", in: lang)
        case .recap: return tr("当前在讲什么", en: "Current Topic", fr: "Sujet actuel", es: "Tema actual", pt: "Tópico atual", in: lang)
        case .follow: return tr("跟进问题", en: "Follow-up Questions", fr: "Questions de suivi", es: "Preguntas de seguimiento", pt: "Perguntas de acompanhamento", in: lang)
        case .custom: return tr("自定义", en: "Custom", fr: "Personnalisé", es: "Personalizado", pt: "Personalizado", in: lang)
        case .explainConcept: return tr("解释概念", en: "Explain Concept", fr: "Expliquer le concept", es: "Explicar concepto", pt: "Explicar conceito", in: lang)
        case .webResearch: return tr("联网研究概念", en: "Web Research", fr: "Recherche web", es: "Investigar en web", pt: "Pesquisar na web", in: lang)
        case .solve: return tr("截图解题", en: "Solve Screenshot", fr: "Résoudre la capture", es: "Resolver captura", pt: "Resolver captura", in: lang)
        case .bilingual: return tr("双语提示词", en: "Coding Prompt", fr: "Prompt bilingue", es: "Prompt bilingüe", pt: "Prompt de código", in: lang)
        case .image: return tr("自定义截图", en: "Custom Screenshot", fr: "Capture libre", es: "Captura personalizada", pt: "Captura personalizada", in: lang)
        case .explainSlide: return tr("解析幻灯片", en: "Explain Slide", fr: "Expliquer la diapositive", es: "Explicar diapositiva", pt: "Explicar slide", in: lang)
        case .region: return tr("框选截图并发送", en: "Capture Region & Send", fr: "Capturer une zone et envoyer", es: "Capturar área y enviar", pt: "Capturar área e enviar", in: lang)
        case .chat: return tr("自由提问", en: "Ask Anything", fr: "Question libre", es: "Pregunta libre", pt: "Pergunta livre", in: lang)
        case .summary: return tr("会议总结", en: "Meeting Summary", fr: "Compte rendu", es: "Resumen de la reunión", pt: "Resumo da apresentação", in: lang)
        }
    }
    func buttonTitle(in lang: AppLanguage) -> String {
        switch self {
        case .question: return tr("要回答的问题", en: "Question", fr: "Question", es: "Pregunta", pt: "Pergunta", in: lang)
        case .answer: return tr("我应该回答什么", en: "Answer", fr: "Réponse", es: "Respuesta", pt: "Resposta", in: lang)
        case .recap: return tr("当前在讲什么", en: "Recap", fr: "Résumé", es: "Resumen", pt: "Resumo", in: lang)
        case .follow: return tr("跟进问题", en: "Follow-up", fr: "Relances", es: "Seguir", pt: "Perguntas", in: lang)
        case .custom: return tr("自定义", en: "Custom", fr: "Perso", es: "Propio", pt: "Custom", in: lang)
        case .explainConcept: return tr("概念", en: "Concept", fr: "Concept", es: "Concepto", pt: "Conceito", in: lang)
        case .webResearch: return tr("研究", en: "Research", fr: "Web+", es: "Web+", pt: "Pesquisar", in: lang)
        default: return title(in: lang)
        }
    }
    static let defaultInstructions: [Action: Set<String>] = Dictionary(
        uniqueKeysWithValues: Action.allCases.map { action in
            var forms = Set<String>()
            for lang in [AppLanguage.zh, .en, .fr, .es, .ptBR] {
                forms.insert(action.instruction(in: lang).clean)
                forms.insert(action.instruction(in: lang).replacingOccurrences(of: ReplyLanguages.token, with: lang.nativeName).clean)
                forms.insert(action.legacyInstruction(in: lang).clean)
            }
            return (action, forms)
        }
    )
    static func isBuiltInDefault(_ text: String, for action: Action) -> Bool {
        defaultInstructions[action, default: []].contains(text.clean)
    }
    func instruction(in lang: AppLanguage) -> String {
        let prefix = tr(
            "请使用 \(ReplyLanguages.token) 回答。",
            en: "Answer in \(ReplyLanguages.token). ",
            fr: "Réponds en \(ReplyLanguages.token). ",
            es: "Responde en \(ReplyLanguages.token). ",
            pt: "Responda em \(ReplyLanguages.token). ",
            in: lang)
        return prefix + task(in: lang)
    }
    private func legacyInstruction(in lang: AppLanguage) -> String {
        let prefix = tr(
            "请用简体中文回答，忽略会议语言。",
            en: "Answer in English regardless of the meeting language. ",
            fr: "Réponds en français, quelle que soit la langue de la réunion. ",
            es: "Responde en español, sin importar el idioma de la reunión. ",
            pt: "Responda em Português (Brasil), independentemente do idioma da apresentação. ",
            in: lang)
        return prefix + task(in: lang).replacingOccurrences(of: ReplyLanguages.token, with: lang.nativeName)
    }
    private func task(in lang: AppLanguage) -> String {
        switch self {
        case .question:
            return tr(
                "只复述当前轮到我回答的最后一个问题，包含全部限制和子问题。没有时说「目前没有需要回答的问题」。",
                en: "Restate only the latest question directed at me to answer, including all constraints and sub-questions. If there is none, say \"There is currently no question to answer.\"",
                fr: "Reformule uniquement la dernière question à laquelle je dois répondre, avec toutes ses contraintes et sous-questions. S'il n'y en a aucune, dis « Il n'y a actuellement aucune question à laquelle répondre. »",
                es: "Repite únicamente la última pregunta que me toca responder, incluyendo todas las restricciones y subpreguntas. Si no hay ninguna, di «Actualmente no hay ninguna pregunta por responder.»",
                pt: "Repita apenas a última pergunta direcionada a mim, incluindo todas as restrições e subperguntas. Se não houver nenhuma, diga \"No momento não há pergunta para responder.\"",
                in: lang)
        case .answer:
            return tr(
                "直接写出我现在可以说出口的回答，逐项覆盖对方仍在等我回答的问题。没有时说「目前没有需要回答的问题」。缺少个人经历或事实时明确标明。",
                en: "Write a direct, spoken-ready response I can say right now, addressing every part of the question still awaiting my answer. If there is none, say \"There is currently no question to answer.\" Clearly flag any missing personal experience or facts.",
                fr: "Rédige directement une réponse prête à être dite à l'oral maintenant, couvrant chaque point de la question encore en attente. S'il n'y en a aucune, dis « Il n'y a actuellement aucune question à laquelle répondre. » Signale clairement tout fait ou expérience personnelle manquant.",
                es: "Redacta directamente una respuesta lista para decir en voz alta ahora mismo, cubriendo cada punto de la pregunta que sigue esperando mi respuesta. Si no hay ninguna, di «Actualmente no hay ninguna pregunta por responder.» Indica claramente si faltan datos o experiencias personales.",
                pt: "Escreva uma resposta direta e pronta para falar agora, cobrindo cada parte da pergunta ainda pendente. Se não houver nenhuma, diga \"No momento não há pergunta para responder.\" Indique claramente se faltar algum dado ou experiência pessoal.",
                in: lang)
        case .recap:
            return tr(
                "解释当前这一段对话在讨论什么、为什么谈到这里、说到哪一步。只补充理解它必需的前文。",
                en: "Explain what the current segment of the conversation is about, why it got here, and where it stands now. Include only the prior context strictly needed to understand it.",
                fr: "Explique de quoi parle le passage actuel de la discussion, comment on en est arrivé là et où l'on en est. N'ajoute que le contexte antérieur strictement nécessaire pour comprendre.",
                es: "Explica qué se está tratando en este tramo de la conversación, por qué se llegó a este punto y en qué etapa está. Incluye solo el contexto previo indispensable para entenderlo.",
                pt: "Explique sobre o que trata este trecho da apresentação, por que chegou até aqui e em que ponto está. Inclua apenas o contexto anterior estritamente necessário.",
                in: lang)
        case .follow:
            return tr(
                "给我三个可以顺着当前话题提出的具体问题，避免重复已解决的问题。",
                en: "Suggest three specific follow-up questions I can ask naturally on the current topic, avoiding anything already resolved.",
                fr: "Propose trois questions précises que je peux poser dans la continuité du sujet actuel, sans répéter ce qui est déjà résolu.",
                es: "Sugiere tres preguntas concretas que puedo hacer siguiendo el tema actual, evitando repetir lo que ya quedó resuelto.",
                pt: "Sugira três perguntas concretas que posso fazer sobre o tópico atual, evitando repetir o que já foi resolvido.",
                in: lang)
        case .custom:
            return tr(
                "整理当前分歧和下一步可采取的行动。",
                en: "Summarize the current disagreements and concrete next steps I can take.",
                fr: "Résume les points de désaccord actuels et les prochaines actions concrètes à envisager.",
                es: "Resume los desacuerdos actuales y los próximos pasos concretos que se pueden tomar.",
                pt: "Resuma os pontos de divergência atuais e os próximos passos concretos.",
                in: lang)
        case .explainConcept:
            return tr(
                "识别当前正在讨论的核心技术概念、缩写或术语，用 \(ReplyLanguages.token) 依次说明：1) 直接定义，2) 实际如何工作，3) 具体例子或类比，4) 与当前演示上下文的关系。避免空话。",
                en: "Identify the main technical concept, acronym, or term being discussed right now and explain it in \(ReplyLanguages.token) with: (1) direct definition, (2) how it works in practice, (3) concrete example or analogy, (4) how it connects to the presentation context. Stay concise and concrete.",
                fr: "Identifie le concept technique, l'acronyme ou le terme principal discuté en ce moment et explique-le en \(ReplyLanguages.token) : (1) définition directe, (2) fonctionnement concret, (3) exemple ou analogie, (4) lien avec le contexte de la présentation.",
                es: "Identifica el concepto técnico, sigla o término principal que se está discutiendo ahora y explícalo en \(ReplyLanguages.token) con: (1) definición directa, (2) cómo funciona en la práctica, (3) ejemplo o analogía concreta, (4) relación con el contexto de la presentación.",
                pt: "Identifique o principal conceito técnico, sigla ou termo discutido agora e explique em \(ReplyLanguages.token): (1) definição direta, (2) como funciona na prática, (3) exemplo concreto ou analogia, (4) como se conecta ao contexto da apresentação. Seja direto e objetivo.",
                in: lang)
        case .webResearch:
            return tr(
                "针对当前演示中的核心概念、指标或论断进行联网检索，用 \(ReplyLanguages.token) 给出权威文档要点、基准对比、常见权衡与最新事实，并简要标注来源。如果用户附带了具体问题，优先回答该问题。",
                en: "Search the web for authoritative documentation, benchmarks, trade-offs, and current facts on the active concept or claim in the presentation. Answer concisely in \(ReplyLanguages.token) and cite sources succinctly. If a specific question is provided, prioritize answering it.",
                fr: "Recherche sur le web la documentation officielle, les benchmarks, compromis et faits récents sur le concept ou l'affirmation en cours. Réponds de façon concise en \(ReplyLanguages.token) en citant brièvement les sources. Si une question précise est fournie, traite-la en priorité.",
                es: "Busca en la web documentación oficial, benchmarks, compromisos y datos actuales sobre el concepto o afirmación activa de la presentación. Responde en \(ReplyLanguages.token) citando fuentes brevemente. Si hay una pregunta concreta, priorízala.",
                pt: "Pesquise na web documentação oficial, benchmarks, trade-offs e fatos atuais sobre o conceito ou afirmação ativa na apresentação. Responda de forma objetiva em \(ReplyLanguages.token) citando fontes sucintamente. Se houver uma pergunta específica, priorize respondê-la.",
                in: lang)
        case .solve:
            return tr(
                "我正在做代码面试题。根据题图，依次用 \(ReplyLanguages.token) 解释题目和输入输出要求、说明解题思路和复杂度、给出完整代码。编程语言优先按题图要求，否则使用 Python 并注明。截图缺失的约束请明确标出。",
                en: "I am solving a coding interview problem. Based on the screenshot, explain the problem statement and input/output requirements in \(ReplyLanguages.token), outline the approach and time/space complexity, and provide complete code. Prefer the language requested in the screenshot; otherwise use Python and note it. Clearly flag any missing constraints.",
                fr: "Je résous un exercice d'entretien de programmation. D'après la capture, explique l'énoncé et les entrées/sorties attendues en \(ReplyLanguages.token), détaille la démarche et la complexité, puis fournis le code complet. Utilise en priorité le langage demandé sur la capture, sinon Python en le précisant. Signale clairement toute contrainte manquante.",
                es: "Estoy resolviendo un ejercicio de entrevista técnica de programación. Según la captura, explica el enunciado y los requisitos de entrada/salida en \(ReplyLanguages.token), detalla el enfoque y la complejidad, y proporciona el código completo. Prioriza el lenguaje indicado en la captura; si no aparece, usa Python e indícalo. Señala claramente cualquier restricción que falte.",
                pt: "Estou resolvendo um problema de programação. Com base na captura, explique o enunciado e requisitos de entrada/saída em \(ReplyLanguages.token), detalhe a abordagem e complexidade de tempo/espaço e forneça o código completo. Priorize a linguagem pedida na captura; caso contrário, use Python e informe. Destaque restrições ausentes.",
                in: lang)
        case .bilingual:
            return tr(
                "我正在做代码面试题。先用 \(ReplyLanguages.token) 说明题目和需要完成的任务，再提供两份等义、可独立复制给编程助手的实现提示词。分别标记「中文版」和「英文版」，用两个独立代码块。提示词应复述题意、输入输出、可见约束、边界情况及验收要求。只有英文版代码块内的提示词使用英语。若题图不完整，注明哪些信息待确认。",
                en: "I am solving a coding interview problem. First explain the problem and task in \(ReplyLanguages.token), then provide a complete, self-contained implementation prompt inside a code block that can be pasted directly into a coding assistant. Restate the problem, input/output, visible constraints, edge cases, and acceptance criteria. Note any details missing from the screenshot.",
                fr: "Je résous un exercice d'entretien de programmation. Explique d'abord le problème et la tâche en \(ReplyLanguages.token), puis fournis deux prompts d'implémentation équivalents, prêts à copier vers un assistant de code : un bloc marqué « Version française » et un bloc marqué « Version anglaise », dans deux blocs de code séparés. Chaque prompt doit reprendre l'énoncé, les entrées/sorties, les contraintes visibles, les cas limites et les critères de validation. Seul le bloc « Version anglaise » doit être rédigé en anglais. Indique toute information manquante.",
                es: "Estoy resolviendo un ejercicio de entrevista técnica de programación. Primero explica el problema y la tarea en \(ReplyLanguages.token), y luego proporciona dos prompts de implementación equivalentes y listos para copiar en un asistente de código: un bloque marcado «Versión en español» y otro «Versión en inglés», en dos bloques de código separados. Cada prompt debe repetir el enunciado, entradas/salidas, restricciones visibles, casos límite y criterios de aceptación. Solo el bloque «Versión en inglés» debe escribirse en inglés. Indica si falta algún dato en la captura.",
                pt: "Estou resolvendo um problema de programação. Primeiro explique o problema e a tarefa em \(ReplyLanguages.token), depois forneça um prompt de implementação completo e autocontido em um bloco de código pronto para colar em um assistente de código, contendo enunciado, entrada/saída, restrições, casos de borda e critérios de aceite. Indique qualquer informação ausente na captura.",
                in: lang)
        case .explainSlide:
            return tr(
                "分析当前演示幻灯片、架构图、表格或代码，用 \(ReplyLanguages.token) 输出：1) 核心论点，2) 关键术语与缩写释义，3) 图表/数据/代码要点，4) 值得追问的局限或注意点。标注看不清的部分。",
                en: "Analyze the captured presentation slide, diagram, table, or code in \(ReplyLanguages.token): (1) central thesis, (2) key technical terms and acronyms decoded, (3) visual/chart/code takeaways, (4) critical questions or caveats. Note anything unreadable.",
                fr: "Analyse la diapositive, le schéma, le tableau ou le code capturé en \(ReplyLanguages.token) : (1) thèse centrale, (2) termes techniques et acronymes décodés, (3) points clés visuels/données/code, (4) questions critiques ou limites. Signale tout élément illisible.",
                es: "Analiza la diapositiva, diagrama, tabla o código capturado en \(ReplyLanguages.token): (1) tesis central, (2) términos técnicos y siglas explicados, (3) conclusiones visuales/datos/código, (4) preguntas críticas o salvedades. Indica cualquier parte ilegible.",
                pt: "Analise o slide, diagrama, tabela ou código capturado em \(ReplyLanguages.token): (1) tese central, (2) termos técnicos e siglas decodificados, (3) principais conclusões visuais/dados/código, (4) perguntas críticas ou ressalvas. Indique qualquer parte ilegível.",
                in: lang)
        case .region:
            return tr(
                "根据框选截图和会议上下文回答图中的问题。先给出结论，再解释依据和步骤。涉及代码时给出可复制的完整代码。信息不足时注明缺失内容。",
                en: "Answer the question shown in the selected screen region using the meeting context. Start with the conclusion, then explain the reasoning and steps. Provide complete copyable code when code is involved. Note any missing information.",
                fr: "Réponds à la question visible sur la zone capturée en t'appuyant sur le contexte de la réunion. Donne d'abord la conclusion, puis explique le raisonnement et les étapes. Fournis un code complet et copiable s'il s'agit de code. Signale toute information manquante.",
                es: "Responde a la pregunta de la zona capturada usando el contexto de la reunión. Da primero la conclusión y luego explica el razonamiento y los pasos. Si implica código, ofrece código completo listo para copiar. Indica si falta información.",
                pt: "Responda à pergunta da região capturada usando o contexto da apresentação. Comece pela conclusão, depois explique o raciocínio e os passos. Se envolver código, forneça código completo copiável. Indique informações ausentes.",
                in: lang)
        case .image:
            return tr(
                "解释截图中的内容，列出我接下来应该做什么，注明无法辨认的信息。",
                en: "Explain what is shown in the screenshot, list what I should do next, and note anything unreadable.",
                fr: "Explique ce qui figure sur la capture d'écran, indique ce que je dois faire ensuite et signale ce qui est illisible.",
                es: "Explica qué aparece en la captura de pantalla, indica qué debo hacer a continuación y señala cualquier parte ilegible.",
                pt: "Explique o que aparece na captura de tela, liste o que devo fazer em seguida e sinalize qualquer trecho ilegível.",
                in: lang)
        case .chat:
            return tr(
                "结合会议和用户提供的资料，回答用户这次的提问。",
                en: "Answer the user's question using the meeting transcript and the provided background materials.",
                fr: "Réponds à la question de l'utilisateur en t'appuyant sur la réunion et les documents fournis.",
                es: "Responde a la pregunta del usuario apoyándote en la reunión y en el material de contexto proporcionado.",
                pt: "Responda à pergunta do usuário usando a transcrição da apresentação e os materiais de contexto fornecidos.",
                in: lang)
        case .summary:
            return tr(
                "仅依据整场转录，用 \(ReplyLanguages.token) Markdown 输出。第一行用 # 加一个简短、具体的会议标题。接着依次使用 ## 会议总结（按讨论过程详细归纳）、## 摘要（两三句话）、## 行动项（任务、负责人、截止日期）、## 关键要点（决定、分歧、风险及时间点）。缺失信息写未明确。",
                en: "Based strictly on the full transcript, output Markdown in \(ReplyLanguages.token). Start the first line with # followed by a short, specific meeting title. Then use these exact sections in order: ## Meeting Summary (detailed chronological synthesis), ## Overview (two or three sentences), ## Action Items (task, owner, due date), and ## Key Points (decisions, disagreements, risks, and dates). Write 'Not specified' for missing details.",
                fr: "En t'appuyant uniquement sur l'intégralité de la transcription, rédige en Markdown en \(ReplyLanguages.token). La première ligne commence par # suivi d'un titre court et précis. Enchaîne ensuite exactement avec : ## Compte rendu (synthèse détaillée dans l'ordre de la discussion), ## Résumé (deux ou trois phrases), ## Actions à suivre (tâche, responsable, échéance) et ## Points clés (décisions, désaccords, risques et dates). Indique « Non précisé » si une information manque.",
                es: "Basándote únicamente en la transcripción completa, escribe la salida en Markdown en \(ReplyLanguages.token). La primera línea empieza por # seguido de un título breve y concreto. Continúa exactamente con estas secciones: ## Resumen detallado (síntesis cronológica detallada), ## Síntesis (dos o tres frases), ## Elementos de acción (tarea, responsable, fecha límite) y ## Puntos clave (decisiones, desacuerdos, riesgos y fechas). Escribe «No especificado» cuando falte información.",
                pt: "Com base apenas na transcrição completa, responda em Markdown em \(ReplyLanguages.token). A primeira linha começa com # seguido de um título curto e específico. Depois use exatamente estas seções em ordem: ## Resumo Detalhado (síntese cronológica detalhada), ## Visão Geral (duas ou três frases), ## Próximos Passos (tarefa, responsável, prazo) e ## Pontos-Chave (decisões, divergências, riscos e datas). Escreva 'Não especificado' quando faltar informação.",
                in: lang)
        }
    }
}
struct ModelRoute: Codable, Identifiable, Equatable {
    var id = UUID()
    var provider: Provider
    var model = ""
    var enabled = false
}
enum DockIcon: String, Codable, CaseIterable {
    case meeting = "Meeting Me", launch = "Launch", activity = "活动监视器", finder = "访达"
    static let cleanCases: [DockIcon] = [.meeting, .launch]
    func title(in lang: AppLanguage) -> String {
        switch self {
        case .meeting: return "Meeting Me"
        case .launch, .activity, .finder: return "Launch"
        }
    }
}
enum SystemCapabilities {
    /// Apple `SpeechAnalyzer` / `SpeechTranscriber` / `AssetInventory` require macOS 26.0+.
    static var supportsAppleSpeechAnalyzer: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }
    /// Headless `TranslationSession(installedSource:target:)` without a SwiftUI view requires macOS 26.0+.
    static var supportsHeadlessAppleTranslation: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }
    /// Low-latency `Translation` strategy (`preferredStrategy: .lowLatency`) requires macOS 26.4+.
    static var supportsLowLatencyTranslation: Bool {
        if #available(macOS 26.4, *) { return true }
        return false
    }
}
extension ASR {
    var isLocal: Bool { self == .apple || self == .nemo || localModel != nil }
    var isOnlineService: Bool { !isLocal }
    static let onlineChoices = ASR.allCases.filter(\.isOnlineService)
    var isSupportedOnCurrentOS: Bool {
        self != .apple || SystemCapabilities.supportsAppleSpeechAnalyzer
    }
    static var availableCases: [ASR] {
        allCases.filter(\.isSupportedOnCurrentOS)
    }
    static let localChoices = ASR.allCases.filter(\.isLocal)
    static var availableLocalChoices: [ASR] {
        localChoices.filter(\.isSupportedOnCurrentOS)
    }
    static func defaultEngine(
        supportsAppleSpeech: Bool = SystemCapabilities.supportsAppleSpeechAnalyzer,
        nemoAvailable: Bool = Nemo.available
    ) -> ASR {
        if supportsAppleSpeech { return .apple }
        return nemoAvailable ? .nemo : .mlx
    }
}
extension Translator {
    var isSupportedOnCurrentOS: Bool {
        self != .apple || SystemCapabilities.supportsHeadlessAppleTranslation
    }
    static var availableCases: [Translator] {
        allCases.filter(\.isSupportedOnCurrentOS)
    }
    static var availableMicChoices: [Translator] {
        [Translator.apple, .hyMT, .google, .deepl, .ollama].filter(\.isSupportedOnCurrentOS)
    }
    static func defaultEngine(
        supportsHeadlessTranslation: Bool = SystemCapabilities.supportsHeadlessAppleTranslation
    ) -> Translator {
        supportsHeadlessTranslation ? .apple : .off
    }
    static func defaultMicEngine(
        supportsHeadlessTranslation: Bool = SystemCapabilities.supportsHeadlessAppleTranslation
    ) -> Translator {
        supportsHeadlessTranslation ? .apple : .google
    }
}
enum ImageDetail: String, Codable, Sendable {
    case auto, low, high
}

enum ScreenCaptureMode: String, CaseIterable, Codable, Sendable {
    case scStream1FPS
    case discreteSnapshot

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .scStream1FPS:
            return tr("SCStream 1 FPS（推荐，dirtyRects 省电）", en: "SCStream 1 FPS (Recommended, dirtyRects)", fr: "SCStream 1 FPS (recommandé)", es: "SCStream 1 FPS (recomendado)", pt: "SCStream 1 FPS (recomendado, dirtyRects)", in: lang)
        case .discreteSnapshot:
            return tr("离散快照 2.5s（SCScreenshotManager）", en: "Discrete Snapshot 2.5s (SCScreenshotManager)", fr: "Capture discrète 2,5 s", es: "Captura discreta 2,5 s", pt: "Snapshot Discreto 2,5s (SCScreenshotManager)", in: lang)
        }
    }
}

enum ScreenTargetKind: String, CaseIterable, Codable, Sendable {
    case window
    case region
    case display

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .window:
            return tr("指定窗口（推荐）", en: "Window (Recommended)", fr: "Fenêtre (recommandé)", es: "Ventana (recomendado)", pt: "Janela específica (recomendado)", in: lang)
        case .region:
            return tr("屏幕选区 (ROI)", en: "Region (ROI)", fr: "Zone (ROI)", es: "Región (ROI)", pt: "Região selecionada (ROI)", in: lang)
        case .display:
            return tr("整个显示器", en: "Full Display", fr: "Écran entier", es: "Pantalla completa", pt: "Tela inteira (display)", in: lang)
        }
    }
}

enum ScreenWatchProfile: String, CaseIterable, Codable, Sendable {
    case presentation
    case general
    case codeReview

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .presentation:
            return tr("演示 / 学习", en: "Presentation / Study", fr: "Présentation / Étude", es: "Presentación / Estudio", pt: "Apresentação / Estudo", in: lang)
        case .general:
            return tr("通用屏幕助手", en: "General Screen Copilot", fr: "Assistant écran général", es: "Asistente general", pt: "Assistente Geral de Tela", in: lang)
        case .codeReview:
            return tr("代码 / 审查", en: "Code / Review", fr: "Code / Revue", es: "Código / Revisión", pt: "Revisão / Código", in: lang)
        }
    }

    var next: ScreenWatchProfile {
        switch self {
        case .presentation: return .general
        case .general: return .codeReview
        case .codeReview: return .presentation
        }
    }
}

struct ScreenWatchConfig: Codable, Equatable, Sendable {
    var enabled: Bool = false
    var captureMode: ScreenCaptureMode = .scStream1FPS
    var targetKind: ScreenTargetKind = .window
    var profile: ScreenWatchProfile = .presentation
    var cooldownSeconds: Int = 20
    var dwellSeconds: Double = 1.2
    var maxAnalysesPerMinute: Int = 3
    var autoPauseWhenHidden: Bool = true
    var useLowEffortForWatch: Bool = true

    var clampedCooldown: Int { min(max(cooldownSeconds, 5), 180) }
    var clampedDwell: Double { min(max(dwellSeconds, 0.3), 10.0) }
    var clampedBudgetPerMinute: Int { min(max(maxAnalysesPerMinute, 1), 12) }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let v = try c.decodeIfPresent(Bool.self, forKey: .enabled) { enabled = v }
        if let v = try c.decodeIfPresent(ScreenCaptureMode.self, forKey: .captureMode) { captureMode = v }
        if let v = try c.decodeIfPresent(ScreenTargetKind.self, forKey: .targetKind) { targetKind = v }
        if let v = try c.decodeIfPresent(ScreenWatchProfile.self, forKey: .profile) { profile = v }
        if let v = try c.decodeIfPresent(Int.self, forKey: .cooldownSeconds) { cooldownSeconds = v }
        if let v = try c.decodeIfPresent(Double.self, forKey: .dwellSeconds) { dwellSeconds = v }
        if let v = try c.decodeIfPresent(Int.self, forKey: .maxAnalysesPerMinute) { maxAnalysesPerMinute = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .autoPauseWhenHidden) { autoPauseWhenHidden = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .useLowEffortForWatch) { useLowEffortForWatch = v }
    }
}

struct Settings: Codable {
    var uiLanguage = AppLanguage.system
    var replyLanguage = ""
    var mode = Mode.both, asr = ASR.defaultEngine(), translator = Translator.defaultEngine()
    var mic = "", output = "", speech = "en-US", micSpeech = "", source = "en", target = "zh-Hans"
    var endpoint = "http://127.0.0.1:11434/v1", whisper = "http://127.0.0.1:8080/inference"
    var providerEndpoints = [String: String]()
    var ollama = "http://127.0.0.1:11434", translationModel = ""
    var translationPrompt = ""
    var liveModel = "gemini-3.5-live-translate-preview", project = "", sonioxModel = "stt-rt-v6"
    var deepgramModel = "nova-3"
    var openaiSTTModel = "gpt-4o-mini-transcribe"
    var elevenlabsModel = "scribe_v2"
    var azureSpeechRegion = "eastus"
    var ibmWatsonURL = ""
    var ibmWatsonModel = ""
    var nvidiaRivaURL = "http://127.0.0.1:9000/v1/audio/transcriptions"
    var nvidiaRivaModel = ""
    var enabledOnlineASR = [ASR]()
    var routes = [Provider.openai, .anthropic, .gemini, .deepseek].map { ModelRoute(provider: $0) }
    var prompts = [String: String]()
    var display: UInt32 = 0
    var opacity = 0.84, stealth = false, lines = 3, translatedLines = 2, silence = 20, fontSize = 15.0
    var subtitleFontSize = 15.0, subtitleLines = 3, subtitleTranslatedLines = 2
    var translationLineBreaks = true
    var autoSummary = true
    var translateMic = false, showMic = true, light = false, originalImage = false
    var primaryAccount = 0, useScreenAudio = false
    var hotkeys = [String: Int]()
    var shortcutStyle = 0
    var micTranslator = Translator.defaultMicEngine()
    var directMic = false, subtitles = false
    var normalIcon = DockIcon.meeting, stealthIcon = DockIcon.launch
    var zeroFocus = true, hideDockIcon = true
    var backupASR = ASR.mlx
    var resolvedLanguage: AppLanguage { uiLanguage.resolved }
    var effectiveTranslationPrompt: String {
        let trimmed = translationPrompt.clean
        if trimmed.isEmpty || L10n.allDefaultTranslationPrompts.contains(trimmed) {
            return L10n.defaultTranslationPrompt(in: resolvedLanguage)
        }
        return translationPrompt
    }
    var speechPacks: [String] {
        var codes = SpeechLanguages.common
        for code in [speech, micSpeech, appleBackupLanguage].map({ $0.clean })
        where !code.isEmpty && code != "auto" && !codes.contains(code) { codes.append(code) }
        return codes
    }
    var bindings = [String: KeyBinding]()
    var minimumPanelWidth = 620
    var appleBackupLanguage = ""
    var recognitionOrder: [ASR] {
        recognitionOrder(supportsAppleSpeech: SystemCapabilities.supportsAppleSpeechAnalyzer)
    }
    func recognitionOrder(supportsAppleSpeech: Bool) -> [ASR] {
        if supportsAppleSpeech {
            if asr == .apple { return [.apple] }
            if asr.isLocal || backupASR == .apple || !backupASR.isLocal { return [asr, .apple] }
            return [asr, backupASR, .apple]
        }
        if asr.isLocal || backupASR == .apple || !backupASR.isLocal || backupASR == asr {
            return [asr]
        }
        return [asr, backupASR]
    }
    mutating func normalizeForPlatform(
        supportsAppleSpeech: Bool = SystemCapabilities.supportsAppleSpeechAnalyzer,
        supportsHeadlessTranslation: Bool = SystemCapabilities.supportsHeadlessAppleTranslation,
        nemoAvailable: Bool = Nemo.available
    ) {
        if !supportsAppleSpeech {
            if asr == .apple {
                asr = ASR.defaultEngine(supportsAppleSpeech: false, nemoAvailable: nemoAvailable)
            }
            if backupASR == .apple {
                backupASR = nemoAvailable && asr != .nemo ? .nemo : .mlx
            }
        }
        if !supportsHeadlessTranslation {
            if translator == .apple { translator = .off }
            if micTranslator == .apple { micTranslator = .google }
        }
    }
    var hideSeconds = 4, hideKey = 0, hideModifiers = 0
    var preferredRoute: UUID?
    var windowTranslation = true
    var trashMeetingFiles = false
    var saveListenHistory = true
    var echoCancellation = false
    var autoStopMinutes = 5
    var ragModuleEnabled = false
    var showDocumentsWhenRAGDisabled = true
    var ragEmbeddingModel = RAGCatalog.defaultLocalEmbedding
    var ragCustomLocalEmbeddingPath = ""
    var ragChunking = ChunkingConfig()
    var ragRerank = RerankConfig()
    var ragSelectedProjectID: UUID? = nil
    var ragIncludePastMeetings = false
    var ragDefaultOnInMeeting = false
    var conceptWatch = ConceptWatchConfig()
    var remoteCompanionEnabled = false
    var remoteCompanionBindLAN = false
    var remoteCompanionPort: UInt16 = 17890
    var autoCheckUpdates = false
    var localTranslationSoftLimit = 280
    var codexBinaryPath = ""
    var codexUseAutoHome = true
    var codexCustomHome = ""
    var codexReasoningEffort = "medium"
    var codexWatchEffort = "low"
    var piBinaryPath = ""
    var piThinkingLevel = "medium"
    var piWatchThinkingLevel = "low"
    var piStrictPrivacyBlockNonZDR = false
    var screenWatch = ScreenWatchConfig()
    var screenResearch = ScreenResearchConfig()
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let v = try c.decodeIfPresent(AppLanguage.self, forKey: .uiLanguage) { uiLanguage = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .replyLanguage) { replyLanguage = v }
        if let v = try c.decodeIfPresent(Mode.self, forKey: .mode) { mode = v }
        if let v = try c.decodeIfPresent(ASR.self, forKey: .asr) { asr = v }
        if let v = try c.decodeIfPresent(Translator.self, forKey: .translator) { translator = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .mic) { mic = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .output) { output = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .speech) { speech = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .micSpeech) { micSpeech = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .source) { source = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .target) { target = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .endpoint) { endpoint = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .whisper) { whisper = v }
        if let v = try c.decodeIfPresent([String: String].self, forKey: .providerEndpoints) { providerEndpoints = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .ollama) { ollama = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .translationModel) { translationModel = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .translationPrompt) { translationPrompt = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .liveModel) { liveModel = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .project) { project = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .sonioxModel) { sonioxModel = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .deepgramModel) { deepgramModel = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .openaiSTTModel) { openaiSTTModel = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .elevenlabsModel) { elevenlabsModel = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .azureSpeechRegion) { azureSpeechRegion = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .ibmWatsonURL) { ibmWatsonURL = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .ibmWatsonModel) { ibmWatsonModel = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .nvidiaRivaURL) { nvidiaRivaURL = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .nvidiaRivaModel) { nvidiaRivaModel = v }
        if let v = try c.decodeIfPresent([ASR].self, forKey: .enabledOnlineASR) { enabledOnlineASR = v }
        if let v = try c.decodeIfPresent([ModelRoute].self, forKey: .routes) { routes = v }
        if let v = try c.decodeIfPresent([String: String].self, forKey: .prompts) { prompts = v }
        if let v = try c.decodeIfPresent(UInt32.self, forKey: .display) { display = v }
        if let v = try c.decodeIfPresent(Double.self, forKey: .opacity) { opacity = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .stealth) { stealth = v }
        if let v = try c.decodeIfPresent(Int.self, forKey: .lines) { lines = v }
        if let v = try c.decodeIfPresent(Int.self, forKey: .translatedLines) { translatedLines = v }
        if let v = try c.decodeIfPresent(Int.self, forKey: .silence) { silence = v }
        if let v = try c.decodeIfPresent(Double.self, forKey: .fontSize) { fontSize = v }
        if let v = try c.decodeIfPresent(Double.self, forKey: .subtitleFontSize) { subtitleFontSize = v }
        if let v = try c.decodeIfPresent(Int.self, forKey: .subtitleLines) { subtitleLines = v }
        if let v = try c.decodeIfPresent(Int.self, forKey: .subtitleTranslatedLines) { subtitleTranslatedLines = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .translationLineBreaks) { translationLineBreaks = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .autoSummary) { autoSummary = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .translateMic) { translateMic = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .showMic) { showMic = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .light) { light = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .originalImage) { originalImage = v }
        if let v = try c.decodeIfPresent(Int.self, forKey: .primaryAccount) { primaryAccount = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .useScreenAudio) { useScreenAudio = v }
        if let v = try c.decodeIfPresent([String: Int].self, forKey: .hotkeys) { hotkeys = v }
        if let v = try c.decodeIfPresent(Int.self, forKey: .shortcutStyle) { shortcutStyle = v }
        if let v = try c.decodeIfPresent(Translator.self, forKey: .micTranslator) { micTranslator = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .directMic) { directMic = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .subtitles) { subtitles = v }
        if let v = try c.decodeIfPresent(DockIcon.self, forKey: .normalIcon) { normalIcon = v }
        if let v = try c.decodeIfPresent(DockIcon.self, forKey: .stealthIcon) { stealthIcon = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .zeroFocus) { zeroFocus = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .hideDockIcon) { hideDockIcon = v }
        if let v = try c.decodeIfPresent(ASR.self, forKey: .backupASR) { backupASR = v }
        if let v = try c.decodeIfPresent([String: KeyBinding].self, forKey: .bindings) { bindings = v }
        if let v = try c.decodeIfPresent(Int.self, forKey: .minimumPanelWidth) { minimumPanelWidth = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .appleBackupLanguage) { appleBackupLanguage = v }
        if let v = try c.decodeIfPresent(Int.self, forKey: .hideSeconds) { hideSeconds = v }
        if let v = try c.decodeIfPresent(Int.self, forKey: .hideKey) { hideKey = v }
        if let v = try c.decodeIfPresent(Int.self, forKey: .hideModifiers) { hideModifiers = v }
        preferredRoute = try c.decodeIfPresent(UUID.self, forKey: .preferredRoute)
        if let v = try c.decodeIfPresent(Bool.self, forKey: .windowTranslation) { windowTranslation = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .trashMeetingFiles) { trashMeetingFiles = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .saveListenHistory) { saveListenHistory = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .echoCancellation) { echoCancellation = v }
        if let v = try c.decodeIfPresent(Int.self, forKey: .autoStopMinutes) { autoStopMinutes = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .ragModuleEnabled) { ragModuleEnabled = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .showDocumentsWhenRAGDisabled) { showDocumentsWhenRAGDisabled = v }
        if let v = try c.decodeIfPresent(EmbeddingModelSpec.self, forKey: .ragEmbeddingModel) { ragEmbeddingModel = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .ragCustomLocalEmbeddingPath) { ragCustomLocalEmbeddingPath = v }
        if let v = try c.decodeIfPresent(ChunkingConfig.self, forKey: .ragChunking) { ragChunking = v }
        if let v = try c.decodeIfPresent(RerankConfig.self, forKey: .ragRerank) { ragRerank = v }
        ragSelectedProjectID = try c.decodeIfPresent(UUID.self, forKey: .ragSelectedProjectID)
        if let v = try c.decodeIfPresent(Bool.self, forKey: .ragIncludePastMeetings) { ragIncludePastMeetings = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .ragDefaultOnInMeeting) { ragDefaultOnInMeeting = v }
        if let v = try c.decodeIfPresent(ConceptWatchConfig.self, forKey: .conceptWatch) { conceptWatch = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .remoteCompanionEnabled) { remoteCompanionEnabled = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .remoteCompanionBindLAN) { remoteCompanionBindLAN = v }
        if let v = try c.decodeIfPresent(UInt16.self, forKey: .remoteCompanionPort) { remoteCompanionPort = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .autoCheckUpdates) { autoCheckUpdates = v }
        if let v = try c.decodeIfPresent(Int.self, forKey: .localTranslationSoftLimit) { localTranslationSoftLimit = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .codexBinaryPath) { codexBinaryPath = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .codexUseAutoHome) { codexUseAutoHome = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .codexCustomHome) { codexCustomHome = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .codexReasoningEffort) { codexReasoningEffort = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .codexWatchEffort) { codexWatchEffort = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .piBinaryPath) { piBinaryPath = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .piThinkingLevel) { piThinkingLevel = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .piWatchThinkingLevel) { piWatchThinkingLevel = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .piStrictPrivacyBlockNonZDR) { piStrictPrivacyBlockNonZDR = v }
        if let v = try c.decodeIfPresent(ScreenWatchConfig.self, forKey: .screenWatch) { screenWatch = v }
        if let v = try c.decodeIfPresent(ScreenResearchConfig.self, forKey: .screenResearch) { screenResearch = v }
    }
    var clampedLocalTranslationSoftLimit: Int { min(max(localTranslationSoftLimit, 120), 600) }
    var showsDocumentsTab: Bool { ragModuleEnabled || showDocumentsWhenRAGDisabled }
    var shouldSaveCurrentMeeting: Bool { mode != .listen || saveListenHistory }
    func effectiveFontSize(subtitles: Bool) -> Double { subtitles ? subtitleFontSize : fontSize }
    func effectiveLines(subtitles: Bool) -> Int { subtitles ? subtitleLines : lines }
    func effectiveTranslatedLines(subtitles: Bool) -> Int { subtitles ? subtitleTranslatedLines : translatedLines }
    var translationVisible: Bool { windowTranslation && effectiveTranslatedLines(subtitles: subtitles) > 0 && translator != .off }
    func translation(for src: Source) -> Settings? {
        guard translationVisible, mode.sources.contains(src), src == .system || mode == .room || translateMic else {
            return nil
        }
        var result = self
        if src == .mic {
            if translator == .live { result.translator = micTranslator }
            if !micSpeech.isEmpty { result.source = micSpeech }
        }
        return result
    }
    var enabledRoutes: [ModelRoute] { routes.filter { $0.enabled && !$0.model.clean.isEmpty } }
    var selectedRoute: UUID? {
        enabledRoutes.first(where: { $0.id == preferredRoute })?.id ?? enabledRoutes.first?.id
    }
    var webSearchPreferredRoute: ModelRoute? {
        let eligible = enabledRoutes.filter { $0.provider.supportsWebSearch }
        if let currentID = selectedRoute, let current = eligible.first(where: { $0.id == currentID }) {
            return current
        }
        for provider in Provider.webSearchPriority {
            if let match = eligible.first(where: { $0.provider == provider }) { return match }
        }
        return eligible.first
    }
    var prioritized: Settings { prioritized(webSearch: false) }
    func prioritized(webSearch: Bool) -> Settings {
        var copy = self
        if webSearch {
            let eligible = copy.enabledRoutes.filter { $0.provider.supportsWebSearch }
            var ordered = [ModelRoute]()
            if let preferred = webSearchPreferredRoute { ordered.append(preferred) }
            for provider in Provider.webSearchPriority {
                for route in eligible where route.provider == provider && !ordered.contains(where: { $0.id == route.id }) {
                    ordered.append(route)
                }
            }
            copy.routes = ordered
            return copy
        }
        if let i = copy.routes.firstIndex(where: { $0.id == selectedRoute }) {
            let route = copy.routes.remove(at: i); copy.routes.insert(route, at: 0)
        }
        return copy
    }
    func baseURL(for provider: Provider) -> String {
        provider.base(self)
    }
    mutating func setBaseURL(_ value: String, for provider: Provider) {
        if provider == .custom {
            endpoint = value
        } else if provider.hasCustomBaseURL {
            let trimmed = value.clean
            if trimmed.isEmpty || trimmed == provider.defaultBaseURL {
                providerEndpoints.removeValue(forKey: provider.rawValue)
            } else {
                providerEndpoints[provider.rawValue] = value
            }
        }
    }
    var effectiveReplyLanguage: String {
        let custom = replyLanguage.clean
        return custom.isEmpty ? resolvedLanguage.nativeName : custom
    }
    func renderTargetLanguage(_ text: String) -> String {
        text.replacingOccurrences(
            of: ReplyLanguages.token,
            with: effectiveReplyLanguage,
            options: .caseInsensitive)
    }
    func hasCustomPrompt(_ action: Action) -> Bool {
        guard let custom = prompts[action.rawValue]?.clean, !custom.isEmpty else { return false }
        return !Action.isBuiltInDefault(custom, for: action)
    }
    func promptTemplate(_ action: Action) -> String {
        if hasCustomPrompt(action), let custom = prompts[action.rawValue] {
            return custom
        }
        return action.instruction(in: resolvedLanguage)
    }
    func selectedModels(for provider: Provider) -> Set<String> {
        Set(routes.filter { $0.provider == provider && !$0.model.clean.isEmpty }.map { $0.model.clean })
    }
    mutating func toggleModel(_ modelID: String, for provider: Provider) {
        let trimmed = modelID.clean
        guard !trimmed.isEmpty else { return }
        if let idx = routes.firstIndex(where: { $0.provider == provider && $0.model.clean == trimmed }) {
            let sameProviderCount = routes.filter { $0.provider == provider }.count
            if sameProviderCount > 1 {
                routes.remove(at: idx)
            } else {
                routes[idx].model = ""
                routes[idx].enabled = false
            }
            return
        }
        if let emptyIdx = routes.firstIndex(where: { $0.provider == provider && $0.model.clean.isEmpty }) {
            routes[emptyIdx].model = trimmed
            routes[emptyIdx].enabled = true
            return
        }
        let insertAt = routes.lastIndex(where: { $0.provider == provider }).map { $0 + 1 } ?? routes.endIndex
        routes.insert(ModelRoute(provider: provider, model: trimmed, enabled: true), at: insertAt)
    }
    mutating func reorderRoute(id: UUID, to targetID: UUID) {
        guard id != targetID,
            let from = routes.firstIndex(where: { $0.id == id }),
            let to = routes.firstIndex(where: { $0.id == targetID })
        else { return }
        routes.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
    }
    func language(_ src: Source) -> String { src == .mic && !micSpeech.isEmpty ? micSpeech : speech }
    func isOnlineASRConfigured(
        _ engine: ASR,
        hasSecret: (String) -> Bool = { !Vault.read($0).isEmpty },
        hasGoogleServiceAccount: Bool? = nil
    ) -> Bool {
        switch engine {
        case .google:
            return hasSecret("Google Cloud") || (hasGoogleServiceAccount ?? !GoogleAuth.installed(primaryAccount).isEmpty)
        case .groq: return hasSecret(Provider.groq.rawValue)
        case .soniox: return hasSecret("Soniox")
        case .deepgram: return hasSecret("Deepgram")
        case .openai: return hasSecret(Provider.openai.rawValue)
        case .elevenlabs: return hasSecret("ElevenLabs")
        case .azure: return hasSecret("Azure Speech") && !azureSpeechRegion.clean.isEmpty
        case .ibmWatson: return hasSecret("IBM Watson") && !ibmWatsonURL.clean.isEmpty
        case .nvidiaRiva:
            return !nvidiaRivaURL.clean.isEmpty && (hasSecret(Provider.nvidia.rawValue) || enabledOnlineASR.contains(.nvidiaRiva))
        case .whisper:
            return !whisper.clean.isEmpty && enabledOnlineASR.contains(.whisper)
        default:
            return true
        }
    }
    func selectableASRChoices(
        supportsAppleSpeech: Bool = SystemCapabilities.supportsAppleSpeechAnalyzer,
        hasSecret: (String) -> Bool = { !Vault.read($0).isEmpty },
        hasGoogleServiceAccount: Bool? = nil
    ) -> [ASR] {
        var result = ASR.allCases.filter { $0.isLocal && ($0 != .apple || supportsAppleSpeech) }
        for engine in ASR.onlineChoices {
            if enabledOnlineASR.contains(engine),
                isOnlineASRConfigured(engine, hasSecret: hasSecret, hasGoogleServiceAccount: hasGoogleServiceAccount)
            {
                result.append(engine)
            }
        }
        if asr.isOnlineService && !result.contains(asr) {
            result.append(asr)
        }
        return result
    }
    mutating func setOnlineASR(_ engine: ASR, enabled: Bool) {
        guard engine.isOnlineService else { return }
        if enabled {
            if !enabledOnlineASR.contains(engine) { enabledOnlineASR.append(engine) }
        } else {
            enabledOnlineASR.removeAll { $0 == engine }
            if asr == engine { asr = ASR.defaultEngine() }
        }
    }
    func prompt(_ action: Action) -> String {
        renderTargetLanguage(promptTemplate(action))
    }
}
struct Attachment: Codable, Identifiable {
    var id = UUID()
    var name: String
    var text: String
}
struct Meeting: Codable, Identifiable {
    var id = UUID()
    var title = ""
    var start = Date()
    var end: Date?
    var mode = Mode.both
    var context = ""
    var files = [Attachment]()
    var summary = ""
    var imported: Bool?
    var directory: String?
    var generatedTitle: String?
    var folder: URL { Store.meetingsDirectory.appendingPathComponent(directory ?? id.uuidString) }
    var displayTitle: String {
        let date = Self.format(start, "yyyy-MM-dd HH:mm")
        guard let generatedTitle, !generatedTitle.clean.isEmpty else { return date }
        return generatedTitle + "  ·  " + date
    }
    static func format(_ date: Date, _ pattern: String) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = pattern
        return f.string(from: date)
    }
    static func folderName(_ date: Date) -> String { format(date, "yyyy-MM-dd HH-mm-ss-SSS") }
    mutating func applySummary(_ markdown: String) {
        summary = markdown
        if let heading = markdown.split(separator: "\n").first(where: { $0.hasPrefix("# ") }) {
            generatedTitle = String(heading.dropFirst(2).prefix(100)).replacingOccurrences(of: "**", with: "").clean
            if let generatedTitle, !generatedTitle.isEmpty { title = generatedTitle }
        }
    }
    func audio(_ source: Source) -> URL { folder.appendingPathComponent(source.rawValue + ".wav") }
}
struct Line: Codable, Identifiable, Equatable {
    var id = UUID()
    var time: Double
    var speaker: String
    var text: String
    var partial = false
}
struct Reply: Codable, Identifiable {
    var id = UUID()
    var question: String
    var answer: String
    var model: String
    var turn: Turn?
    var image: String?
    var isSummary: Bool?
    var ragCitations: [String]?
    var webSources: [ResearchSource]?
}
func clockText(_ seconds: Double) -> String {
    let n = max(0, Int(seconds))
    return String(format: "%02d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
}
func ordered(_ lines: [Line]) -> [Line] { lines.sorted { $0.time < $1.time } }

enum ReplyLanguages {
    static let token = "{targetlanguage}"
    static let presets = [
        "Português (Brasil)",
        "简体中文",
        "繁體中文",
        "English",
        "Français",
        "Español",
        "日本語",
        "한국어",
        "Deutsch",
    ]
}

enum SpeechLanguages {
    static let common = ["fr-FR", "en-US", "en-GB", "zh-CN"]
    static func name(_ code: String, in lang: AppLanguage = L10n.current) -> String {
        switch lang.resolved {
        case .zh:
            return ["fr-FR": "法语（法国）", "en-US": "英语（美国）", "en-GB": "英语（英国）", "zh-CN": "中文（中国大陆）", "es-ES": "西班牙语（西班牙）", "pt-BR": "葡萄牙语（巴西）"][code]
                ?? Locale(identifier: "zh-Hans").localizedString(forIdentifier: code) ?? code
        default:
            return Locale(identifier: lang.localeIdentifier).localizedString(forIdentifier: code) ?? code
        }
    }
}
