import AVFoundation
import Speech

#if canImport(FluidAudio)
    import FluidAudio
#endif

struct Frame {
    let data: Data
    let end: Double
    var start: Double { max(0, end - Double(data.count) / 32000) }
}
typealias Emit = @MainActor (String, Double, Bool) -> Void
typealias Notice = @MainActor (String) -> Void

enum Recognition {
    static func appleSpeechUnavailableError(in lang: AppLanguage = L10n.current) -> Failure {
        Failure(tr(
            "Apple Speech 需要 macOS 26 及以上版本，请在「设置 → 转录」中选择 Nemotron、Qwen3-ASR、Whisper 或云端服务。",
            en: "Apple Speech requires macOS 26 or later. Choose Nemotron, Qwen3-ASR, Local Whisper, or a cloud engine in Settings → Speech.",
            fr: "Apple Speech nécessite macOS 26 ou ultérieur. Choisis Nemotron, Qwen3-ASR, Whisper local ou un moteur cloud dans Réglages → Dictée.",
            es: "Apple Speech requiere macOS 26 o posterior. Elige Nemotron, Qwen3-ASR, Whisper local o un motor en la nube en Ajustes → Voz.",
            pt: "O reconhecimento de fala da Apple requer o macOS 26 ou posterior. Escolha Nemotron, Qwen3-ASR, Whisper local ou um serviço em nuvem em Ajustes → Fala.",
            in: lang))
    }
    static func install(_ code: String) async throws {
        guard #available(macOS 26.0, *) else { throw appleSpeechUnavailableError() }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: code)) else {
            throw Failure(tr("Apple Speech 不支持该语言", en: "Apple Speech does not support this language", fr: "Apple Speech ne prend pas en charge cette langue", es: "Apple Speech no admite este idioma", pt: "O reconhecimento de fala da Apple não é compatível com este idioma"))
        }
        _ = try await AssetInventory.reserve(locale: locale)
        let t = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
            try await request.downloadAndInstall()
        }
    }
    static func recognizeOnce(
        _ frames: AsyncStream<Frame>, _ settings: Settings, _ src: Source, _ emit: @escaping Emit,
        _ committed: @escaping @MainActor (Double) -> Void
    ) async throws {
        let lang = settings.language(src)
        switch settings.asr {
        case .apple:
            if lang == "auto" {
                try await automaticApple(frames, emit)
            } else {
                try await apple(frames, lang, emit)
            }
        case .qwenSmall, .qwenLarge:
            try await qwen(frames, model: settings.asr == .qwenSmall ? .small : .large, language: lang, emit: emit)
        case .soniox: try await Sockets.soniox(frames, settings, lang, emit, committed)
        case .deepgram: try await Sockets.deepgram(frames, settings, lang, emit, committed)
        case .mlx: try await MLXSpeech.run(frames, lang, emit)
        case .nemo: try await Nemo.run(frames, lang, emit)
        case .google, .groq, .whisper, .openai, .elevenlabs, .azure, .ibmWatson, .nvidiaRiva:
            var chunk = Utterance()
            func submit(_ frame: Frame) async throws {
                let text = try await batch(frame.data, settings, lang)
                if !text.clean.isEmpty { await emit(text, frame.start, true) }
                await committed(frame.end)
            }
            for await frame in frames {
                try Task.checkCancellation()
                if let piece = chunk.push(frame) { try await submit(piece) }
            }
            if let tail = chunk.flush() { try await submit(tail) }
        }
    }
    static func apple(_ frames: AsyncStream<Frame>, _ lang: String, _ emit: @escaping Emit) async throws {
        guard #available(macOS 26.0, *) else { throw appleSpeechUnavailableError() }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: lang)),
            await SpeechTranscriber.installedLocales.contains(locale)
        else { throw Failure(tr("请在设置中下载 Apple Speech 的 \(lang) 语言包", en: "Download the Apple Speech \(lang) pack in Settings", fr: "Télécharge le pack Apple Speech \(lang) dans les Réglages", es: "Descarga el paquete de Apple Speech \(lang) en Ajustes", pt: "Baixe o pacote de fala da Apple para \(lang) nos Ajustes")) }
        let t = SpeechTranscriber(locale: locale, preset: .timeIndexedProgressiveTranscription)
        guard let fmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]) else {
            throw Failure(tr("语音模型不可用", en: "Speech model unavailable", fr: "Modèle vocal indisponible", es: "Modelo de voz no disponible", pt: "Modelo de fala indisponível"))
        }
        let analyzer = SpeechAnalyzer(modules: [t])
        let (inputs, feed) = AsyncStream<AnalyzerInput>.makeStream()
        let converter = Resampler()
        try await analyzer.prepareToAnalyze(in: fmt)
        try await analyzer.start(inputSequence: inputs)
        let results = Task {
            for try await result in t.results {
                let onset =
                    result.text.runs.compactMap { $0.audioTimeRange?.start.seconds }.first
                    ?? result.range.start.seconds
                await emit(String(result.text.characters), onset.isFinite ? max(0, onset) : 0, result.isFinal)
            }
        }
        do {
            var position: Int64 = 0
            for await frame in frames {
                try Task.checkCancellation()
                let b = try converter.convert(.pcm(frame.data), to: fmt)
                guard b.frameLength > 0 else { continue }
                let time = Int64(frame.start * fmt.sampleRate)
                if time - position > Int64(fmt.sampleRate / 10) { position = time }
                feed.yield(
                    AnalyzerInput(
                        buffer: b, bufferStartTime: CMTime(value: position, timescale: Int32(fmt.sampleRate))))
                position += Int64(b.frameLength)
            }
            for tail in try converter.drain() {
                feed.yield(
                    AnalyzerInput(
                        buffer: tail, bufferStartTime: CMTime(value: position, timescale: Int32(fmt.sampleRate))))
                position += Int64(tail.frameLength)
            }
            feed.finish()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            try await results.value
        } catch { feed.finish(); results.cancel(); await analyzer.cancelAndFinishNow(); throw error }
    }
    static func googleConfig(_ lang: String) -> JSON {
        let code =
            [
                "zh": "cmn-Hans-CN", "zh-CN": "cmn-Hans-CN", "zh-Hans": "cmn-Hans-CN", "en": "en-US", "fr": "fr-FR",
                "auto": "en-US",
            ][lang] ?? lang
        var config: JSON = [
            "encoding": "LINEAR16", "sampleRateHertz": 16000, "languageCode": code,
            "enableAutomaticPunctuation": true,
        ]
        if lang == "auto" {
            config["alternativeLanguageCodes"] = ["fr-FR", "cmn-Hans-CN"]; config["model"] = "default"
        }
        return config
    }
    static func azureLocale(_ lang: String) -> String {
        switch lang {
        case "zh", "zh-Hans", "zh-Hans-CN": return "zh-CN"
        case "zh-Hant", "zh-TW": return "zh-TW"
        case "en": return "en-US"
        case "fr": return "fr-FR"
        case "es": return "es-ES"
        case "ja": return "ja-JP"
        case "ko": return "ko-KR"
        case "de": return "de-DE"
        default: return lang
        }
    }
    static func ibmModel(for lang: String, override: String) -> String {
        let trimmed = override.clean
        if !trimmed.isEmpty { return trimmed }
        if lang == "auto" { return "" }
        let map = [
            "en-US": "en-US_BroadbandModel", "en-GB": "en-GB_BroadbandModel", "en": "en-US_BroadbandModel",
            "zh-CN": "zh-CN_BroadbandModel", "zh-Hans": "zh-CN_BroadbandModel", "zh": "zh-CN_BroadbandModel",
            "fr-FR": "fr-FR_BroadbandModel", "fr": "fr-FR_BroadbandModel",
            "es-ES": "es-ES_BroadbandModel", "es": "es-ES_BroadbandModel",
            "ja-JP": "ja-JP_BroadbandModel", "ja": "ja-JP_BroadbandModel",
            "de-DE": "de-DE_BroadbandModel", "de": "de-DE_BroadbandModel",
            "ko-KR": "ko-KR_BroadbandModel", "ko": "ko-KR_BroadbandModel",
        ]
        return map[lang] ?? map[lang.baseLanguage] ?? ""
    }
    static func multipartWAV(
        _ pcm: Data, fields: [(String, String)], fileField: String = "file", boundary: String = UUID().uuidString
    ) -> (data: Data, contentType: String) {
        var data = Data()
        for (k, v) in fields {
            data.add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n")
        }
        data.add(
            "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(fileField)\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\n"
        )
        data.append(.wavHeader(pcm.count)); data.append(pcm); data.add("\r\n--\(boundary)--\r\n")
        return (data, "multipart/form-data; boundary=" + boundary)
    }
    /// Only NVIDIA's own address gets the key. A server the user runs needs none, and any program can answer on a
    /// local port.
    static func rivaHeaders(_ address: String, key: String) -> [String: String] {
        guard !key.isEmpty, let url = URL(string: address), url.scheme?.lowercased() == "https",
            let host = url.host(percentEncoded: true), !host.contains("%"),
            host.lowercased().hasSuffix(".nvidia.com")
        else { return [:] }
        return ["Authorization": "Bearer " + key]
    }
    static func batch(_ pcm: Data, _ s: Settings, _ lang: String) async throws -> String {
        switch s.asr {
        case .google:
            let config = googleConfig(lang)
            let result = try await GoogleAuth.shared.request(
                tr("转录", en: "Transcription", fr: "Transcription", es: "Transcripción", pt: "Transcrição", in: s.resolvedLanguage), s.primaryAccount,
                "https://speech.googleapis.com/" + (lang == "auto" ? "v1p1beta1" : "v1") + "/speech:recognize",
                ["config": config, "audio": ["content": pcm.base64EncodedString()]], timeout: 10)
            return (result["results"] as? [JSON] ?? []).compactMap {
                (($0["alternatives"] as? [JSON])?.first)?["transcript"] as? String
            }.joined(separator: " ")

        case .openai:
            let model = s.openaiSTTModel.clean.isEmpty ? "gpt-4o-mini-transcribe" : s.openaiSTTModel.clean
            var fields = [("model", model), ("response_format", "json")]
            if lang != "auto" { fields.append(("language", lang.baseLanguage)) }
            let body = multipartWAV(pcm, fields: fields)
            let result = try await HTTP.send(
                HTTP.request(
                    "https://api.openai.com/v1/audio/transcriptions", headers: try Models.headers(.openai),
                    body: body.data, content: body.contentType, timeout: 16))
            guard let text = result["text"] as? String else {
                throw Failure(tr("OpenAI 转录响应缺少 text", en: "OpenAI transcription response missing text", fr: "Champ text absent de la réponse OpenAI", es: "Falta el campo text en la respuesta de OpenAI", pt: "A resposta de transcrição da OpenAI não contém texto", in: s.resolvedLanguage))
            }
            return text

        case .elevenlabs:
            let key = try Vault.require("ElevenLabs")
            let model = s.elevenlabsModel.clean.isEmpty ? "scribe_v2" : s.elevenlabsModel.clean
            var fields = [("model_id", model)]
            if lang != "auto" { fields.append(("language_code", lang.baseLanguage)) }
            let body = multipartWAV(pcm, fields: fields)
            let result = try await HTTP.send(
                HTTP.request(
                    "https://api.elevenlabs.io/v1/speech-to-text", headers: ["xi-api-key": key],
                    body: body.data, content: body.contentType, timeout: 16))
            guard let text = result["text"] as? String else {
                throw Failure(tr("ElevenLabs 转录响应缺少 text", en: "ElevenLabs transcription response missing text", fr: "Champ text absent de la réponse ElevenLabs", es: "Falta el campo text en la respuesta de ElevenLabs", pt: "A resposta de transcrição da ElevenLabs não contém texto", in: s.resolvedLanguage))
            }
            return text

        case .azure:
            // The region is part of the host name, and that host gets the key.
            let region = s.azureSpeechRegion.clean
            guard !region.isEmpty, region.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
                throw Failure(tr("请在「设置 → 转录」填写 Azure Speech 区域（如 eastus）", en: "Set the Azure Speech region (e.g. eastus) in Settings → Speech", fr: "Renseigne la région Azure Speech (ex. eastus) dans Réglages → Dictée", es: "Configura la región de Azure Speech (p. ej. eastus) en Ajustes → Voz", pt: "Defina a região do Azure Speech (por exemplo, eastus) em Ajustes → Fala", in: s.resolvedLanguage))
            }
            let key = try Vault.require("Azure Speech")
            let def: JSON = lang == "auto" ? [:] : ["locales": [azureLocale(lang)]]
            let defJSON = String(decoding: try encoded(def), as: UTF8.self)
            let body = multipartWAV(pcm, fields: [("definition", defJSON)], fileField: "audio")
            let url = "https://\(region).api.cognitive.microsoft.com/speechtotext/transcriptions:transcribe?api-version=2025-10-15"
            let result = try await HTTP.send(
                HTTP.request(url, headers: ["Ocp-Apim-Subscription-Key": key], body: body.data, content: body.contentType, timeout: 16))
            if let combined = ((result["combinedPhrases"] as? [JSON])?.first)?["text"] as? String {
                return combined
            }
            return (result["phrases"] as? [JSON] ?? []).compactMap { $0["text"] as? String }.joined(separator: " ")

        case .ibmWatson:
            let key = try Vault.require("IBM Watson")
            let base = s.ibmWatsonURL.clean.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !base.isEmpty else {
                throw Failure(tr("请在「设置 → 转录」填写 IBM Watson 服务实例地址", en: "Set the IBM Watson service instance URL in Settings → Speech", fr: "Renseigne l'URL d'instance IBM Watson dans Réglages → Dictée", es: "Configura la URL de instancia de IBM Watson en Ajustes → Voz", pt: "Defina a URL da instância do serviço IBM Watson em Ajustes → Fala", in: s.resolvedLanguage))
            }
            let model = ibmModel(for: lang, override: s.ibmWatsonModel)
            let query = model.isEmpty ? "" : "?model=" + (model.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? model)
            let auth = "Basic " + Data(("apikey:" + key).utf8).base64EncodedString()
            var wav = Data.wavHeader(pcm.count); wav.append(pcm)
            let result = try await HTTP.send(
                HTTP.request(base + "/v1/recognize" + query, headers: ["Authorization": auth], body: wav, content: "audio/wav", timeout: 16))
            return (result["results"] as? [JSON] ?? []).compactMap {
                (($0["alternatives"] as? [JSON])?.first)?["transcript"] as? String
            }.joined(separator: " ")

        case .nvidiaRiva:
            let url = s.nvidiaRivaURL.clean.isEmpty ? "http://127.0.0.1:9000/v1/audio/transcriptions" : s.nvidiaRivaURL.clean
            var fields = [(String, String)]()
            if !s.nvidiaRivaModel.clean.isEmpty { fields.append(("model", s.nvidiaRivaModel.clean)) }
            if lang != "auto" { fields.append(("language", azureLocale(lang))) }
            let body = multipartWAV(pcm, fields: fields)
            let headers = rivaHeaders(url, key: Vault.read(Provider.nvidia.rawValue))
            let result = try await HTTP.send(
                HTTP.request(url, headers: headers, body: body.data, content: body.contentType, timeout: 16))
            if let text = result["text"] as? String { return text }
            if let transcript = result["transcript"] as? String { return transcript }
            throw Failure(tr("NVIDIA Riva 转录响应缺少 text", en: "NVIDIA Riva transcription response missing text", fr: "Champ text absent de la réponse NVIDIA Riva", es: "Falta el campo text en la respuesta de NVIDIA Riva", pt: "A resposta de transcrição do NVIDIA Riva não contém texto", in: s.resolvedLanguage))

        default:
            let groq = s.asr == .groq
            let url = groq ? "https://api.groq.com/openai/v1/audio/transcriptions" : s.whisper
            var fields = [("response_format", "json"), ("model", "whisper-large-v3-turbo")]
            if lang != "auto" || !groq { fields.append(("language", lang.baseLanguage)) }
            let body = multipartWAV(pcm, fields: fields)
            let headers = groq ? try Models.headers(.groq) : [:]
            let result = try await HTTP.send(
                HTTP.request(url, headers: headers, body: body.data, content: body.contentType, timeout: 16))
            guard let text = result["text"] as? String else {
                throw Failure(tr("转录响应缺少 text", en: "Transcription response missing text", fr: "Champ text absent de la réponse", es: "Falta el campo text en la respuesta", pt: "A resposta de transcrição não contém texto", in: s.resolvedLanguage))
            }
            return text
        }
    }
}
struct Utterance {
    private var buffer = Data(), end = 0.0, quiet = 0, speech = false
    mutating func push(_ frame: Frame) -> Frame? {
        buffer.append(frame.data); end = frame.end
        if frame.data.level > 0.002 { speech = true; quiet = 0 } else { quiet += frame.data.count }
        if !speech { buffer = Data(buffer.suffix(9600)); return nil }
        return quiet >= 16000 || buffer.count >= 128000 ? flush() : nil
    }
    mutating func flush() -> Frame? {
        defer { self = Utterance() }
        return speech ? Frame(data: buffer, end: end) : nil
    }
}
enum Nemo {
    static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Meeting Me/Models")
    static let marker = root.appendingPathComponent("nemotron.json")
    static var installed: Bool {
        guard let dir = try? Store.load(URL.self, marker) else { return false }
        return ["metadata.json", "tokenizer.json", "encoder.mlmodelc"].allSatisfy {
            FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path)
        }
    }
    static var missing: Failure {
        Failure(tr("此构建未包含 FluidAudio，请运行 scripts/enable-nemotron.sh 后重新构建。", en: "This build does not include FluidAudio. Run scripts/enable-nemotron.sh and rebuild.", fr: "Cette version n'inclut pas FluidAudio. Lance scripts/enable-nemotron.sh puis recompile.", es: "Esta compilación no incluye FluidAudio. Ejecuta scripts/enable-nemotron.sh y vuelve a compilar.", pt: "Esta versão não inclui o FluidAudio. Execute scripts/enable-nemotron.sh e compile o app novamente."))
    }
    #if canImport(FluidAudio)
        static let available = true
        typealias Engine = StreamingNemotronMultilingualAsrManager
        actor Pool {
            static let shared = Pool()
            var loading: Task<SharedNemotronMultilingualModels, Error>?
            func models() async throws -> SharedNemotronMultilingualModels {
                if let loading { return try await loading.value }
                let task = Task {
                    let dir = try Store.load(URL.self, marker)
                    return try await Engine.preloadShared(from: dir)
                }
                loading = task
                do { return try await task.value } catch { loading = nil; throw error }
            }
            func release() { loading = nil }
        }
        static func install(progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
            try Store.prepare(root)
            if !installed {
                let dir = try await Engine.downloadVariant(
                    languageCode: "auto", chunkMs: 1120, to: root,
                    progressHandler: { progress($0.fractionCompleted) })
                try Store.save(dir, to: marker)
            }
            progress(1)
        }
        static func warm() async throws {
            _ = try await Pool.shared.models()
        }
        static func release() async { await Pool.shared.release() }
        static func run(_ frames: AsyncStream<Frame>, _ lang: String, _ emit: @escaping Emit) async throws {
            let engine = Engine()
            try await engine.loadFromShared(Pool.shared.models())
            await engine.setLanguage(lang == "auto" ? nil : lang)
            var start: Double?, quiet = 0, last = ""
            for await frame in frames {
                try Task.checkCancellation()
                let voiced = frame.data.level > 0.002
                if start == nil && voiced { start = frame.start }
                guard let time = start else { continue }
                quiet = voiced ? 0 : quiet + frame.data.count
                let samples = frame.data.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
                _ = try await engine.process(samples: samples)
                if quiet >= 25600 || frame.end - time >= 25 {
                    await emit(try await engine.finish(), time, true)
                    await engine.reset(); await engine.setLanguage(lang == "auto" ? nil : lang)
                    start = nil; last = ""
                } else {
                    let text = await engine.getPartialTranscript()
                    if text != last { await emit(text, time, false); last = text }
                }
            }
            if let start { await emit(try await engine.finish(), start, true) }
        }
    #else
        static let available = false
        static func install(progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
            throw missing
        }
        static func warm() async throws { throw missing }
        static func run(_ frames: AsyncStream<Frame>, _ lang: String, _ emit: @escaping Emit) async throws {
            throw missing
        }
        static func release() async {}
    #endif
}
