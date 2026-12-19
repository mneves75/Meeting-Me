import Foundation

enum AppLanguage: String, CaseIterable, Codable, Identifiable {
    case system = "system"
    case zh = "zh-Hans"
    case en = "en"
    case fr = "fr"
    case es = "es"
    case ptBR = "pt-BR"

    var id: String { rawValue }

    var resolved: AppLanguage {
        if self != .system { return self }
        return Self.resolveSystem(preferredLanguages: Locale.preferredLanguages)
    }

    static func resolveSystem(preferredLanguages: [String]) -> AppLanguage {
        guard let primary = preferredLanguages.first?.lowercased() else { return .en }
        if primary.hasPrefix("zh") { return .zh }
        if primary.hasPrefix("en") { return .en }
        if primary.hasPrefix("fr") { return .fr }
        if primary.hasPrefix("es") { return .es }
        if primary.hasPrefix("pt") { return .ptBR }
        return .en
    }

    var localeIdentifier: String {
        switch resolved {
        case .zh: return "zh-Hans"
        case .en: return "en"
        case .fr: return "fr"
        case .es: return "es"
        case .ptBR: return "pt-BR"
        case .system: return "en"
        }
    }

    var nativeName: String {
        switch self {
        case .system: return tr("跟随系统", en: "Follow System", fr: "Système", es: "Sistema", pt: "Sistema", in: resolved)
        case .zh: return "简体中文"
        case .en: return "English"
        case .fr: return "Français"
        case .es: return "Español"
        case .ptBR: return "Português (Brasil)"
        }
    }

    func pickerLabel(in lang: AppLanguage) -> String {
        if self == .system {
            return tr("跟随系统", en: "Follow System", fr: "Suivre le système", es: "Seguir al sistema", pt: "Seguir o sistema", in: lang)
                + " (\(Self.system.resolved.nativeName))"
        }
        return nativeName
    }
}

enum L10n {
    private static let lock = NSLock()
    private static var stored: AppLanguage = AppLanguage.system.resolved

    static var current: AppLanguage {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue.resolved } }
    }

    static func defaultTranslationPrompt(in lang: AppLanguage) -> String {
        tr(
            "将输入忠实翻译成 {target}，保留专有名词，只输出译文。",
            en: "Translate the input faithfully into {target}. Preserve proper nouns and output only the translation.",
            fr: "Traduis fidèlement le texte en {target}. Conserve les noms propres et ne renvoie que la traduction.",
            es: "Traduce fielmente el texto a {target}. Conserva los nombres propios y devuelve únicamente la traducción.",
            pt: "Traduza fielmente o texto para {target}. Preserve nomes próprios e retorne apenas a tradução.",
            in: lang
        )
    }

    static let allDefaultTranslationPrompts: Set<String> = Set(
        [AppLanguage.zh, .en, .fr, .es, .ptBR].map { defaultTranslationPrompt(in: $0) }
    )

    static func micTranslationSpeaker(in lang: AppLanguage) -> String {
        tr("麦克风译文", en: "Mic Translation", fr: "Traduction micro", es: "Traducción mic", pt: "Tradução do microfone", in: lang)
    }

    static func systemTranslationSpeaker(in lang: AppLanguage) -> String {
        tr("系统译文", en: "System Translation", fr: "Traduction système", es: "Traducción sistema", pt: "Tradução do sistema", in: lang)
    }

    static let allMicTranslationSpeakers: Set<String> = Set(
        [AppLanguage.zh, .en, .fr, .es, .ptBR].map { micTranslationSpeaker(in: $0) }
    )

    static func isMicTranslationSpeaker(_ speaker: String) -> Bool {
        allMicTranslationSpeakers.contains(speaker)
    }

    static func isSwitchMessage(_ message: String) -> Bool {
        let normalized = message.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        return normalized.contains("切换") || normalized.contains("switched to")
            || normalized.contains("switching to") || normalized.contains("bascule")
            || normalized.contains("cambiando a") || normalized.contains("cambiado a")
            || normalized.contains("trocado para") || normalized.contains("alternado para")
            || normalized.contains("mudou para")
    }

    static func languageName(_ code: String, in lang: AppLanguage) -> String {
        (Locale(identifier: lang.localeIdentifier).localizedString(forIdentifier: code) ?? code) + " · " + code
    }

    static func subtitlesWindowTitle(in lang: AppLanguage) -> String {
        tr("Meeting Me · 字幕", en: "Meeting Me · Captions", fr: "Meeting Me · Sous-titres", es: "Meeting Me · Subtítulos", pt: "Meeting Me · Legendas", in: lang)
    }

    static func secretDisplayName(_ key: String, in lang: AppLanguage) -> String {
        if let provider = Provider(rawValue: key) { return provider.title(in: lang) }
        return key
    }
}

@inline(__always)
func tr(_ zh: String, en: String, fr: String, es: String, pt: String? = nil, in lang: AppLanguage = L10n.current) -> String {
    switch lang.resolved {
    case .zh: return zh
    case .en: return en
    case .fr: return fr
    case .es: return es
    case .ptBR: return pt ?? en
    case .system: return en
    }
}
