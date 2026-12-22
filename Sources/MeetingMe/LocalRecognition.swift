import Foundation
import Speech

/// Replay buffered audio before continuing the same input, including file streams
/// whose iterator pulls data on demand. Each instance has a single consumer.
private final class BufferedFrames {
    var iterator: AsyncStream<Frame>.Iterator
    private var prefix: ArraySlice<Frame> = []
    init(_ frames: AsyncStream<Frame>) { iterator = frames.makeAsyncIterator() }
    func stream(startingWith frames: [Frame]) -> AsyncStream<Frame> {
        prefix = frames[...]
        return AsyncStream(unfolding: {
            if let next = self.prefix.popFirst() { return next }
            return await self.iterator.next()
        })
    }
}

extension Recognition {
    static func qwenLanguage(_ code: String) -> String {
        if code == "auto" { return "" }
        if code.hasPrefix("yue") { return "Cantonese" }
        return Locale(identifier: "en").localizedString(forLanguageCode: code.baseLanguage) ?? code
    }

    /// Qwen decodes a bounded speech segment. Each preview replaces the
    /// previous hypothesis. Commit once at a pause or the segment limit.
    static func qwen(_ frames: AsyncStream<Frame>, model: LocalModel, language: String, emit: @escaping Emit)
        async throws
    {
        let languageName = qwenLanguage(language)
        try await MLXSpeech.worker(model).warm(model)
        var pcm = Data()
        var start = 0.0, quiet = 0, previewAt = 51200
        var speaking = false
        func decode(final: Bool) async throws {
            let text = try await MLXSpeech.worker(model).call(
                "", "transcribe", pcm.base64EncodedString(), model: model, language: languageName)
            try Task.checkCancellation()
            await emit(text, start, final)
        }
        for await frame in frames {
            try Task.checkCancellation()
            let voiced = frame.data.level > 0.002
            if !speaking && !voiced {
                pcm.append(frame.data)
                pcm = Data(pcm.suffix(9600))
                continue
            }
            if !speaking {
                start = max(0, frame.start - Double(pcm.count) / 32000)
                speaking = true
            }
            pcm.append(frame.data)
            quiet = voiced ? 0 : quiet + frame.data.count
            if quiet >= 19200 || pcm.count >= 384000 {
                try await decode(final: true)
                pcm.removeAll(keepingCapacity: true)
                speaking = false
                previewAt = 51200
            } else if pcm.count >= previewAt && voiced {
                try await decode(final: false)
                previewAt = pcm.count + 64000
            }
        }
        if speaking { try await decode(final: true) }
    }

    static func appleLocale(for language: String, installed: [String]) throws -> String {
        let preferred = ["english": ["en-US", "en-GB"], "french": ["fr-FR"], "chinese": ["zh-CN", "zh-Hans-CN"]]
        let name = language.lowercased()
        let available = installed.filter { qwenLanguage($0).lowercased() == name }.sorted()
        if let match = ((preferred[name] ?? []) + available).first(where: installed.contains) { return match }
        let detectedName = language.isEmpty ? tr("未知语言", en: "unknown language", fr: "langue inconnue", es: "idioma desconocido", pt: "idioma desconhecido") : language
        throw Failure(tr(
            "自动检测为 \(detectedName)，请安装对应的 Apple Speech 语言包或手动指定语言。",
            en: "Detected \(detectedName). Install the matching Apple Speech language pack or pick a language manually.",
            fr: "Langue détectée : \(detectedName). Installe le pack Apple Speech correspondant ou choisis la langue manuellement.",
            es: "Se detectó \(detectedName). Instala el paquete de Apple Speech correspondiente o elige el idioma manualmente.",
            pt: "Idioma detectado — \(detectedName). Instale o pacote correspondente do reconhecimento de fala da Apple ou escolha o idioma manualmente."))
    }

    /// SpeechTranscriber needs a concrete locale before it can start. Detect
    /// from the first spoken seconds locally, then replay them into Apple.
    static func automaticApple(_ frames: AsyncStream<Frame>, _ emit: @escaping Emit) async throws {
        guard #available(macOS 26.0, *) else { throw appleSpeechUnavailableError() }
        guard LocalModel.small.installed else {
            throw Failure(tr(
                "Apple 自动选语言需要 Qwen3-ASR 0.6B，请在转录设置下载，或手动选择语言。",
                en: "Apple auto-detect requires Qwen3-ASR 0.6B. Download it in Speech Settings or choose a language manually.",
                fr: "La détection automatique Apple nécessite Qwen3-ASR 0.6B. Télécharge-le dans Dictée ou choisis la langue.",
                es: "La detección automática de Apple requiere Qwen3-ASR 0.6B. Descárgalo en Voz o elige el idioma manualmente.",
                pt: "A detecção automática da Apple requer o Qwen3-ASR 0.6B. Baixe o modelo nos ajustes de fala ou escolha o idioma manualmente."))
        }
        let source = BufferedFrames(frames)
        var buffered = [Frame](), sample = Data()
        while let frame = await source.iterator.next() {
            try Task.checkCancellation()
            let voiced = frame.data.level > 0.002
            if sample.isEmpty && !voiced {
                buffered = [frame]
                continue
            }
            buffered.append(frame)
            if voiced { sample.append(frame.data) }
            if sample.count >= 96000 || (sample.count >= 32000 && !voiced) || buffered.count >= 100 { break }
        }
        guard !sample.isEmpty else { return }
        let detected = try await MLXSpeech.worker(.small).call(
            "", "detect", sample.base64EncodedString(), model: .small)
        let installed = await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) }
        let code = try appleLocale(for: detected, installed: installed)
        await reportSwitch(tr("Apple Speech 已自动选择 ", en: "Apple Speech selected ", fr: "Apple Speech a choisi ", es: "Apple Speech seleccionó ", pt: "Reconhecimento de fala da Apple selecionou ") + code)
        try await apple(source.stream(startingWith: buffered), code, emit)
    }

    static func whisperFailure(_ settings: Settings, _ error: Error) -> String {
        let l = settings.resolvedLanguage
        let url = URL(string: settings.whisper)
        let host = url?.host ?? tr("地址无效", en: "invalid URL", fr: "URL invalide", es: "URL no válida", pt: "URL inválida", in: l)
        let endpoint = host + (url?.port.map { ":\($0)" } ?? "")
        return tr(
            "Whisper 转录服务 \(endpoint) 连接或识别失败。请检查 whisper-server 是否已启动及地址是否正确。",
            en: "Whisper server \(endpoint) failed. Check that whisper-server is running and the URL is correct. ",
            fr: "Échec du serveur Whisper \(endpoint). Vérifie que whisper-server est lancé et que l'URL est correcte. ",
            es: "Error en el servidor Whisper \(endpoint). Comprueba que whisper-server esté activo y la URL sea correcta. ",
            pt: "Falha no servidor Whisper \(endpoint). Verifique se o whisper-server está em execução e se a URL está correta. ",
            in: l) + error.localizedDescription
    }

}
