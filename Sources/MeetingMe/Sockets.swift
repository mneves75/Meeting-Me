import Foundation

extension URLSessionWebSocketTask {
    func post(_ json: JSON) async throws {
        try await send(.string(String(decoding: try encoded(json), as: UTF8.self)))
    }
    func nextJSON() async throws -> JSON {
        let data: Data
        switch try await receive() {
        case .data(let d): data = d
        case .string(let s): data = Data(s.utf8)
        @unknown default: throw Failure(tr("未知的实时消息类型", en: "Unknown realtime message type", fr: "Type de message temps réel inconnu", es: "Tipo de mensaje en tiempo real desconocido", pt: "Tipo desconhecido de mensagem em tempo real"))
        }
        let json = try object(data)
        if json["error"] != nil || json["error_code"] != nil {
            throw Failure(
                json["error_message"] as? String ?? (json["error"] as? JSON)?["message"] as? String
                    ?? tr("实时服务返回错误", en: "Realtime service returned an error", fr: "Le service temps réel a renvoyé une erreur", es: "El servicio en tiempo real devolvió un error", pt: "O serviço em tempo real retornou um erro"))
        }
        return json
    }
}
struct SonioxText {
    var stable = "", start: Double?
    private var tokenEnd = 0.0
    private(set) var committedEnd = 0.0
    mutating func receive(_ tokens: [JSON], finished: Bool) -> [(String, Double, Bool)] {
        var changes = [(String, Double, Bool)](), preview = ""
        func commit() {
            if !stable.clean.isEmpty { changes.append((stable, start ?? 0, true)) }
            committedEnd = max(committedEnd, tokenEnd)
            stable = ""; preview = ""; start = nil
        }
        for token in tokens {
            let word = token["text"] as? String ?? ""
            if word == "<end>" || word == "<fin>" { commit(); continue }
            if start == nil { start = ((token["start_ms"] as? NSNumber)?.doubleValue ?? 0) / 1000 }
            if token["is_final"] as? Bool == true {
                tokenEnd = ((token["end_ms"] as? NSNumber)?.doubleValue ?? tokenEnd * 1000) / 1000
                stable += word
                if stable.count > 180 || ".!?。！？".contains(where: word.hasSuffixCharacter) { commit() }
            } else {
                preview += word
            }
        }
        if finished {
            stable += preview; commit()
        } else if !(stable + preview).clean.isEmpty {
            changes.append((stable + preview, start ?? 0, false))
        }
        return changes
    }
}
struct DeepgramText {
    var stable = "", start: Double?
    private(set) var committedEnd = 0.0

    private static func join(_ lhs: String, _ rhs: String) -> String {
        let a = lhs.clean, b = rhs.clean
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        if let last = a.last, let first = b.first,
            (last.isASCII && last.isLetter || last.isNumber || ",.;:!?".contains(last)),
            (first.isASCII && first.isLetter || first.isNumber)
        {
            return a + " " + b
        }
        return a + b
    }

