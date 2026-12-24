import AppKit
import CryptoKit
import Foundation
import SwiftUI

struct GitHubReleaseInfo: Equatable, Sendable {
    var tagName: String
    var version: String
    var title: String
    var notes: String
    var htmlURL: URL
    var zipAssetURL: URL?
    var zipAssetName: String?
    var zipAssetBytes: Int64
    var zipDigestSHA256: String?
    var checksumAssetURL: URL?
}

enum UpdateState: Equatable {
    case idle
    case checking
    case upToDate(String)
    case available(GitHubReleaseInfo)
    case downloading(Double, String)
    case installing(String)
    case failed(String)
}

@MainActor final class AppUpdater: ObservableObject {
    static let repo = "mneves75/Meeting-Me"
    nonisolated static let expectedBundleID = "local.meetingme.desktop"
    /// The ZIP and its checksum come from the same release, so only the signature says who made the app.
    nonisolated private static let signedByUs = #"=anchor apple generic and certificate leaf[subject.OU] = "Q96FUTC5G8""#
    private static let lastCheckDefaultsKey = "MeetingMe.lastUpdateCheckAt"

    @Published private(set) var state: UpdateState = .idle
    @Published private(set) var lastCheckedAt: Date?
    private var activeTask: Task<Void, Never>?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.9.2"
    }

    var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    init() {
        let ts = UserDefaults.standard.double(forKey: Self.lastCheckDefaultsKey)
        if ts > 0 { lastCheckedAt = Date(timeIntervalSince1970: ts) }
    }

    /// Compares semantic version strings such as `"2.0"`, `"v2.0.1"`, `"1.7"`, `"2.10"`.
    nonisolated static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        func parts(_ raw: String) -> [Int] {
            var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.lowercased().hasPrefix("v") { s.removeFirst() }
            if let dash = s.firstIndex(of: "-") { s = String(s[..<dash]) }
            return s.split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = parts(lhs), b = parts(rhs)
        let n = max(a.count, b.count)
        for i in 0..<n {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av < bv { return .orderedAscending }
            if av > bv { return .orderedDescending }
        }
        return .orderedSame
    }

    nonisolated static func parseRelease(data: Data) throws -> GitHubReleaseInfo {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let tag = json["tag_name"] as? String,
            let htmlStr = json["html_url"] as? String,
            let htmlURL = URL(string: htmlStr),
            htmlURL.scheme?.lowercased() == "https"
        else {
            throw Failure(tr("无法解析 GitHub Release 信息。", en: "Could not parse GitHub Release payload.", fr: "Impossible de lire la version GitHub.", es: "No se pudo leer la versión de GitHub.", pt: "Não foi possível ler os dados da release no GitHub."))
        }
        let version = tag.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
        let title = (json["name"] as? String)?.clean ?? tag
        let notes = (json["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let assets = json["assets"] as? [[String: Any]] ?? []

        let archToken: String = {
            #if arch(arm64)
                return "arm64"
            #else
                return "x86_64"
            #endif
        }()

        let zipAsset = assets.first(where: { row in
            guard let name = (row["name"] as? String)?.lowercased() else { return false }
            return name.hasSuffix(".zip") && name.contains(archToken)
        }) ?? assets.first(where: { row in
            (row["name"] as? String)?.lowercased().hasSuffix(".zip") == true
        })

        let zipURL = (zipAsset?["browser_download_url"] as? String)
            .flatMap(URL.init(string:))
            .flatMap { $0.scheme?.lowercased() == "https" ? $0 : nil }
        let zipName = (zipAsset?["name"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent }
        let zipBytes = (zipAsset?["size"] as? NSNumber)?.int64Value ?? 0
        let rawDigest = zipAsset?["digest"] as? String
        let zipDigest = rawDigest?.lowercased().hasPrefix("sha256:") == true
            ? String(rawDigest!.dropFirst("sha256:".count)).lowercased()
            : nil

        let checksumAsset = assets.first(where: { row in
            guard let name = (row["name"] as? String)?.lowercased() else { return false }
            return name.hasSuffix(".sha256") || name.contains("checksum")
        })
        let checksumURL = (checksumAsset?["browser_download_url"] as? String)
            .flatMap(URL.init(string:))
            .flatMap { $0.scheme?.lowercased() == "https" ? $0 : nil }

        return GitHubReleaseInfo(
            tagName: tag,
            version: version,
            title: title,
            notes: notes,
            htmlURL: htmlURL,
            zipAssetURL: zipURL,
            zipAssetName: zipName,
            zipAssetBytes: zipBytes,
            zipDigestSHA256: zipDigest,
            checksumAssetURL: checksumURL
        )
    }

    nonisolated static func isWritableAppBundle(bundleURL: URL) -> Bool {
        let std = bundleURL.standardizedFileURL
        guard std.pathExtension == "app" else { return false }
        let path = std.path
        if path.hasPrefix("/Volumes/") || path.contains("/.build/") || path.contains("/AppTranslocation/") {
            return false
        }
        let parent = std.deletingLastPathComponent().path
        return FileManager.default.isWritableFile(atPath: parent)
    }

    func checkForUpdates(manual: Bool) async {
        guard !isBusy else { return }
        if !manual, let last = lastCheckedAt, Date().timeIntervalSince(last) < 86_400 {
            return
        }
        let l = L10n.current
        state = .checking
        let apiURL = URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!
        var req = URLRequest(url: apiURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("MeetingMe/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
                if manual {
                    state = .failed(tr("检查更新失败（GitHub HTTP \(code)）", en: "Update check failed (GitHub HTTP \(code))", fr: "Échec de vérification (HTTP \(code))", es: "Error al comprobar actualizaciones (HTTP \(code))", pt: "Falha ao verificar atualizações (GitHub HTTP \(code))", in: l))
                } else {
                    state = .idle
                }
                return
            }
            let release = try Self.parseRelease(data: data)
            let now = Date()
            lastCheckedAt = now
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.lastCheckDefaultsKey)

            if Self.compareVersions(release.version, currentVersion) == .orderedDescending {
                state = .available(release)
            } else {
                state = .upToDate(currentVersion)
            }
        } catch {
            if manual {
                state = .failed(tr("无法连接 GitHub 检查更新：", en: "Unable to reach GitHub: ", fr: "Impossible de contacter GitHub : ", es: "No se pudo conectar con GitHub: ", pt: "Não foi possível conectar ao GitHub: ", in: l) + error.localizedDescription)
            } else {
                state = .idle
            }
        }
    }

    func installUpdate(_ release: GitHubReleaseInfo, session: Session) {
        guard !isBusy else { return }
        let l = session.lang
        if session.recording || session.importing || session.changing || session.managingAnyModel || session.rag.isBusy {
            state = .failed(tr(
                "请先结束当前会议或等待任务完成后再更新。",
                en: "Please finish the current meeting or active download/indexing before updating.",
                fr: "Termine la réunion ou les tâches en cours avant de mettre à jour.",
                es: "Finaliza la reunión o tareas activas antes de actualizar.",
                pt: "Encerre a reunião atual ou aguarde downloads/indexação antes de atualizar.",
                in: l))
            return
        }
        guard let zipURL = release.zipAssetURL else {
            NSWorkspace.shared.open(release.htmlURL)
            state = .failed(tr("该版本未提供自动更新 ZIP 包，已为你打开 GitHub Release 页面。", en: "No auto-update ZIP asset found; opened the GitHub Release page.", fr: "Aucun ZIP trouvé ; page GitHub ouverte.", es: "No se encontró ZIP; se abrió la página de GitHub.", pt: "Nenhum pacote ZIP encontrado; abrimos a página da release no GitHub.", in: l))
            return
        }
        let targetApp = Bundle.main.bundleURL.standardizedFileURL
        guard Self.isWritableAppBundle(bundleURL: targetApp) else {
            NSWorkspace.shared.open(release.htmlURL)
            state = .failed(tr(
                "当前应用运行在只读位置（如 DMG 映像或开发目录），无法原地覆盖。请将 Meeting Me.app 拖入「应用程序」文件夹后再使用自动更新，或从刚打开的 GitHub 页面手动更新。",
                en: "Meeting Me is running from a read-only or non-bundle location. Move Meeting Me.app into /Applications to use automatic updates, or download from the opened GitHub page.",
                fr: "Meeting Me s'exécute depuis un emplacement en lecture seule. Déplace-le dans /Applications pour la mise à jour automatique.",
                es: "Meeting Me se ejecuta desde una ubicación de solo lectura. Muévelo a /Applications para usar la actualización automática.",
                pt: "Meeting Me está em um local somente leitura. Mova Meeting Me.app para /Applications para usar atualização automática ou baixe pela página aberta no GitHub.",
                in: l))
            return
        }

        state = .downloading(0, tr("正在下载 \(release.tagName)…", en: "Downloading \(release.tagName)...", fr: "Téléchargement de \(release.tagName)…", es: "Descargando \(release.tagName)…", pt: "Baixando \(release.tagName)…", in: l))
        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let staging = FileManager.default.temporaryDirectory
                    .appendingPathComponent("MeetingMeUpdate-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                let safeZipName = URL(fileURLWithPath: release.zipAssetName ?? "MeetingMe-update.zip").lastPathComponent
                let archiveURL = staging.appendingPathComponent(safeZipName.isEmpty ? "MeetingMe-update.zip" : safeZipName)

                let actualSHA = try await self.streamDownload(from: zipURL, to: archiveURL) { [weak self] frac in
                    Task { @MainActor in
                        self?.state = .downloading(
                            frac,
                            tr("正在下载 \(release.tagName) · \(Int(frac * 100))%", en: "Downloading \(release.tagName) · \(Int(frac * 100))%", fr: "Téléchargement \(release.tagName) · \(Int(frac * 100)) %", es: "Descargando \(release.tagName) · \(Int(frac * 100))%", pt: "Baixando \(release.tagName) · \(Int(frac * 100))%", in: l)
                        )
                    }
                }

                // Verify SHA-256 against GitHub asset digest or companion checksum file if present.
                let expectedSHA = try await self.resolveExpectedSHA256(for: release)
                if let expectedSHA, expectedSHA != actualSHA {
                    try? FileManager.default.removeItem(at: staging)
                    throw Failure(tr("安装包 SHA-256 校验失败，已取消更新。", en: "Archive SHA-256 verification failed; update aborted.", fr: "Échec de vérification SHA-256.", es: "Falló la verificación SHA-256.", pt: "Falha na verificação SHA-256 do pacote; atualização cancelada.", in: l))
                }

                self.state = .installing(tr("正在校验并解压新版应用…", en: "Verifying and extracting update...", fr: "Vérification et extraction…", es: "Verificando y extrayendo…", pt: "Verificando e extraindo atualização…", in: l))
                let extractDir = staging.appendingPathComponent("extracted", isDirectory: true)
                try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
                try await Task.detached(priority: .userInitiated) {
                    try Self.runTool("/usr/bin/ditto", ["-xk", archiveURL.path, extractDir.path])
                }.value

                guard let newApp = Self.locateAppBundle(under: extractDir) else {
                    try? FileManager.default.removeItem(at: staging)
                    throw Failure(tr("压缩包内未找到 Meeting Me.app。", en: "Meeting Me.app was not found inside the downloaded archive.", fr: "Meeting Me.app introuvable dans l'archive.", es: "No se encontró Meeting Me.app en el archivo.", pt: "Meeting Me.app não foi encontrado no arquivo baixado.", in: l))
                }

                try await Task.detached(priority: .userInitiated) {
                    _ = try? Self.runTool("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])
                    try Self.validateAppBundle(newApp, expectedMinVersion: release.version)
                }.value

                self.state = .installing(tr("正在替换并重启应用…", en: "Applying update and relaunching...", fr: "Installation et redémarrage…", es: "Aplicando actualización y reiniciando…", pt: "Aplicando atualização e reiniciando…", in: l))
                await session.rag.shutdown()
                for model in LocalModel.allCases {
                    await MLXSpeech.worker(model).unload()
                }

                try Self.launchAtomicSwapHelper(
                    pid: ProcessInfo.processInfo.processIdentifier,
                    currentApp: targetApp,
                    newApp: newApp,
                    stagingDir: staging
                )
                NSApp.terminate(nil)
            } catch is CancellationError {
                self.state = .available(release)
            } catch {
                self.state = .failed(error.localizedDescription)
            }
        }
    }

    func cancelDownload() {
        activeTask?.cancel()
        activeTask = nil
    }

    private func streamDownload(
        from remoteURL: URL,
        to destination: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> String {
        var req = URLRequest(url: remoteURL)
        req.setValue("MeetingMe/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 300
        let (bytes, resp) = try await URLSession.shared.bytes(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw Failure("Download failed (HTTP \(code))")
        }
        let total = http.expectedContentLength
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        var hasher = SHA256()
        var buffer = Data()
        buffer.reserveCapacity(131_072)
        var written: Int64 = 0
        var lastTick = Date.distantPast
        for try await byte in bytes {
            try Task.checkCancellation()
            buffer.append(byte)
            if buffer.count >= 65_536 {
                hasher.update(data: buffer)
                try handle.write(contentsOf: buffer)
                written += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                let now = Date()
                if total > 0 && now.timeIntervalSince(lastTick) >= 0.15 {
                    lastTick = now
                    onProgress(min(0.99, Double(written) / Double(total)))
                }
            }
        }
        if !buffer.isEmpty {
            hasher.update(data: buffer)
            try handle.write(contentsOf: buffer)
        }
        try handle.close()
        onProgress(1.0)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func resolveExpectedSHA256(for release: GitHubReleaseInfo) async throws -> String? {
        if let digest = release.zipDigestSHA256, digest.count == 64 { return digest }
        guard let checksumURL = release.checksumAssetURL, let zipName = release.zipAssetName else { return nil }
        var req = URLRequest(url: checksumURL)
        req.timeoutInterval = 15
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
            let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
            let text = String(data: data, encoding: .utf8)
        else { return nil }
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.contains(zipName) || text.components(separatedBy: .newlines).count == 1 {
                let first = trimmed.split(whereSeparator: { $0.isWhitespace }).first.map(String.init)?.lowercased()
                if let first, first.count == 64 { return first }
            }
        }
        return nil
    }

    nonisolated private static func locateAppBundle(under root: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return nil
        }
        while let url = enumerator.nextObject() as? URL {
            if url.pathExtension == "app" {
                enumerator.skipDescendants()
                return url
            }
        }
        return nil
    }

    nonisolated static func validateAppBundle(_ appURL: URL, expectedMinVersion: String) throws {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let bundleID = plist["CFBundleIdentifier"] as? String,
            bundleID == expectedBundleID
        else {
            throw Failure("Downloaded app bundle identifier mismatch.")
        }
        let execURL = appURL.appendingPathComponent("Contents/MacOS/MeetingMe")
        guard FileManager.default.isExecutableFile(atPath: execURL.path) else {
            throw Failure("Downloaded app executable missing.")
        }
        if let ver = plist["CFBundleShortVersionString"] as? String,
            compareVersions(ver, expectedMinVersion) == .orderedAscending
        {
            throw Failure("Downloaded bundle version (\(ver)) is older than expected (\(expectedMinVersion)).")
        }
        try runTool("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R", signedByUs, appURL.path])
    }

    nonisolated static func runTool(_ path: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let msg = String(data: errData, encoding: .utf8) ?? ""
            throw Failure("\(URL(fileURLWithPath: path).lastPathComponent) failed: \(msg.prefix(200))")
        }
    }

    /// Spawns a detached, self-deleting shell helper that waits for the current process to exit,
    /// atomically swaps the `.app` bundle (with rollback on failure), and relaunches the new build.
    nonisolated private static func launchAtomicSwapHelper(
        pid: Int32,
        currentApp: URL,
        newApp: URL,
        stagingDir: URL
    ) throws {
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("meetingme-swap-\(UUID().uuidString).sh")
        let script = """
            #!/bin/bash
            set -u
            PID="$1"
            TARGET="$2"
            NEW_APP="$3"
            STAGING="$4"
            BACKUP="${TARGET}.backup-${PID}"
            trap 'rm -f "$0"' EXIT

            for _ in $(seq 1 150); do
              if ! kill -0 "$PID" 2>/dev/null; then break; fi
              sleep 0.1
            done
            if kill -0 "$PID" 2>/dev/null; then
              rm -rf "$STAGING"
              exit 1
            fi

            if mv "$TARGET" "$BACKUP"; then
              if mv "$NEW_APP" "$TARGET"; then
                rm -rf "$BACKUP" "$STAGING"
                /usr/bin/open -n "$TARGET"
                exit 0
              else
                mv "$BACKUP" "$TARGET"
              fi
            fi
            rm -rf "$STAGING"
            /usr/bin/open -n "$TARGET"
            """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [scriptURL.path, String(pid), currentApp.path, newApp.path, stagingDir.path]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
    }
}

