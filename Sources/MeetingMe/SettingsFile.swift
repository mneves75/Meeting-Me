import Foundation

extension Settings {
    /// Reads settings saved by any version. A field the file does not have keeps its default, at any depth, so a new
    /// field needs no code here. Lists are read as saved: a new field in a list element must be optional.
    static func decode(_ saved: Data) throws -> Settings {
        let defaults = try object(JSONEncoder().encode(Settings()))
        var saved = try object(saved)
        // Early versions had one switch for the alternative icon.
        if saved["normalIcon"] == nil, saved["activityIcon"] as? Bool == true {
            saved["normalIcon"] = DockIcon.launch.rawValue
        }
        var merged = overlay(saved, on: defaults)
        // A field missing from a saved model is empty. The default model's checksum would reject its download.
        if let model = saved["ragEmbeddingModel"] as? JSON { merged["ragEmbeddingModel"] = model }
        return try JSONDecoder().decode(Settings.self, from: encoded(merged))
    }

    private static func overlay(_ saved: JSON, on defaults: JSON) -> JSON {
        defaults.merging(saved) { fallback, value in
            if value is NSNull { return fallback }
            guard let value = value as? JSON, let fallback = fallback as? JSON else { return value }
            return overlay(value, on: fallback)
        }
    }
}
