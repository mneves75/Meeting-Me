import AppKit
import PDFKit
import Security

enum Store {
    /// Unit tests build live sessions. Not DEBUG-only: optimized test builds must not reach the user's meetings or
    /// screen either.
    static let underTest = NSClassFromString("XCTestCase") != nil
    static let root: URL = {
        #if DEBUG
            if AudioCheck.enabled { return AudioCheck.scratch }
            if let dir = ProcessInfo.processInfo.environment["MEETING_ME_PREVIEW"] {
                return URL(fileURLWithPath: dir).appendingPathComponent("sandbox")
            }
        #endif
        if underTest {
            atexit { try? FileManager.default.removeItem(at: Store.root) }
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("meeting-me-tests-\(getpid())", isDirectory: true)
        }
        return URL.documentsDirectory.appendingPathComponent("Meeting Me", isDirectory: true)
    }()
    static func prepare(_ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    static func save<T: Encodable>(_ value: T, to url: URL) throws {
        try prepare(url.deletingLastPathComponent())
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
    static func load<T: Decodable>(_ type: T.Type, _ url: URL) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }
    static var settingsDirectory: URL { root.appendingPathComponent("Settings", isDirectory: true) }
    static var meetingsDirectory: URL { root.appendingPathComponent("Meetings", isDirectory: true) }
    static var embeddingDirectory: URL { root.appendingPathComponent("Embedding", isDirectory: true) }
    static var preferences: URL { settingsDirectory.appendingPathComponent("settings.json") }
    static var draft: URL { settingsDirectory.appendingPathComponent("draft.json") }
    static func settings(unreadable: (String) -> Void = { _ in }) throws -> Settings {
        var decoded = try Settings.decode(Data(contentsOf: preferences), unreadable: unreadable)
        decoded.normalizeForPlatform()
        if decoded.asr.isOnlineService && !decoded.enabledOnlineASR.contains(decoded.asr) {
            decoded.enabledOnlineASR.append(decoded.asr)
        }
        return decoded
    }
    /// Loading the settings writes them again, so a file that cannot be read in full is copied first.
    static func keepUnreadableSettings() throws -> URL {
        let copy = settingsDirectory.appendingPathComponent("settings-unreadable.json")
        try Data(contentsOf: preferences).write(to: copy, options: .atomic)
        return copy
    }
    static func create(_ m: inout Meeting) throws {
        try prepare(meetingsDirectory)
        let name = Meeting.folderName(m.start)
        m.directory = name
        if FileManager.default.fileExists(atPath: m.folder.path) {
            m.directory = name + "-" + m.id.uuidString.prefix(8)
        }
        try FileManager.default.createDirectory(
            at: m.folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try save(m)
    }
    static func save(_ meeting: Meeting) throws {
        try save(meeting, to: meeting.folder.appendingPathComponent("meeting.json"))
    }
    static func meetings() throws -> [Meeting] {
        try prepare(meetingsDirectory)
        return try FileManager.default.contentsOfDirectory(at: meetingsDirectory, includingPropertiesForKeys: nil)
            .filter {
                !FileManager.default.fileExists(atPath: $0.appendingPathComponent(".removed-from-history").path)
            }
            .compactMap { folder in
                var meeting = try? load(Meeting.self, folder.appendingPathComponent("meeting.json"))
                // A copied or received file may name another folder.
                meeting?.directory = folder.lastPathComponent
                return meeting
            }.sorted {
                $0.start > $1.start
            }
    }
    static func removeMeeting(_ meeting: Meeting, trashFiles: Bool) throws {
        let folder = meeting.folder.standardizedFileURL
        let manager = FileManager.default
        guard folder.deletingLastPathComponent().path == meetingsDirectory.standardizedFileURL.path,
            try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
            try load(Meeting.self, folder.appendingPathComponent("meeting.json")).id == meeting.id
        else { throw Failure(tr("会议目录与记录不匹配，已取消删除。", en: "Meeting folder does not match record; deletion cancelled.", fr: "Le dossier ne correspond pas à la réunion ; suppression annulée.", es: "La carpeta no coincide con el registro; eliminación cancelada.", pt: "A pasta da reunião não corresponde ao registro. Exclusão cancelada.")) }
        if trashFiles {
            try manager.trashItem(at: folder, resultingItemURL: nil)
        } else {
            try Data().write(to: folder.appendingPathComponent(".removed-from-history"), options: .atomic)
        }
    }
    static func append<T: Encodable>(_ value: T, _ name: String, _ meeting: Meeting) throws {
        let url = meeting.folder.appendingPathComponent(name + ".jsonl")
        var data = try JSONEncoder().encode(value)
        data.append(10)
        if !FileManager.default.fileExists(atPath: url.path) { try data.write(to: url, options: .atomic); return }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: data)
    }
    static func rows<T: Decodable>(_ type: T.Type, _ name: String, _ m: Meeting) -> [T] {
        guard let data = try? Data(contentsOf: m.folder.appendingPathComponent(name + ".jsonl")) else { return [] }
        return data.split(separator: 10).compactMap { try? JSONDecoder().decode(type, from: $0) }
    }
    static func transcript(_ m: Meeting) -> [Line] {
        let final = rows(Line.self, "transcript", m)
        let ids = Set(final.map(\.id))
        let draft = (try? load([Line].self, m.folder.appendingPathComponent("pending.json"))) ?? []
        return ordered(final + draft.filter { !ids.contains($0.id) })
    }
    static func attachment(_ url: URL) throws -> Attachment {
        let value: String
        switch url.pathExtension.lowercased() {
        case "pdf": value = PDFDocument(url: url)?.string ?? ""
        case "docx", "doc", "rtf", "odt", "html":
            value = try NSAttributedString(url: url, options: [:], documentAttributes: nil).string
        default: value = try String(contentsOf: url, encoding: .utf8)
        }
        guard !value.clean.isEmpty else { throw Failure(tr("未读到文字，请检查文档是否为扫描件。", en: "No readable text found. Check if the document is a scan.", fr: "Aucun texte lisible trouvé. Vérifie si le document est scanné.", es: "No se encontró texto legible. Comprueba si el documento está escaneado.", pt: "Nenhum texto legível encontrado. Verifique se o documento foi digitalizado.")) }
        return Attachment(name: url.lastPathComponent, text: value)
    }
}
enum Vault {
    static let service = "local.meetingme.desktop"
    static let bundleAccount = "vault.v1"
    private static let buildDefaultsKey = "MeetingMe.vaultAuthorizedBuild"

