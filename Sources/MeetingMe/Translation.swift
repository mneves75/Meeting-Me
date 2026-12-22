import Foundation
import MeetingMeRAG
import NaturalLanguage
import Translation

enum HyMTLocal {
    static let spec = LocalTranslationSpec.hyMT3Small

    static var modelsRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Meeting Me/Models/Translation", isDirectory: true)
    }
    static var modelURL: URL {
        modelsRoot.appendingPathComponent(spec.localFileName)
    }
    static var runtimeBinaryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Meeting Me/Runtime/embedding/llama-server")
    }
    static var isModelFileInstalled: Bool {
        guard FileManager.default.fileExists(atPath: modelURL.path) else { return false }
        let size = (try? modelURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return size >= 1_000_000
    }
    static var isRuntimeInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: runtimeBinaryURL.path)
    }
    static var ready: Bool {
        isModelFileInstalled && isRuntimeInstalled
    }

    static func targetLanguageName(_ code: String) -> String {
        switch code {
        case "zh-Hans", "zh", "zh-CN": return "Chinese (Simplified)"
        case "zh-Hant", "zh-TW", "zh-HK": return "Chinese (Traditional)"
        case "en", "en-US", "en-GB": return "English"
        case "fr", "fr-FR": return "French"
        case "es", "es-ES": return "Spanish"
        case "ja", "ja-JP": return "Japanese"
        case "ko", "ko-KR": return "Korean"
        case "de", "de-DE": return "German"
        default:
            return Locale(identifier: "en").localizedString(forIdentifier: code)
                ?? Locale(identifier: "en").localizedString(forLanguageCode: code.baseLanguage)
                ?? code
        }
    }

    static func chineseTargetLanguageName(_ code: String) -> String {
        switch code {
        case "zh-Hans", "zh", "zh-CN": return "简体中文"
        case "zh-Hant", "zh-TW", "zh-HK": return "繁体中文"
        case "en", "en-US", "en-GB": return "英语"
        case "fr", "fr-FR": return "法语"
        case "es", "es-ES": return "西班牙语"
        case "ja", "ja-JP": return "日语"
        case "ko", "ko-KR": return "韩语"
        case "de", "de-DE": return "德语"
        default:
            return Locale(identifier: "zh-Hans").localizedString(forIdentifier: code)
                ?? Locale(identifier: "zh-Hans").localizedString(forLanguageCode: code.baseLanguage)
                ?? targetLanguageName(code)
        }
    }

    private static func isLikelyChinese(_ text: String) -> Bool {
        var hasHan = false
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x3040...0x30FF).contains(v) { return false }
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) { hasHan = true }
        }
        return hasHan
    }

    static func systemPrompt(for target: String, sourceText: String = "") -> String {
        switch target {
        case "zh-Hans", "zh", "zh-CN":
            return "将以下文本翻译为中国大陆的简体中文，注意只需要输出翻译后的结果，不要额外解释："
        case "zh-Hant", "zh-TW", "zh-HK":
            return "将以下文本翻译为繁体中文，注意只需要输出翻译后的结果，不要额外解释："
        default:
            if isLikelyChinese(sourceText) {
                return "将以下文本翻译为\(chineseTargetLanguageName(target))，注意只需要输出翻译后的结果，不要额外解释："
            }
            return "Translate the following segment into \(targetLanguageName(target)), without additional explanation."
        }
    }

    static func cleanOutput(_ raw: String) -> String {
        var cleaned = raw
        for token in ["<｜hy_place▁holder▁no▁2｜>", "<｜hy_end▁of▁sentence｜>", "<｜hy_EOT｜>"] {
            cleaned = cleaned.replacingOccurrences(of: token, with: "")
        }
        return cleaned.clean
    }

    static func warm() async throws {
        guard ready else { return }
        _ = try await LocalServerHost.shared.ensureRunning(slot: .translation, modelPath: modelURL.path)
    }

    static func translate(_ text: String, _ s: Settings) async throws -> String {
        guard ready else {
            throw Failure(tr(
                "Hy-MT3 1.8B 尚未下载，请在「设置 → 翻译」点击下载模型。",
                en: "Hy-MT3 1.8B is not downloaded yet. Download it in Settings → Translate.",
                fr: "Hy-MT3 1.8B n'est pas encore téléchargé. Télécharge-le dans Réglages → Traduire.",
                es: "Hy-MT3 1.8B aún no está descargado. Descárgalo en Ajustes → Traducir.",
                pt: "O Hy-MT3 1.8B ainda não foi baixado. Baixe o modelo em Ajustes → Traduzir.",
                in: s.resolvedLanguage))
        }
        let baseURL = try await LocalServerHost.shared.ensureRunning(slot: .translation, modelPath: modelURL.path)
        let instruction = systemPrompt(for: s.target, sourceText: text)
        let body: JSON = [
            "model": spec.id,
            "messages": [
                ["role": "system", "content": instruction],
                ["role": "user", "content": text],
            ],
            "temperature": 0.2,
            "top_p": 0.8,
            "top_k": 20,
            "repeat_penalty": 1.05,
            "max_tokens": 512,
            "stop": ["<｜hy_place▁holder▁no▁2｜>", "<｜hy_end▁of▁sentence｜>", "<｜hy_EOT｜>"],
            "stream": false,
        ]
        let json = try await HTTP.json(
            baseURL.appendingPathComponent("v1/chat/completions").absoluteString,
            body,
            headers: ["Authorization": "Bearer " + LocalServerHost.shared.apiKey],
            timeout: 20)
        let content = ((json["choices"] as? [JSON])?.first?["message"] as? JSON)?["content"] as? String
        return try nonempty(content.map(cleanOutput))
    }
}

