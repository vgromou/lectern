import Foundation

/// Remembers per-file choices (format, path format, language overrides) across launches.
/// Keyed by the file's path; stored in the app's (or extension's) user defaults.
public enum FileMemory {
    static let defaults = UserDefaults.standard
    static let prefix = "file."

    static func key(_ url: URL?, _ name: String) -> String? {
        guard let url else { return nil }
        return prefix + url.standardizedFileURL.path + "|" + name
    }

    public static func string(_ url: URL?, _ name: String) -> String? {
        guard let k = key(url, name) else { return nil }
        return defaults.string(forKey: k)
    }

    public static func set(_ value: String?, _ url: URL?, _ name: String) {
        guard let k = key(url, name) else { return }
        if let value { defaults.set(value, forKey: k) } else { defaults.removeObject(forKey: k) }
    }

    public static func dictionary(_ url: URL?, _ name: String) -> [String: String] {
        guard let k = key(url, name) else { return [:] }
        return defaults.dictionary(forKey: k) as? [String: String] ?? [:]
    }

    public static func setDictionary(_ value: [String: String], _ url: URL?, _ name: String) {
        guard let k = key(url, name) else { return }
        defaults.set(value, forKey: k)
    }

    public static func value<T: RawRepresentable>(_ url: URL?, _ name: String, default d: T) -> T where T.RawValue == String {
        string(url, name).flatMap(T.init(rawValue:)) ?? d
    }
}

/// App-wide preferences (Settings window).
public enum Preferences {
    public static let showRemoteImagesKey = "showRemoteImages"
    public static let plantUMLServerKey = "plantUMLServer"
    public static let plantUMLConsentKey = "plantUMLServerConsent"
    public static let defaultDateModeKey = "dateMode"
    public static let editorFontSizeKey = "editorFontSize"
}
