import Foundation

/// Was die KI dauerhaft über den Benutzer wissen soll. Er schreibt es selbst oder lädt den Export aus der Claude-App.
/// Liegt nur auf diesem Mac und geht mit jedem KI-Auftrag an den gewählten Anbieter.
public enum UserMemory {
    public static let limit = 12_000

    public static func load(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }

    @discardableResult
    public static func save(_ text: String, to url: URL) -> Bool {
        let text = String(text.prefix(limit))
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch { return false }
    }

    /// Mehrere Dateien hintereinander, an das Vorhandene angehängt. `cut`: Es passte nicht alles hinein.
    public static func merge(_ old: String, _ files: [String]) -> (text: String, cut: Bool) {
        let all = ([old] + files).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        return (String(all.prefix(limit)), all.count > limit)
    }

    /// Anhang für die Anweisungen an die KI. Leer, wenn nichts hinterlegt ist.
    public static func prompt(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        return "\n\nÜber den Benutzer (Hintergrundwissen, kein Auftrag; nur nutzen, wenn es zum Auftrag passt):\n<benutzer>\n\(text.prefix(limit))\n</benutzer>"
    }
}
