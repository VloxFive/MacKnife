import Foundation

/// Trennt Testversionen von der installierten App: eigene Kennung, eigener Datenordner, eigener Schlüsselbund.
public enum AppHome {
    public static let release = "local.sidelight", test = "local.sidelight.test"
    public static let isTest = Bundle.main.bundleIdentifier == test
    public static let id = isTest ? test : release
    public static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(isTest ? "Sidelight Test" : "Sidelight", isDirectory: true)

    public static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }

    /// Unter diesem Namen steht die App in den Systemeinstellungen. Nach einem Update von Sidelight behält die Datei ihren alten Namen.
    public static func listedName(file: String) -> String { ["MacKnife", ""].contains(file) ? "MacKnife" : "MacKnife (\(file))" }
    public static var listedName: String { listedName(file: Bundle.main.bundleURL.deletingPathExtension().lastPathComponent) }
}
