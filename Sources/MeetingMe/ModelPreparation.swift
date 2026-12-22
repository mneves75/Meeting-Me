import Foundation

/// Retain compiled models across meetings. Installation checks touch only
/// the local manifest. Loading runs separately and is shared by both tracks.
@MainActor final class ModelPreparation: ObservableObject {
    @Published var message = ""
    @Published var progress: Double?
    @Published var loading = false
    @Published var ready = false
    @Published var installed = Nemo.installed
    private var job: Task<Void, Never>?
    func remove() async {
        guard job == nil, !loading else { return }
        loading = true
        defer { loading = false }
        await Nemo.release()
        ready = false
        do {
            let directory = Nemo.root.appendingPathComponent("nemotron-multilingual")
            try FileManager.default.trashItem(at: directory, resultingItemURL: nil)
            if FileManager.default.fileExists(atPath: Nemo.marker.path) {
                try FileManager.default.removeItem(at: Nemo.marker)
            }
            message = tr("Core ML 模型已移到废纸篓", en: "Core ML model moved to Trash", fr: "Modèle Core ML déplacé dans la Corbeille", es: "Modelo Core ML movido a la Papelera", pt: "Modelo Core ML movido para o Lixo")
        } catch { message = error.localizedDescription }
        installed = Nemo.installed
    }
    func prepare(download: Bool = false) {
        guard job == nil, !loading, !ready else { return }
        installed = Nemo.installed
        guard installed || download else {
            message = tr("请先下载 Nemotron 模型", en: "Please download the Nemotron model first", fr: "Télécharge d'abord le modèle Nemotron", es: "Descarga primero el modelo Nemotron", pt: "Baixe primeiro o modelo Nemotron")
            return
        }
        loading = true
        job = Task {
            defer { loading = false; progress = nil; job = nil }
            do {
                if !installed {
                    message = tr("正在下载 Nemotron 3.5", en: "Downloading Nemotron 3.5...", fr: "Téléchargement de Nemotron 3.5…", es: "Descargando Nemotron 3.5…", pt: "Baixando Nemotron 3.5…")
                    progress = 0
                    try await Nemo.install { fraction in
                        Task { @MainActor in if self.progress != nil { self.progress = min(1, max(0, fraction)) } }
                    }
                    installed = true; progress = nil
                }
                message = tr("正在加载 Nemotron 3.5 · 首次 Core ML 初始化可能较慢", en: "Loading Nemotron 3.5 · First Core ML initialization may take a moment", fr: "Chargement de Nemotron 3.5 · La première initialisation Core ML peut être lente", es: "Cargando Nemotron 3.5 · La primera inicialización de Core ML puede tardar", pt: "Carregando Nemotron 3.5 · A primeira inicialização do Core ML pode demorar um pouco")
                let start = Date()
                try await Nemo.warm()
                ready = true
                let elapsed = String(format: "%.1f", Date().timeIntervalSince(start))
                message = tr("Nemotron 已就绪 · 加载耗时 \(elapsed) 秒", en: "Nemotron ready · Loaded in \(elapsed)s", fr: "Nemotron prêt · Chargé en \(elapsed) s", es: "Nemotron listo · Cargado en \(elapsed) s", pt: "Nemotron pronto · Carregado em \(elapsed) s")
            } catch { message = tr("模型未就绪 · ", en: "Model not ready · ", fr: "Modèle non prêt · ", es: "Modelo no listo · ", pt: "Modelo indisponível · ") + error.localizedDescription }
        }
    }
}
