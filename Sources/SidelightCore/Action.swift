import Foundation

/// Alles, was MacKnife auf dem Mac tun kann. Lokale Befehle und KI landen beide hier.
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
    /// Nachrichten: schickt sofort ab, im Hintergrund, `handle` wie bei `call`. Discord und Root: tippt nur in den Chat, abschicken muss der Benutzer.
    /// `service` ist nil, solange keiner genannt wurde.
    case sendMessage(name: String, handle: String, text: String, service: Messenger? = nil)
    case fakeSleep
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

    /// 5400 -> „1 hour 30 minutes“ oder „1 Stunde 30 Minuten“.
    public static func duration(_ seconds: Int) -> String {
        [(seconds / 3600, L("hour", "Stunde"), L("hours", "Stunden")), (seconds / 60 % 60, L("minute", "Minute"), L("minutes", "Minuten")),
         (seconds % 60, L("second", "Sekunde"), L("seconds", "Sekunden"))]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.0 == 1 ? $0.1 : $0.2)" }.joined(separator: " ")
    }

    public var summary: String {
        switch self {
        case .openApp(let n): return L("Open app: \(n)", "App öffnen: \(n)")
        case .openURL(let u, let b): return L("Open website: ", "Website öffnen: ") + u.absoluteString + (b.map { " in \($0)" } ?? "")
        case .setVolume(let v): return L("Volume to \(v)%", "Lautstärke auf \(v) %")
        case .changeVolume(let d): return d > 0 ? L("Louder", "Lauter") : L("Quieter", "Leiser")
        case .mute(let m): return m ? L("Sound off", "Ton aus") : L("Sound on", "Ton an")
        case .darkMode(let on): return L("Change system setting: Dark Mode \(on ? "on" : "off")", "Systemeinstellung ändern: Dark Mode \(on ? "an" : "aus")")
        case .deleteNote(let t): return L("Move note to “Recently Deleted”: “\(t)”", "Notiz nach „Zuletzt gelöscht“ legen: „\(t)“")
        case .setTimer(let s): return "Timer: \(Action.duration(s))"
        case .call(let n, let h, let v): return L("FaceTime \(v ? "video" : "audio") call: \(n)", "FaceTime-\(v ? "Video" : "Audio")anruf: \(n)") + (n == h ? "" : " (\(h))")
        case .sendMessage(let n, _, let t, let s?) where s != .messages:
            return L("Write in \(s.title) to \(n), without sending", "In \(s.title) an \(n) schreiben, ohne abzuschicken") + ":\n\(t)"
        case .sendMessage(let n, let h, let t, _): return L("Send message to \(n)", "Nachricht senden an \(n)") + (n == h ? "" : " (\(h))") + ":\n\(t)"
        case .fakeSleep: return L("Start Fake Sleep (black screen, Mac stays awake)", "Fake Sleep starten (Bildschirm schwarz, Mac bleibt wach)")
        case .showTimers: return L("Show timers", "Timer anzeigen")
        case .cancelTimers(let s): return L("Stop timer", "Timer stoppen") + (s.map { ": \(Action.duration($0))" } ?? L(" (all)", " (alle)"))
        case .createNote(let t): return L("Create note:", "Notiz erstellen:") + "\n\(t)"
        case .trashFile(let f, let n): return L("Move file to the Trash", "Datei in den Papierkorb legen") + ": ~/\(f)/\(n)"
        case .runShortcut(let n): return L("Run shortcut: \(n)", "Kurzbefehl ausführen: \(n)")
        case .runAppleScript(let s): return L("Run AppleScript:", "AppleScript ausführen:") + "\n\(s)"
        case .click(let e): return L("Click: ", "Klicken: ") + e.describe
        case .setValue(let e, let t): return L("Fill in \(e.describe): \(t)", "In \(e.describe) eintragen: \(t)")
        case .typeText(let t, let e): return L("Type in \(e.app): \(t)", "Tippen in \(e.app): \(t)")
        case .pressKey(let k, let e): return L("Press \(k) in \(e.app)", "Taste \(k) in \(e.app)")
        case .scroll(let down, let app): return L("Scroll \(down ? "down" : "up") in \(app)", "In \(app) nach \(down ? "unten" : "oben") scrollen")
        case .menu(let p, let app): return L("Menu in ", "Menü in ") + "\(app): \(p.joined(separator: " › "))"
        }
    }
}

extension Action {
    /// Für das Protokoll: nur Art und App. `summary` ist für die Nachfrage da und enthält Texte, Namen und Nummern.
    /// `done`: Erst dann steht fest, dass der genannte Name wirklich eine App ist und nicht beliebiger Text der KI.
    func logSummary(done: Bool) -> LogText {
        switch self {
        case .openApp(let name): return done ? "open app \(app: name)" : "open app"
        case .openURL(_, let browser?) where done: return "open website in \(app: browser)"
        case .openURL: return "open website"
        case .setVolume, .changeVolume: return "volume"
        case .mute: return "mute"
        case .darkMode: return "dark mode"
        case .createNote: return "create note"
        case .deleteNote: return "delete note"
        case .setTimer: return "set timer"
        case .showTimers: return "show timers"
        case .cancelTimers: return "stop timer"
        case .call(_, _, let video): return video ? "FaceTime video call" : "FaceTime audio call"
        case .sendMessage(_, _, _, let service): return "message in \(app: (service ?? .messages).title)"
        case .fakeSleep: return "fake sleep"
        case .trashFile: return "file to trash"
        case .runShortcut: return "run shortcut"
        case .runAppleScript: return "run AppleScript"
        case .click(let e): return "click in \(app: e.app)"
        case .setValue(let e, _): return "fill in field in \(app: e.app)"
        case .typeText(_, let e): return "type in \(app: e.app)"
        case .pressKey(_, let e): return "press key in \(app: e.app)"
        case .menu(_, let app): return "menu in \(app: app)"
        case .scroll(_, let app): return "scroll in \(app: app)"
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
        let kind = role.isEmpty ? "Element" : role
        return L("\(kind) “\(label.isEmpty ? "no label" : label)” in \(app)", "\(kind) „\(label.isEmpty ? "ohne Beschriftung" : label)“ in \(app)")
    }
}