    private static let lock = NSLock()
    private static var cache = [String: String]()
    private static var loaded = false
    private static var warnedThisLaunch = false

    static func query(_ key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }

    static func currentBuildFingerprint() -> String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let execURL = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        let attrs = try? FileManager.default.attributesOfItem(atPath: execURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = Int((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
        return "\(short)|\(build)|\(size)|\(mtime)"
    }

    static var isAdHocSigned: Bool {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return true }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return true }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
            let dict = info as? [String: Any]
        else { return true }
        let flags = (dict[kSecCodeInfoFlags as String] as? UInt32) ?? 0
        let certs = dict[kSecCodeInfoCertificates as String] as? [Any]
        return (flags & 0x0002) != 0 || (certs?.isEmpty ?? true)
    }

    static func shouldWarnBeforeKeychainRead(
        hasStoredItems: Bool,
        isAdHoc: Bool,
        savedBuild: String?,
        currentBuild: String,
        alreadyWarnedThisLaunch: Bool
    ) -> Bool {
        guard hasStoredItems, isAdHoc, !alreadyWarnedThisLaunch else { return false }
        return savedBuild != currentBuild
    }

    /// Metadata-only check (`kSecReturnAttributes`, no `kSecReturnData`).
    /// Never triggers a macOS Keychain authorization dialog.
    private static func vaultStatus() -> OSStatus {
        var q = query(bundleAccount)
        q[kSecReturnAttributes as String] = true
        return SecItemCopyMatching(q as CFDictionary, nil)
    }

    private static func readRawVault() -> (status: OSStatus, data: Data?) {
        var q = query(bundleAccount)
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        return (status, result as? Data)
    }

    private static func writeRawVault(_ data: Data?) -> OSStatus {
        var q = query(bundleAccount)
        guard let data, !data.isEmpty else {
            let status = SecItemDelete(q as CFDictionary)
            return status == errSecItemNotFound ? errSecSuccess : status
        }
        let change: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(q as CFDictionary, change as CFDictionary)
        if status == errSecItemNotFound {
            q.merge(change) { _, v in v }
            status = SecItemAdd(q as CFDictionary, nil)
        }
        return status
    }