actor Offline {
    static let shared = Offline()
    private var sessions = [String: TranslationSession]()
    private static func makeAvailability() -> LanguageAvailability {
        if #available(macOS 26.4, *) {
            return LanguageAvailability(preferredStrategy: .lowLatency)
        }
        return LanguageAvailability()
    }
    static func languages(_ target: String) async -> [(String, Bool)] {
        let a = makeAvailability()
        var list = [(String, Bool)]()
        for lang in await a.supportedLanguages {
            let state = await a.status(from: lang, to: .init(identifier: target))
            list.append((lang.minimalIdentifier, state == .installed))
        }
        return list.sorted { $0.0 < $1.0 }
    }
    func translate(_ text: String, _ s: Settings) async throws -> String {
        let code =
            s.source == "auto" ? (NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue ?? s.speech) : s.source
        if code == s.target || (code.baseLanguage == s.target.baseLanguage && code.baseLanguage != "zh") {
            return text
        }
        if code.baseLanguage == "zh" && s.target == "zh-Hans" {
            return text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
        }
        let key = code + ">" + s.target
        if sessions[key] == nil {
            guard #available(macOS 26.0, *) else {
                throw Failure(tr(
                    "Apple 离线翻译需要 macOS 26 及以上版本，请在「设置 → 翻译」选择 Google、DeepL 或 Ollama。",
                    en: "Apple offline translation requires macOS 26 or later. Choose Google, DeepL, or Ollama in Settings → Translate.",
                    fr: "La traduction hors ligne Apple nécessite macOS 26 ou ultérieur. Choisis Google, DeepL ou Ollama dans Réglages → Traduire.",
                    es: "La traducción sin conexión de Apple requiere macOS 26 o posterior. Elige Google, DeepL u Ollama en Ajustes → Traducir.",
                    pt: "A tradução offline da Apple requer o macOS 26 ou posterior. Escolha Google, DeepL ou Ollama em Ajustes → Traduzir.",
                    in: s.resolvedLanguage))
            }
            let a = Self.makeAvailability()
            let languages = await a.supportedLanguages
            let to = Locale.Language(identifier: s.target)
            // An English regional pack can translate English from another region.
            let candidates =
                [Locale.Language(identifier: code)]
                + languages.filter { $0.minimalIdentifier.baseLanguage == code.baseLanguage }
            var match: Locale.Language?
            for candidate in candidates {
                if await a.status(from: candidate, to: to) == .installed { match = candidate; break }
            }
            guard let from = match else {
                throw Failure(tr(
                    "Apple 离线翻译未就绪，请在设置下载 \(code) → \(s.target) 语言包。",
                    en: "Apple offline translation not ready. Download \(code) → \(s.target) in Settings.",
                    fr: "Traduction hors ligne Apple non prête. Télécharge \(code) → \(s.target) dans les Réglages.",
                    es: "Traducción sin conexión de Apple no lista. Descarga \(code) → \(s.target) en Ajustes.",
                    pt: "A tradução offline da Apple ainda não está pronta. Baixe \(code) → \(s.target) nos Ajustes.",
                    in: s.resolvedLanguage))
            }
            if #available(macOS 26.4, *) {
                sessions[key] = TranslationSession(installedSource: from, target: to, preferredStrategy: .lowLatency)
            } else {
                sessions[key] = TranslationSession(installedSource: from, target: to)
            }
        }
        guard let session = sessions[key] else {
            throw Failure(tr("无法准备离线翻译", en: "Could not prepare offline translation", fr: "Impossible de préparer la traduction hors ligne", es: "No se pudo preparar la traducción sin conexión", pt: "Não foi possível preparar a tradução offline", in: s.resolvedLanguage))
        }
        return try nonempty(try await session.translate(text).targetText)
    }
}
enum Translate {
    static func remote(_ text: String, _ s: Settings) async throws -> String {
        switch s.translator {
        case .google:
            var body: JSON = ["q": text, "target": googleCode(s.target), "format": "text"]
            if s.source != "auto" { body["source"] = googleCode(s.source) }
            let json = try await GoogleAuth.shared.request(
                tr("翻译", en: "Translation", fr: "Traduction", es: "Traducción", pt: "Tradução", in: s.resolvedLanguage),
                s.primaryAccount, "https://translation.googleapis.com/language/translate/v2", body, timeout: 4
            )
            let rows = (json["data"] as? JSON)?["translations"] as? [JSON]
            return try nonempty(rows?.first?["translatedText"] as? String)
                .replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&amp;", with: "&")
        case .deepl:
            let key = try Vault.require("DeepL")
            let host = key.hasSuffix(":fx") ? "api-free.deepl.com" : "api.deepl.com"
            var body: JSON = [
                "text": [text],
                "target_lang": s.target.hasPrefix("zh")
                    ? s.target.uppercased() : s.target.baseLanguage.uppercased(),
            ]
            if s.source != "auto" { body["source_lang"] = s.source.baseLanguage.uppercased() }
            let json = try await HTTP.json(
                "https://" + host + "/v2/translate", body, headers: ["Authorization": "DeepL-Auth-Key " + key],
                timeout: 4)
            return try nonempty((json["translations"] as? [JSON])?.first?["text"] as? String)
        case .hyMT:
            return try await HyMTLocal.translate(text, s)
        case .ollama:
            let instruction = s.effectiveTranslationPrompt.replacingOccurrences(of: "{target}", with: s.target)
            let messages = [["role": "system", "content": instruction], ["role": "user", "content": text]]
            let json = try await HTTP.json(
                s.ollama + "/api/chat",
                ["model": s.translationModel, "messages": messages, "stream": false, "think": false], timeout: 15)
            return try nonempty((json["message"] as? JSON)?["content"] as? String)
        default: throw Failure(tr("未选择文本翻译服务", en: "No text translation service selected", fr: "Aucun service de traduction texte sélectionné", es: "No se seleccionó servicio de traducción de texto", pt: "Nenhum serviço de tradução de texto selecionado", in: s.resolvedLanguage))
        }
    }
    static func googleCode(_ code: String) -> String {
        if code.hasPrefix("zh") { return code.contains("Hant") ? "zh-TW" : "zh-CN" }
        return code.baseLanguage
    }
}
