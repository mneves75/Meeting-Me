import Foundation
import MeetingMeRAG

extension Settings {
    /// Reads settings saved by any version. A field the file does not have keeps its default, at any depth, so a new
    /// field needs no code here. Lists are read as saved: a new field in a list element must be optional.
    /// A field this version cannot read keeps its default too, and `unreadable` gets its name.
    static func decode(_ saved: Data, unreadable: (String) -> Void = { _ in }) throws -> Settings {
        let defaults = try object(JSONEncoder().encode(Settings()))
        var saved = try object(saved)
        // Early versions had one switch for the alternative icon.
        if saved["normalIcon"] == nil, saved["activityIcon"] as? Bool == true {
            saved["normalIcon"] = DockIcon.launch.rawValue
        }
        if let settings = try? decode(saved, on: defaults) { return settings }
        // Each field is read alone, because the decoder does not name the field when a number does not fit.
        for (name, value) in saved where (try? decode([name: value], on: defaults)) == nil {
            saved[name] = nil
            unreadable(name)
        }
        return try decode(saved, on: defaults)
    }

    private static func decode(_ saved: JSON, on defaults: JSON) throws -> Settings {
        var merged = overlay(saved, on: defaults)
        // A field missing from a saved model is empty. The default model's checksum would reject its download.
        if let model = saved["ragEmbeddingModel"] as? JSON { merged["ragEmbeddingModel"] = model }
        var settings = try JSONDecoder().decode(Settings.self, from: encoded(merged))
        // Older settings stored mutable download URLs. Keep the user's model and refresh only its download metadata.
        let model = settings.ragEmbeddingModel
        if model.backend == .localGGUF,
            let current = RAGCatalog.localEmbeddingModels.first(where: {
                $0.modelId == model.modelId && $0.localFileName == model.localFileName
            })
        {
            settings.ragEmbeddingModel.downloadURL = current.downloadURL
            settings.ragEmbeddingModel.expectedBytes = current.expectedBytes
            settings.ragEmbeddingModel.sha256 = current.sha256
        }
        return settings
    }

    private static func overlay(_ saved: JSON, on defaults: JSON) -> JSON {
        defaults.merging(saved) { fallback, value in
            if value is NSNull { return fallback }
            guard let value = value as? JSON, let fallback = fallback as? JSON else { return value }
            return overlay(value, on: fallback)
        }
    }
}
