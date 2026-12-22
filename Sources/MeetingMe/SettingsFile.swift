import Foundation

extension Settings {
    /// Reads settings saved by any version. A field the file does not have keeps its default, at any depth, so a new
    /// field needs no code here.
    static func decode(_ saved: Data) throws -> Settings {
        let defaults = try object(JSONEncoder().encode(Settings()))
        return try JSONDecoder().decode(Settings.self, from: encoded(overlay(object(saved), on: defaults)))
    }

    private static func overlay(_ saved: JSON, on defaults: JSON) -> JSON {
        defaults.merging(saved) { fallback, value in
            if value is NSNull { return fallback }
            guard let value = value as? JSON, let fallback = fallback as? JSON else { return value }
            return overlay(value, on: fallback)
        }
    }
}
