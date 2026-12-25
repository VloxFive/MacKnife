import Foundation

/// Erkennt einfache Befehle ohne KI. Im Zweifel `nil`, dann übernimmt die KI.
public struct CommandParser: Sendable {
    /// Schlüssel: kleingeschriebener Name, Wert: Name der App.
    let apps: [String: String]

    public init(appNames: [String: String]) {
        var all = appNames
        let aliases = ["notizen": "notes", "einstellungen": "system settings", "systemeinstellungen": "system settings",
                       "rechner": "calculator", "kalender": "calendar", "nachrichten": "messages", "karten": "maps",
                       "erinnerungen": "reminders", "musik": "music", "fotos": "photos", "kontakte": "contacts",
                       "vorschau": "preview", "chrome": "google chrome", "vs code": "visual studio code", "what's app": "whatsapp"]
        for (alias, real) in aliases where all[alias] == nil { all[alias] = all[real] }
        apps = all
    }

    static let sites = ["youtube": "youtube.com", "google": "google.com", "gmail": "mail.google.com", "github": "github.com",
                        "wikipedia": "de.wikipedia.org", "amazon": "amazon.de", "netflix": "netflix.com", "twitch": "twitch.tv",
                        "instagram": "instagram.com", "reddit": "reddit.com", "claude": "claude.ai"]
    static let folders = ["schreibtisch": "Desktop", "desktop": "Desktop", "downloads": "Downloads", "download-ordner": "Downloads",
                          "dokumenten": "Documents", "dokumente": "Documents"]

    public func parse(_ input: String) -> [Action]? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while let c = text.last, ".!?".contains(c) { text.removeLast() }
        text = strip(text, "^(bitte|hey|ok|okay),? ")
        text = strip(text, ",? bitte$")
        guard !text.isEmpty else { return nil }

        // Ganze Sätze zuerst: Diese dürfen "und" enthalten.
        if let a = note(text) ?? trash(text) { return [a] }

        let parts = split(text, " und dann | und | dann |, dann ")
        var actions: [Action] = []
        for part in parts {
            guard let a = single(part) else { return nil }
            // "Öffne Safari und geh auf YouTube" -> Website direkt in Safari öffnen.
            if case .openURL(let url, nil) = a, case .openApp(let app)? = actions.last, Self.isBrowser(app) {
                actions[actions.count - 1] = .openURL(url, browser: app)
            } else {
                actions.append(a)
            }
        }
        return actions
    }

    static func isBrowser(_ app: String) -> Bool { ["safari", "google chrome", "firefox", "arc", "microsoft edge", "brave browser"].contains(app.lowercased()) }

    private func single(_ s: String) -> Action? {
        if let g = match(s, "^(?:mach(?:e)? |schalte? |stell(?:e)? )?(?:den |die |das )?(?:dark ?mode|dunkelmodus|dunklen modus) (an|ein|aus)(?:schalten|machen)?$") {
            return .darkMode(g[0].lowercased() != "aus")
        }
        if let g = match(s, "^(?:mach(?:e)? |stell(?:e)? |setz(?:e)? )?(?:die )?lautstärke (?:auf )?(\\d{1,3}) ?(?:%|prozent)?(?: stellen| setzen)?$"), let v = Int(g[0]), v <= 100 {
            return .setVolume(v)
        }
        if match(s, "^(?:mach(?:e)? )?(?:etwas |ein bisschen )?lauter$") != nil { return .changeVolume(10) }
        if match(s, "^(?:mach(?:e)? )?(?:etwas |ein bisschen )?leiser$") != nil { return .changeVolume(-10) }
        if match(s, "^(?:ton aus|stumm|stummschalten|mach(?:e)? (?:den )?ton aus|schalte? (?:den )?ton (?:aus|stumm))$") != nil { return .mute(true) }
        if match(s, "^(?:ton an|mach(?:e)? (?:den )?ton (?:wieder )?an|stummschaltung aus)$") != nil { return .mute(false) }

        if let g = match(s, "^(?:geh(?:e)?|surf(?:e)?|navigiere) (?:auf|zu|nach) (.+)$") { return website(g[0]) }
        if let g = match(s, "^(?:öffne|starte?|mach(?:e)?) (?:mir )?(?:die (?:app|seite|website|webseite) )?(.+?)(?: auf)?$") {
            if let app = apps[g[0].lowercased()] { return .openApp(app) }
            return website(g[0])
        }
        return nil
    }

    private func website(_ raw: String) -> Action? {
        let name = raw.lowercased()
        let host = Self.sites[name] ?? name
        guard host.range(of: "^(https?://)?[a-z0-9äöü-]+(\\.[a-z0-9-]+)*\\.(com|de|org|net|io|ai|tv|at|ch|app|dev|eu|info|gg|co)(/\\S*)?$", options: .regularExpression) != nil,
              let url = URL(string: host.hasPrefix("http") ? host : "https://" + host) else { return nil }
        return .openURL(url, browser: nil)
    }

    private func note(_ s: String) -> Action? {
        guard let g = match(s, "^(?:erstell(?:e)?|mach(?:e)?|schreib(?:e)?|neue)(?: mir)? (?:eine )?(?:neue )?notiz (?:mit )?(.+)$") else { return nil }
        let body = g[0]
        // Umschreibungen ("mit einem Gedicht über …") braucht die KI.
        if match(body, "^(?:einem|einer|dem|den|der|allen|meinen|meiner) .*$") != nil || body.lowercased().contains("zusammenfass") { return nil }
        return .createNote(split(body, ", und |, | und ").joined(separator: "\n"))
    }

    private func trash(_ s: String) -> Action? {
        guard let g = match(s, "^(?:lösch(?:e)?|entfern(?:e)?) (?:bitte )?(?:die |meine )?(?:datei )?(\\S+\\.\\w{1,8}) (?:auf|in|im|aus) (?:dem |den |meinem |meinen |der )?(\\S+?)(?:-ordner| ordner)?$"),
              let folder = Self.folders[g[1].lowercased()], !g[0].contains("/"), !g[0].hasPrefix(".") else { return nil }
        return .trashFile(folder: folder, name: g[0])
    }

    private func match(_ s: String, _ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
    }
    private func strip(_ s: String, _ pattern: String) -> String {
        s.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
    }
    private func split(_ s: String, _ pattern: String) -> [String] {
        s.replacingOccurrences(of: pattern, with: "\u{1}", options: [.regularExpression, .caseInsensitive])
            .split(separator: "\u{1}").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