    mutating func receive(_ packet: JSON, finished: Bool) -> [(String, Double, Bool)] {
        var changes = [(String, Double, Bool)]()
        func commit() {
            if !stable.clean.isEmpty { changes.append((stable.clean, start ?? 0, true)) }
            stable = ""; start = nil
        }
        if finished {
            commit()
            return changes
        }
        guard packet["type"] as? String == "Results" else { return changes }
        let transcript = (((packet["channel"] as? JSON)?["alternatives"] as? [JSON])?.first)?["transcript"] as? String ?? ""
        let trimmed = transcript.clean
        let segStart = (packet["start"] as? NSNumber)?.doubleValue ?? 0
        let duration = (packet["duration"] as? NSNumber)?.doubleValue ?? 0
        let isFinal = packet["is_final"] as? Bool == true
        let speechFinal = packet["speech_final"] as? Bool == true

        if !trimmed.isEmpty && start == nil { start = segStart }
        if isFinal {
            if duration > 0 { committedEnd = max(committedEnd, segStart + duration) }
            if !trimmed.isEmpty { stable = Self.join(stable, trimmed) }
            if speechFinal || stable.count > 180 || ".!?。！？".contains(where: stable.hasSuffixCharacter) {
                commit()
            } else if !stable.isEmpty {
                changes.append((stable, start ?? segStart, false))
            }
        } else if !trimmed.isEmpty {
            let preview = Self.join(stable, trimmed)
            changes.append((preview, start ?? segStart, false))
        }
        return changes
    }
}
private extension String { func hasSuffixCharacter(_ c: Character) -> Bool { clean.last == c } }
enum Sockets {
    static func deepgramURL(_ s: Settings, _ lang: String) -> String {
        var c = URLComponents(string: "wss://api.deepgram.com/v1/listen")!
        let model = s.deepgramModel.clean.isEmpty ? "nova-3" : s.deepgramModel.clean
        c.queryItems = [
            URLQueryItem(name: "model", value: model),
            URLQueryItem(name: "encoding", value: "linear16"),
            URLQueryItem(name: "sample_rate", value: "16000"),
            URLQueryItem(name: "channels", value: "1"),
            URLQueryItem(name: "interim_results", value: "true"),
            URLQueryItem(name: "smart_format", value: "true"),
            URLQueryItem(name: "punctuate", value: "true"),
            URLQueryItem(name: "endpointing", value: "300"),
            URLQueryItem(name: "language", value: lang == "auto" ? "multi" : lang),
        ]
        return c.url!.absoluteString
    }
    static func deepgram(
        _ frames: AsyncStream<Frame>, _ s: Settings, _ lang: String, _ emit: @escaping Emit,
        _ committed: @escaping @MainActor (Double) -> Void
    ) async throws {
        let key = try Vault.require("Deepgram")
        let req = try HTTP.request(deepgramURL(s, lang), headers: ["Authorization": "Token " + key], timeout: 8)
        let socket = HTTP.session.webSocketTask(with: req)
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        let sender = Task {
            do {
                for await frame in frames { try await socket.send(.data(frame.data)) }
                try await socket.post(["type": "CloseStream"])
                try await Task.sleep(for: .seconds(3))
                socket.cancel(with: .normalClosure, reason: nil)
            } catch { socket.cancel() }
        }
        defer { sender.cancel() }
        var parser = DeepgramText()
        try await withTaskCancellationHandler {
            while !Task.isCancelled {
                let packet: JSON
                do { packet = try await socket.nextJSON() } catch {
                    if socket.closeCode == .normalClosure {
                        for (text, time, final) in parser.receive([:], finished: true) {
                            await emit(text, time, final)
                        }
                        return
                    }
                    throw error
                }
                if packet["type"] as? String == "Error" {
                    let msg = packet["description"] as? String ?? packet["message"] as? String ?? "Deepgram error"
                    throw Failure(msg)
                }
                for (text, time, final) in parser.receive(packet, finished: false) {
                    await emit(text, time, final)
                }
                await committed(parser.committedEnd)
            }
        } onCancel: {
            socket.cancel()
        }
    }
    static func soniox(
        _ frames: AsyncStream<Frame>, _ s: Settings, _ lang: String, _ emit: @escaping Emit,
        _ committed: @escaping @MainActor (Double) -> Void
    )
        async throws
    {
        let socket = HTTP.session.webSocketTask(with: URL(string: "wss://stt-rt.soniox.com/transcribe-websocket")!)
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        var config: JSON = [
            "api_key": try Vault.require("Soniox"), "model": s.sonioxModel, "audio_format": "pcm_s16le",
            "sample_rate": 16000, "num_channels": 1, "enable_language_identification": true,
            "enable_endpoint_detection": true,
        ]
        if lang != "auto" { config["language_hints"] = [lang.baseLanguage] }
        try await socket.post(config)
        let sender = Task {
            do {
                for await frame in frames { try await socket.send(.data(frame.data)) }
                try await socket.send(.string(""))
                try await Task.sleep(for: .seconds(4))
                socket.cancel(with: .normalClosure, reason: nil)
            } catch { socket.cancel() }
        }
        defer { sender.cancel() }
        var parser = SonioxText()
        try await withTaskCancellationHandler {
            while !Task.isCancelled {
                let packet: JSON
                do { packet = try await socket.nextJSON() } catch {
                    if socket.closeCode == .normalClosure {
                        for (text, time, final) in parser.receive([], finished: true) {
                            await emit(text, time, final)
                        }
                        return
                    }
                    throw error
                }
                let done = packet["finished"] as? Bool == true
                for (text, time, final) in parser.receive(packet["tokens"] as? [JSON] ?? [], finished: done) {
                    await emit(text, time, final)
                }
                await committed(parser.committedEnd)
                if done { return }
            }
        } onCancel: {
            socket.cancel()
        }
    }
    static func live(
        _ frames: AsyncStream<Frame>, _ s: Settings, _ slot: Int, _ ready: @escaping @MainActor () -> Void,
        _ emit: @escaping Emit
    ) async throws {
        let url =
            "wss://aiplatform.googleapis.com/ws/google.cloud.aiplatform.v1beta1.LlmBidiService/BidiGenerateContent"
        let project = try GoogleAuth.project(slot)
        let request = try await HTTP.request(url, headers: GoogleAuth.shared.headers(slot), timeout: 6)
        try Task.checkCancellation()
        let socket = HTTP.session.webSocketTask(with: request)
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        let config: JSON = [
            "responseModalities": ["AUDIO"],
            "translationConfig": ["targetLanguageCode": s.target, "echoTargetLanguage": true] as JSON,
        ]
        let setup: JSON = [
            "model": "projects/\(project)/locations/global/publishers/google/models/\(s.liveModel)",
            "generationConfig": config, "outputAudioTranscription": JSON(),
        ]
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await socket.post(["setup": setup])
            guard try await socket.nextJSON()["setupComplete"] != nil else { throw Failure(tr("Google Live 初始化失败", en: "Google Live setup failed", fr: "Échec de l'initialisation Google Live", es: "Error al iniciar Google Live", pt: "Falha ao configurar o Google Live", in: s.resolvedLanguage)) }
        } onCancel: {
            socket.cancel()
        }
        try Task.checkCancellation()
        await ready()
        let sender = Task {
            do {
                for await frame in frames {
                    try await socket.post([
                        "realtimeInput": [
                            "audio": ["mimeType": "audio/pcm;rate=16000", "data": frame.data.base64EncodedString()]
                        ]
                    ])
                }
                try Task.checkCancellation()
                try await socket.post(["realtimeInput": ["audioStreamEnd": true]])
                try await Task.sleep(for: .seconds(2))
                socket.cancel(with: .normalClosure, reason: nil)
            } catch { socket.cancel() }
        }
        defer { sender.cancel() }
        var line = ""
        try await withTaskCancellationHandler {
            while !Task.isCancelled {
                let message = try await socket.nextJSON()
                if message["goAway"] != nil { throw Failure(tr("Google Live 会话到期", en: "Google Live session expired", fr: "Session Google Live expirée", es: "Sesión de Google Live expirada", pt: "A sessão do Google Live expirou", in: s.resolvedLanguage)) }
                guard let content = message["serverContent"] as? JSON else { continue }
                let output = content["outputTranscription"] as? JSON
                let delta = output?["text"] as? String ?? ""
                line += delta
                let done =
                    content["turnComplete"] as? Bool == true || output?["finished"] as? Bool == true
                    || line.count > 240
                if !line.clean.isEmpty && (done || !delta.isEmpty) { await emit(line, 0, done) }
                if done { line = "" }
            }
        } onCancel: {
            socket.cancel()
        }
    }
}
