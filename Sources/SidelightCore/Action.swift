import Foundation

/// Alles, was Sidelight auf dem Mac tun kann. Lokale Befehle und KI landen beide hier.
public enum Action: Equatable, Sendable {
    case openApp(String)
    case openURL(URL, browser: String?)
    case setVolume(Int)
    case changeVolume(Int)
    case mute(Bool)
    case darkMode(Bool)
    case createNote(String)
    case deleteNote(String)
    case setTimer(seconds: Int)
    case showTimers
    /// `handle` (Nummer oder E-Mail) ist leer, solange der Kontakt nicht gesucht wurde.
    case call(name: String, handle: String, video: Bool)
    /// nil: alle.
    case cancelTimers(seconds: Int?)
    case trashFile(folder: String, name: String)
    case runShortcut(String)
    case runAppleScript(String)
    case click(ElementInfo)
    case setValue(ElementInfo, String)
    case typeText(String, ElementInfo)
    case pressKey(String, ElementInfo)
    case menu([String], app: String)
    case scroll(down: Bool, app: String)

    /// 5400 -> „1 Stunde 30 Minuten“.
    public static func duration(_ seconds: Int) -> String {
        [(seconds / 3600, "Stunde", "Stunden"), (seconds / 60 % 60, "Minute", "Minuten"), (seconds % 60, "Sekunde", "Sekunden")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.0 == 1 ? $0.1 : $0.2)" }.joined(separator: " ")
    }

    public var summary: String {
        switch self {
        case .openApp(let n): return "App öffnen: \(n)"
        case .openURL(let u, let b): return "Website öffnen: \(u.absoluteString)" + (b.map { " in \($0)" } ?? "")
        case .setVolume(let v): return "Lautstärke auf \(v) %"
        case .changeVolume(let d): return d > 0 ? "Lauter" : "Leiser"
        case .mute(let m): return m ? "Ton aus" : "Ton an"
        case .darkMode(let on): return "Systemeinstellung ändern: Dark Mode \(on ? "an" : "aus")"
        case .deleteNote(let t): return "Notiz nach „Zuletzt gelöscht“ legen: „\(t)“"
        case .setTimer(let s): return "Timer: \(Action.duration(s))"
        case .call(let n, let h, let v): return "FaceTime-\(v ? "Video" : "Audio")anruf: \(n)" + (n == h ? "" : " (\(h))")
        case .showTimers: return "Timer anzeigen"
        case .cancelTimers(let s): return "Timer stoppen" + (s.map { ": \(Action.duration($0))" } ?? " (alle)")
        case .createNote(let t): return "Notiz erstellen:\n\(t)"
        case .trashFile(let f, let n): return "Datei in den Papierkorb legen: ~/\(f)/\(n)"
        case .runShortcut(let n): return "Kurzbefehl ausführen: \(n)"
        case .runAppleScript(let s): return "AppleScript ausführen:\n\(s)"
        case .click(let e): return "Klicken: \(e.describe)"
        case .setValue(let e, let t): return "In \(e.describe) eintragen: \(t)"
        case .typeText(let t, let e): return "Tippen in \(e.app): \(t)"
        case .pressKey(let k, let e): return "Taste \(k) in \(e.app)"
        case .scroll(let down, let app): return "In \(app) nach \(down ? "unten" : "oben") scrollen"
        case .menu(let p, let app): return "Menü in \(app): \(p.joined(separator: " › "))"
        }
    }
}

/// Was über das Ziel eines Klicks oder einer Eingabe bekannt ist.
public struct ElementInfo: Equatable, Sendable {
    public var app: String
    public var bundleID: String
    public var role: String
    public var label: String
    public var isSecure: Bool
    public init(app: String = "", bundleID: String = "", role: String = "", label: String = "", isSecure: Bool = false) {
        self.app = app; self.bundleID = bundleID; self.role = role; self.label = label; self.isSecure = isSecure
    }
    public var describe: String {
        "\(role.isEmpty ? "Element" : role) „\(label.isEmpty ? "ohne Beschriftung" : label)“ in \(app)"
    }
}