struct UpdateSettingsSection: View {
    @ObservedObject var s: Session
    @ObservedObject var updater: AppUpdater
    @State private var showNotes = false

    init(s: Session) {
        self.s = s
        self.updater = s.updater
    }

    var body: some View {
        let l = s.lang
        Section(tr("软件更新", en: "Software Update", fr: "Mise à jour", es: "Actualizaciones", pt: "Atualização de software", in: l)) {
            Toggle(
                tr("启动时自动检查更新", en: "Automatically check for updates on launch", fr: "Vérifier automatiquement au lancement", es: "Comprobar actualizaciones al iniciar", pt: "Verificar atualizações automaticamente ao iniciar", in: l),
                isOn: $s.settings.autoCheckUpdates
            )
            HStack {
                statusLabel(in: l)
                Spacer()
                if case .available(let rel) = updater.state {
                    Button(tr("自动更新并重启", en: "Update & Relaunch", fr: "Mettre à jour", es: "Actualizar y reiniciar", pt: "Atualizar e reiniciar", in: l)) {
                        updater.installUpdate(rel, session: s)
                    }
                    .buttonStyle(.borderedProminent).tint(.jade)
                    .disabled(updater.isBusy || s.recording || s.importing)
                }
                Button(
                    updater.state == .checking
                        ? tr("检查中…", en: "Checking...", fr: "Vérification…", es: "Comprobando…", pt: "Verificando…", in: l)
                        : tr("检查更新", en: "Check for Updates", fr: "Vérifier", es: "Buscar actualizaciones", pt: "Verificar atualizações", in: l)
                ) {
                    Task { await updater.checkForUpdates(manual: true) }
                }
                .disabled(updater.isBusy)
            }

            if case .downloading(let frac, let msg) = updater.state {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(msg).font(.caption)
                        Spacer()
                        Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: l)) {
                            updater.cancelDownload()
                        }.controlSize(.small)
                    }
                    ProgressView(value: frac).tint(.jade)
                }
            } else if case .installing(let msg) = updater.state {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(msg).font(.caption)
                }
            } else if case .available(let rel) = updater.state {
                HStack {
                    Button(tr("打开 GitHub Release 页面", en: "Open GitHub Release", fr: "Voir sur GitHub", es: "Ver en GitHub", pt: "Abrir release no GitHub", in: l)) {
                        NSWorkspace.shared.open(rel.htmlURL)
                    }.buttonStyle(.link).font(.caption)
                    Spacer()
                    if !rel.notes.isEmpty {
                        Button(showNotes ? tr("收起更新说明", en: "Hide Notes", fr: "Masquer notes", es: "Ocultar notas", pt: "Ocultar notas", in: l) : tr("查看更新说明", en: "Release Notes", fr: "Notes de version", es: "Notas", pt: "Notas da versão", in: l)) {
                            showNotes.toggle()
                        }.buttonStyle(.link).font(.caption)
                    }
                }
                if showNotes && !rel.notes.isEmpty {
                    Text(rel.notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    @ViewBuilder
    private func statusLabel(in l: AppLanguage) -> some View {
        switch updater.state {
        case .idle:
            Text(tr("当前版本：v\(updater.currentVersion)", en: "Current version: v\(updater.currentVersion)", fr: "Version actuelle : v\(updater.currentVersion)", es: "Versión actual: v\(updater.currentVersion)", pt: "Versão atual: v\(updater.currentVersion)", in: l))
                .font(.callout).foregroundStyle(.secondary)
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(tr("正在连接 GitHub 检查最新版本…", en: "Checking GitHub for the latest release...", fr: "Vérification sur GitHub…", es: "Comprobando GitHub…", pt: "Verificando a versão mais recente no GitHub…", in: l))
                    .font(.callout)
            }
        case .upToDate(let v):
            Label(
                tr("已是最新版本（v\(v)）", en: "Up to date (v\(v))", fr: "À jour (v\(v))", es: "Actualizado (v\(v))", pt: "Atualizado (v\(v))", in: l),
                systemImage: "checkmark.circle.fill"
            ).font(.callout).foregroundStyle(Color.jade)
        case .available(let rel):
            Label(
                tr("发现新版本 \(rel.tagName)（当前 v\(updater.currentVersion)）", en: "New version \(rel.tagName) available (current v\(updater.currentVersion))", fr: "Nouvelle version \(rel.tagName) disponible", es: "Nueva versión \(rel.tagName) disponible", pt: "Nova versão \(rel.tagName) disponível (atual v\(updater.currentVersion))", in: l),
                systemImage: "arrow.down.circle.fill"
            ).font(.callout).foregroundStyle(Color.jade)
        case .downloading(_, let msg):
            Text(msg).font(.callout)
        case .installing(let msg):
            Text(msg).font(.callout)
        case .failed(let msg):
            Label(msg, systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.orange).textSelection(.enabled)
        }
    }
}
