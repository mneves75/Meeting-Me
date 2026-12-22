import Foundation
import Security

typealias JSON = [String: Any]
func object(_ data: Data) throws -> JSON {
    guard let json = try JSONSerialization.jsonObject(with: data) as? JSON else { throw Failure(tr("服务返回了无法识别的数据", en: "Service returned unrecognized data", fr: "Le service a renvoyé des données non reconnues", es: "El servicio devolvió datos no reconocidos", pt: "O serviço retornou dados desconhecidos")) }
    return json
}
func encoded(_ value: Any) throws -> Data { try JSONSerialization.data(withJSONObject: value) }
func nonempty(_ text: String?) throws -> String {
    guard let text, !text.clean.isEmpty else { throw Failure(tr("服务未返回有效内容", en: "Service returned empty content", fr: "Le service a renvoyé une réponse vide", es: "El servicio no devolvió contenido válido", pt: "O serviço retornou conteúdo vazio")) }
    return text.clean
}
extension Data {
    mutating func add(_ text: String) { append(contentsOf: text.utf8) }
    var url64: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
enum HTTP {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForResource = 120
        c.urlCache = nil
        return URLSession(configuration: c)
    }()
    static func request(
        _ path: String, headers: [String: String] = [:], body: Data? = nil, content: String = "application/json",
        timeout: Double = 8
    ) throws -> URLRequest {
        guard let url = URL(string: path), ["http", "https", "wss"].contains(url.scheme ?? ""), url.host != nil
        else { throw Failure(tr("服务地址无效", en: "Invalid service URL", fr: "URL de service invalide", es: "URL de servicio no válida", pt: "URL de serviço inválida")) }
        var r = URLRequest(url: url, timeoutInterval: timeout)
        r.httpMethod = body == nil ? "GET" : "POST"
        r.httpBody = body
        if body != nil { r.setValue(content, forHTTPHeaderField: "Content-Type") }
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        return r
    }
    static func send(_ request: URLRequest) async throws -> JSON {
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let json = try? object(data)
            let message = (json?["error"] as? JSON)?["message"] as? String ?? json?["message"] as? String ?? ""
            throw Failure("HTTP \(status) \(message.prefix(180))")
        }
        return try object(data)
    }
    static func json(_ url: String, _ body: JSON? = nil, headers: [String: String] = [:], timeout: Double = 8)
        async throws -> JSON
    {
        try await send(request(url, headers: headers, body: try body.map(encoded), timeout: timeout))
    }
}
actor GoogleAuth {
    static let shared = GoogleAuth()
    static let account = "Google 服务账号"
    static let slots = [account, account + " 2"]
    private var cached = [Int: (String, Date, String)]()
    private var preferred = [String: Int]()
    static func order(_ primary: Int) -> [Int] { [primary == 1 ? 1 : 0, primary == 1 ? 0 : 1] }
    static func installed(_ primary: Int) -> [Int] { order(primary).filter { !Vault.read(slots[$0]).isEmpty } }
    static func project(_ slot: Int) throws -> String {
        let raw = try Vault.require(slots[slot])
        return try nonempty(try object(Data(raw.utf8))["project_id"] as? String)
    }
    func reset() { preferred.removeAll(); cached.removeAll() }
    func request(_ service: String, _ primary: Int, _ url: String, _ body: JSON, timeout: Double) async throws
        -> JSON
    {
        let ids = Self.installed(primary)
        if ids.isEmpty {
            return try await HTTP.json(
                url, body, headers: ["X-Goog-Api-Key": Vault.require("Google Cloud")], timeout: timeout)
        }
        let ordered = Self.order(preferred[service] ?? primary).filter { ids.contains($0) }
        var reasons = [String]()
        for (index, id) in ordered.enumerated() {
            try Task.checkCancellation()
            if index > 0 {
                await reportSwitch(
                    service + tr("切换到 Google 账号 ", en: " switched to Google account ", fr: " basculé sur le compte Google ", es: " cambiado a la cuenta de Google ", pt: " mudou para a conta do Google ", in: L10n.current) + String(id + 1))
            }
            do {
                let result = try await HTTP.json(url, body, headers: headers(id), timeout: timeout)
                preferred[service] = id
                return result
            } catch {
                reasons.append(tr("账号 ", en: "Account ", fr: "Compte ", es: "Cuenta ", pt: "Conta ") + String(id + 1) + " · " + error.localizedDescription)
            }
        }
        throw Failure(reasons.joined(separator: " / "))
    }
    func headers(_ slot: Int) async throws -> [String: String] {
        let raw = try Vault.require(Self.slots[slot])
        if let (token, expiry, identity) = cached[slot], expiry > Date(), identity == raw {
            return ["Authorization": "Bearer " + token]
        }
        let account = try object(Data(raw.utf8))
        guard let email = account["client_email"] as? String, let pem = account["private_key"] as? String,
            let der = Data(base64Encoded: pem.split(separator: "\n").filter { !$0.hasPrefix("-") }.joined())
        else { throw Failure(tr("Google 服务账号格式错误", en: "Invalid Google service account format", fr: "Format de compte de service Google invalide", es: "Formato de cuenta de servicio de Google no válido", pt: "Formato inválido da conta de serviço do Google")) }
        // Service accounts use PKCS#8. Security accepts the inner RSA PKCS#1 key.
        var reader = DER(data: der)
        var sequence = DER(data: try reader.read(0x30))
        _ = try sequence.read(2)
        _ = try sequence.read(0x30)
        let keyBytes = try sequence.read(4)
        let attrs =
            [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary
        guard let key = SecKeyCreateWithData(keyBytes as CFData, attrs, nil) else {
            throw Failure(tr("Google 服务账号私钥无效", en: "Invalid Google service account private key", fr: "Clé privée du compte de service Google invalide", es: "Clave privada de la cuenta de servicio de Google no válida", pt: "Chave privada inválida da conta de serviço do Google"))
        }
        let now = Int(Date().timeIntervalSince1970)
        let url = "https://oauth2.googleapis.com/token"
        let claims: JSON = [
            "iss": email, "aud": url, "scope": "https://www.googleapis.com/auth/cloud-platform", "iat": now,
            "exp": now + 3600,
        ]
        let input = try encoded(["alg": "RS256", "typ": "JWT"]).url64 + "." + encoded(claims).url64
        guard
            let sig = SecKeyCreateSignature(
                key, .rsaSignatureMessagePKCS1v15SHA256, Data(input.utf8) as CFData, nil) as Data?
        else { throw Failure(tr("服务账号签名失败", en: "Failed to sign service account token", fr: "Échec de signature du compte de service", es: "Error al firmar la cuenta de servicio", pt: "Falha ao assinar o token da conta de serviço")) }
        let body =
            "grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=" + input + "." + sig.url64
        let result = try await HTTP.send(
            HTTP.request(url, body: Data(body.utf8), content: "application/x-www-form-urlencoded", timeout: 5))
        let token = try nonempty(result["access_token"] as? String)
        cached[slot] = (token, Date().addingTimeInterval(3300), raw)
        return ["Authorization": "Bearer " + token]
    }
}
private struct DER {
    let data: Data
    var cursor = 0
    mutating func byte() throws -> Int {
        guard cursor < data.count else { throw Failure(tr("私钥不完整", en: "Incomplete private key", fr: "Clé privée incomplète", es: "Clave privada incompleta", pt: "Chave privada incompleta")) }
        defer { cursor += 1 }
        return Int(data[cursor])
    }
    mutating func read(_ tag: Int) throws -> Data {
        guard try byte() == tag else { throw Failure(tr("需要 PKCS#8 私钥", en: "PKCS#8 private key required", fr: "Clé privée PKCS#8 requise", es: "Se requiere una clave privada PKCS#8", pt: "É necessária uma chave privada PKCS#8")) }
        var n = try byte()
        if n >= 128 {
            let count = n - 128
            guard (1...4).contains(count) else { throw Failure(tr("私钥长度无效", en: "Invalid private key length", fr: "Longueur de clé privée invalide", es: "Longitud de clave privada no válida", pt: "Tamanho inválido da chave privada")) }
            n = 0
            for _ in 0..<count { n = try n * 256 + byte() }
        }
        guard n <= data.count - cursor else { throw Failure(tr("私钥不完整", en: "Incomplete private key", fr: "Clé privée incomplète", es: "Clave privada incompleta", pt: "Chave privada incompleta")) }
        defer { cursor += n }
        return data.subdata(in: cursor..<(cursor + n))
    }
}
enum Models {
    static let anthropicVersion = "2023-06-01"

    static func headers(_ p: Provider, candidate: String? = nil) throws -> [String: String] {
        if p == .gemini {
            return ["x-goog-api-key": try candidate ?? Vault.require(p.rawValue)]
        }
        if p == .anthropic {
            return [
                "x-api-key": try candidate ?? Vault.require(p.rawValue),
                "anthropic-version": anthropicVersion,
            ]
        }
        let key = try candidate ?? (p.allowsOptionalKey ? Vault.read(p.rawValue) : Vault.require(p.rawValue))
        var out = [String: String]()
        if !key.isEmpty { out["Authorization"] = "Bearer " + key }
        if p == .openrouter { out["X-Title"] = "Meeting Me" }
        return out
    }
    static func list(_ p: Provider, _ settings: Settings, candidate: String? = nil) async throws -> [String] {
        if p == .codexAppServer {
            return try await CLIRuntimeManager.shared.codex.listModels(settings: settings).map(\.id)
        }
        if p == .piCLI {
            return try await CLIRuntimeManager.shared.pi.listModels(settings: settings).map(\.id)
        }
        let base = p.base(settings).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let suffix: String
        switch p {
        case .gemini: suffix = "/models?pageSize=1000"
        case .anthropic: suffix = "/models?limit=100"
        default: suffix = "/models"
        }
        let result = try await HTTP.json(base + suffix, headers: headers(p, candidate: candidate))
        if p == .gemini {
            return (result["models"] as? [JSON] ?? []).filter {
                ($0["supportedGenerationMethods"] as? [String])?.contains("generateContent") == true
            }.compactMap { ($0["name"] as? String)?.replacingOccurrences(of: "models/", with: "") }.sorted()
        }
        if let rows = result["data"] as? [JSON] {
            return rows.compactMap { $0["id"] as? String }.sorted()
        }
        return (result["models"] as? [JSON] ?? []).compactMap {
            ($0["id"] as? String) ?? ($0["name"] as? String)
        }.sorted()
    }
    static func endpointPath(_ p: Provider, model: String, webSearch: Bool) -> String {
        switch p {
        case .gemini: return "/models/" + model + ":generateContent"
        case .anthropic: return "/messages"
        case .openai where webSearch: return "/responses"
        default: return "/chat/completions"
        }
    }
    static func requestBody(_ route: ModelRoute, _ prompt: Prompt, _ jpeg: Data?, webSearch: Bool = false) -> JSON {
        requestBody(route, prompt, images: jpeg.map { [$0] } ?? [], webSearch: webSearch)
    }
    static func requestBody(
        _ route: ModelRoute, _ prompt: Prompt, images: [Data], webSearch: Bool = false
    ) -> JSON {
        let p = route.provider
        let model = route.model.clean
        if p == .gemini {
            var body: JSON = [
                "systemInstruction": ["parts": [["text": prompt.system]]],
                "contents": prompt.gemini(images: images),
            ]
            if webSearch {
                body["tools"] = [["google_search": JSON()]]
            }
            return body
        }
        if p == .anthropic {
            var body: JSON = [
                "model": model,
                "max_tokens": 8192,
                "system": prompt.system,
                "messages": prompt.anthropic(images: images),
            ]
            if webSearch {
                body["tools"] = [
                    [
                        "type": "web_search_20250305",
                        "name": "web_search",
                        "max_uses": 5,
                    ]
                ]
            }
            return body
        }
        if p == .openai && webSearch {
            return [
                "model": model,
                "instructions": prompt.system,
                "input": prompt.openAIResponses(images: images),
                "tools": [["type": "web_search"]],
            ]
        }
        var body: JSON = ["model": model, "messages": prompt.openAI(images: images)]
        if p == .deepseek && webSearch {
            // Never `deepseek_read_url`: a link in the prompt may come from a hostile slide.
            body["tools"] = [["type": "deepseek_web_search"]]
        } else if p == .openrouter && webSearch {
            body["plugins"] = [["id": "web"]]
        }
        return body
    }
    static func extractResponse(_ p: Provider, _ result: JSON, webSearch: Bool) throws -> String {
        if p == .gemini {
            let choice = (result["candidates"] as? [JSON])?.first
            let partsOut = (choice?["content"] as? JSON)?["parts"] as? [JSON]
            return try nonempty(
                partsOut?.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined())
        }
        if p == .anthropic {
            let blocks = result["content"] as? [JSON]
            let text = blocks?
                .filter { $0["type"] as? String == "text" }
                .compactMap { $0["text"] as? String }
                .joined()
            return try nonempty(text)
        }
        if p == .openai && webSearch {
            if let direct = result["output_text"] as? String, !direct.clean.isEmpty {
                return direct.clean
            }
            let outputs = result["output"] as? [JSON] ?? []
            var chunks = [String]()
            for item in outputs where item["type"] as? String == "message" {
                for block in item["content"] as? [JSON] ?? [] where block["type"] as? String == "output_text" {
                    if let text = block["text"] as? String { chunks.append(text) }
                }
            }
            return try nonempty(chunks.joined())
        }
        let first = (result["choices"] as? [JSON])?.first
        let msg = first?["message"] as? JSON
        if let text = msg?["content"] as? String {
            return try nonempty(text)
        }
        if let blocks = msg?["content"] as? [JSON] {
            let text = blocks.compactMap { $0["text"] as? String }.joined()
            return try nonempty(text)
        }
        return try nonempty(nil)
    }
    static func run(
        _ route: ModelRoute, _ settings: Settings, _ prompt: Prompt, _ jpeg: Data?,
        webSearch: Bool = false,
        options: InferenceRequestOptions = .init(),
        onSources: (@MainActor ([ResearchSource]) -> Void)? = nil,
        onDelta: (@MainActor (String) -> Void)? = nil
    ) async throws -> String {
        try await run(
            route, settings, prompt, images: jpeg.map { [$0] } ?? [], webSearch: webSearch, options: options,
            onSources: onSources, onDelta: onDelta)
    }
    static func run(
        _ route: ModelRoute, _ settings: Settings, _ prompt: Prompt, images: [Data],
        webSearch: Bool = false,
        options: InferenceRequestOptions = .init(),
        onSources: (@MainActor ([ResearchSource]) -> Void)? = nil,
        onDelta: (@MainActor (String) -> Void)? = nil
    ) async throws -> String {
        let p = route.provider
        if p == .codexAppServer {
            return try await CLIRuntimeManager.shared.codex.runTurn(
                model: route.model.clean,
                settings: settings,
                prompt: prompt,
                images: images,
                options: options,
                onDelta: onDelta
            )
        }
        if p == .piCLI {
            return try await CLIRuntimeManager.shared.pi.runTurn(
                compositeModel: route.model.clean,
                settings: settings,
                prompt: prompt,
                images: images,
                options: options,
                onDelta: onDelta
            )
        }
        let result = try await HTTP.send(
            request(route, settings, prompt, images: images, webSearch: webSearch))
        let text = try extractResponse(p, result, webSearch: webSearch)
        if webSearch { await onSources?(ResearchEvidence.sources(p, result)) }
        if let onDelta {
            await onDelta(text)
        }
        return text
    }
    private static func request(
        _ route: ModelRoute, _ settings: Settings, _ prompt: Prompt, images: [Data] = [], webSearch: Bool,
        key: String? = nil
    ) throws -> URLRequest {
        let p = route.provider
        let base = p.base(settings).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return try HTTP.request(
            base + endpointPath(p, model: route.model.clean, webSearch: webSearch),
            headers: headers(p, candidate: key),
            body: encoded(requestBody(route, prompt, images: images, webSearch: webSearch)),
            timeout: webSearch ? 60 : 35)
    }
    /// One query to one provider. Unlike `answer`, it never carries meeting content and never fails over.
    static func research(
        _ route: ModelRoute, _ settings: Settings, query: String, key: String? = nil,
        send: (URLRequest) async throws -> JSON = { try await HTTP.send($0) }
    ) async throws -> ResearchEvidence {
        let prompt = ResearchPrompt.build(query: query, settings: settings)
        return ResearchEvidence(
            route.provider,
            try await send(request(route, settings, prompt, webSearch: true, key: key)))
    }
    static func answer(
        _ settings: Settings, _ prompt: Prompt, _ jpeg: Data?, webSearch: Bool = false,
        options: InferenceRequestOptions = .init(),
        call: ((ModelRoute, Settings, Prompt, Data?) async throws -> String)? = nil,
        onSources: (@MainActor ([ResearchSource]) -> Void)? = nil,
        onDelta: (@MainActor (String) -> Void)? = nil,
        onReset: (@MainActor () -> Void)? = nil,
        progress: @escaping @MainActor (String) -> Void
    ) async throws -> (String, String) {
        let l = settings.resolvedLanguage
        var errors = [String]()
        for r in settings.routes where r.enabled && !r.model.clean.isEmpty {
            try Task.checkCancellation()
            if !errors.isEmpty {
                await onReset?()
            }
            let name = r.provider.title(in: l) + " · " + r.model
            await progress(
                (errors.isEmpty
                    ? (webSearch
                        ? tr("正在联网搜索 ", en: "Searching web via ", fr: "Recherche web via ", es: "Buscando en la web con ", pt: "Pesquisando na web via ", in: l)
                        : tr("正在请求 ", en: "Requesting ", fr: "Requête vers ", es: "Consultando ", pt: "Consultando ", in: l))
                    : tr("上一个模型失败，切换到 ", en: "Previous model failed, switching to ", fr: "Modèle précédent en échec, bascule vers ", es: "El modelo anterior falló, cambiando a ", pt: "Modelo anterior falhou, alternando para ", in: l))
                    + name)
            do {
                let text: String
                if let call {
                    text = try await call(r, settings, prompt, jpeg)
                    if let onDelta {
                        await onDelta(text)
                    }
                } else {
                    text = try await run(
                        r, settings, prompt, jpeg,
                        webSearch: webSearch,
                        options: options,
                        onSources: onSources,
                        onDelta: onDelta
                    )
                }
                try Task.checkCancellation()
                return (text, name)
            } catch is CancellationError {
                throw CancellationError()
            } catch let urlError as URLError where urlError.code == .cancelled {
                throw CancellationError()
            } catch {
                if Task.isCancelled {
                    throw CancellationError()
                }
                errors.append(name + "  " + error.localizedDescription)
            }
        }
        throw Failure(
            errors.isEmpty
                ? (webSearch
                    ? tr("没有配置可以联网的模型。请在「设置 → 回答模型」中启用 DeepSeek、Gemini、OpenAI、Anthropic 或 OpenRouter 模型。", en: "No web-search model configured. Enable a DeepSeek, Gemini, OpenAI, Anthropic, or OpenRouter model in Settings → Models.", fr: "Aucun modèle compatible recherche web configuré. Active un modèle DeepSeek, Gemini, OpenAI, Anthropic ou OpenRouter dans Réglages → Modèles.", es: "No hay ningún modelo con búsqueda web configurado. Activa un modelo de DeepSeek, Gemini, OpenAI, Anthropic u OpenRouter en Ajustes → Modelos.", pt: "Nenhum modelo com pesquisa na web configurado. Ative DeepSeek, Gemini, OpenAI, Anthropic ou OpenRouter em Ajustes → Modelos.", in: l)
                    : tr("请在设置的「回答模型」中选择并启用模型。", en: "Please select and enable a model in Settings → Models.", fr: "Sélectionne et active un modèle dans Réglages → Modèles.", es: "Selecciona y activa un modelo en Ajustes → Modelos.", pt: "Selecione e ative um modelo em Ajustes → Modelos.", in: l))
                : errors.joined(separator: "\n"))
    }
}

// Service changes stay inside the app. Never post meeting information to macOS notifications.
@MainActor func reportSwitch(_ text: String) {
    NotificationCenter.default.post(name: .routeChanged, object: text)
}
extension Notification.Name { static let routeChanged = Notification.Name("MeetingMe.routeChanged") }