    private static func presentUpgradeNoticeIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        if env["XCTestConfigurationFilePath"] != nil || env["MEETING_ME_PREVIEW"] != nil
            || env["MEETING_AUDIO_CHECK"] != nil
        {
            return
        }
        let build = currentBuildFingerprint()
        let savedBuild = UserDefaults.standard.string(forKey: buildDefaultsKey)
        let shouldWarn = lock.withLock { () -> Bool in
            let needed = shouldWarnBeforeKeychainRead(
                hasStoredItems: true,
                isAdHoc: isAdHocSigned,
                savedBuild: savedBuild,
                currentBuild: build,
                alreadyWarnedThisLaunch: warnedThisLaunch
            )
            if needed { warnedThisLaunch = true }
            return needed
        }
        guard shouldWarn else { return }
        UserDefaults.standard.set(build, forKey: buildDefaultsKey)
        let show = {
            guard NSApp != nil else { return }
            let l = L10n.current
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = tr(
                "读取已保存的 API 密钥",
                en: "Read Saved API Keys",
                fr: "Lecture des clés API enregistrées",
                es: "Leer claves API guardadas",
                pt: "Ler chaves de API salvas",
                in: l)
            alert.informativeText = tr(
                "检测到应用已更新。为继承此前保存的 API 密钥与服务配置，接下来系统将请求一次钥匙串访问授权，建议点击「始终允许」，之后本版本不会再次询问。",
                en: "Meeting Me has been updated. To inherit your previously saved API keys and service configurations, macOS will ask for Keychain access once. Choose \"Always Allow\" so you won't be asked again for this version.",
                fr: "Meeting Me a été mis à jour. Pour conserver vos clés API et configurations enregistrées, macOS va demander l'accès au Trousseau une fois. Choisissez « Toujours autoriser » pour ne plus être sollicité sur cette version.",
                es: "Meeting Me se ha actualizado. Para heredar tus claves API y configuraciones guardadas, macOS solicitará acceso al Llavero una vez. Elige «Permitir siempre» para no volver a preguntar en esta versión.",
                pt: "O Meeting Me foi atualizado. Para reutilizar as chaves de API e as configurações dos serviços, o macOS pedirá acesso às Chaves uma vez. Escolha “Permitir Sempre” para evitar novos pedidos nesta versão.",
                in: l)
            alert.addButton(withTitle: tr("继续", en: "Continue", fr: "Continuer", es: "Continuar", pt: "Continuar", in: l))
            alert.window.sharingType = .none
            alert.window.isExcludedFromWindowsMenu = true
            alert.window.collectionBehavior = [.transient, .ignoresCycle]
            alert.runModal()
        }
        if Thread.isMainThread { show() } else { DispatchQueue.main.sync(execute: show) }
    }

    private static func ensureLoaded() -> Bool {
        if lock.withLock({ loaded }) { return true }
        switch vaultStatus() {
        case errSecItemNotFound:
            UserDefaults.standard.set(currentBuildFingerprint(), forKey: buildDefaultsKey)
            lock.withLock {
                cache = [:]
                loaded = true
            }
            return true
        case errSecSuccess:
            break
        default:
            return false
        }
        presentUpgradeNoticeIfNeeded()
        let (status, data) = readRawVault()
        if status == errSecSuccess, let data,
            let decoded = try? JSONDecoder().decode([String: String].self, from: data)
        {
            lock.withLock {
                cache = decoded
                loaded = true
            }
            return true
        }
        if status == errSecItemNotFound {
            lock.withLock {
                cache = [:]
                loaded = true
            }
            return true
        }
        return false
    }

    static func read(_ key: String) -> String {
        guard ensureLoaded() else { return "" }
        return lock.withLock { cache[key] ?? "" }
    }

    static func put(_ key: String, _ value: String) throws {
        guard ensureLoaded() else {
            throw Failure(tr(
                "未获得钥匙串读取授权，无法更新密钥，请允许访问钥匙串后重试。",
                en: "Keychain access was not granted. Allow access to update your saved keys.",
                fr: "Accès au Trousseau refusé. Autorise l'accès pour mettre à jour tes clés.",
                es: "No se concedió acceso al Llavero. Permite el acceso para actualizar tus claves.",
                pt: "O acesso às Chaves do macOS foi negado. Permita o acesso para atualizar as chaves salvas."))
        }
        var next = lock.withLock { cache }
        let cleaned = value.clean
        if cleaned.isEmpty {
            guard next.removeValue(forKey: key) != nil else { return }
        } else {
            next[key] = cleaned
        }
        let status: OSStatus
        if next.isEmpty {
            status = writeRawVault(nil)
        } else {
            status = writeRawVault(try JSONEncoder().encode(next))
        }
        guard status == errSecSuccess else {
            throw Failure(tr("钥匙串写入失败（\(status)）", en: "Keychain write failed (\(status))", fr: "Échec d'écriture dans le Trousseau (\(status))", es: "Error al escribir en el Llavero (\(status))", pt: "Falha ao gravar nas Chaves do macOS (\(status))"))
        }
        lock.withLock {
            cache = next
            loaded = true
        }
        UserDefaults.standard.set(currentBuildFingerprint(), forKey: buildDefaultsKey)
    }

    static func require(_ key: String) throws -> String {
        let value = read(key)
        let display = L10n.secretDisplayName(key, in: L10n.current)
        guard !value.isEmpty else { throw Failure(tr("请先配置 \(display) 密钥", en: "Please configure the \(display) key first", fr: "Configure d'abord la clé \(display)", es: "Configura primero la clave de \(display)", pt: "Configure primeiro a chave de \(display)")) }
        return value
    }
}
