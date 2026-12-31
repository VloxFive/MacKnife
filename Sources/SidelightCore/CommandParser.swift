import Foundation

/// Erkennt einfache Befehle ohne KI. Im Zweifel `nil`, dann übernimmt die KI.
public struct CommandParser: Sendable {
    /// Schlüssel: kleingeschriebener Name, Wert: Name der App.
    let apps: [String: String]

    public init(appNames: [String: String]) {
        var all = appNames
        let aliases = ["notizen": "notes", "einstellungen": "system settings", "systemeinstellungen": "system settings",
                       "settings": "system settings", "system preferences": "system settings",
                       "rechner": "calculator", "kalender": "calendar", "nachrichten": "messages", "karten": "maps",
                       "erinnerungen": "reminders", "musik": "music", "fotos": "photos", "kontakte": "contacts",
                       "vorschau": "preview", "chrome": "google chrome", "vs code": "visual studio code", "what's app": "whatsapp"]
        for (alias, real) in aliases where all[alias] == nil { all[alias] = all[real] }
        apps = all
    }

    static var sites: [String: String] { ["youtube": "youtube.com", "google": "google.com", "gmail": "mail.google.com", "github": "github.com",
                        "wikipedia": L("en.wikipedia.org", "de.wikipedia.org"), "amazon": "amazon.de", "netflix": "netflix.com", "twitch": "twitch.tv",
                        "instagram": "instagram.com", "reddit": "reddit.com", "claude": "claude.ai"] }
    static let folders = ["schreibtisch": "Desktop", "desktop": "Desktop", "downloads": "Downloads", "download-ordner": "Downloads",
                          "dokumenten": "Documents", "dokumente": "Documents", "documents": "Documents"]

    public func parse(_ input: String) -> [Action]? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while let c = text.last, ".!?".contains(c) { text.removeLast() }
        text = strip(text, "^(bitte|please|hey|ok|okay),? ")
        text = strip(text, ",? (bitte|please)$")
        guard !text.isEmpty else { return nil }

        // Vom ungekürzten Text: Satzzeichen und „bitte“ am Ende gehören zur Nachricht.
        if let a = message(input.trimmingCharacters(in: .whitespacesAndNewlines)) { return [a] }
        // Ganze Sätze zuerst: Diese dürfen "und" enthalten. Deutsch und Englisch gelten immer beide.
        if let a = note(text) ?? trash(text) ?? timer(text) { return [a] }

        let parts = split(text, " und dann | und | dann |, dann | and then | and | then |, then ")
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
        if let a = timer(s) ?? call(s) { return a }
        // „Öffne FakeSleep“ meint die eigenständige App.
        if match(s, "^(?:starte?|start|mach(?:e)?|activate|aktiviere?)? ?(?:den |the )?fake[ -]?sleep(?: (?:starten|start|an|ein|on|aktivieren|einschalten))?$") != nil { return .fakeSleep }
        if let g = match(s, "^(?:mach(?:e)? |schalte? |stell(?:e)? )?(?:den |die |das )?(?:dark ?mode|dunkelmodus|dunklen modus) (an|ein|aus)(?:schalten|machen)?$") {
            return .darkMode(g[0].lowercased() != "aus")
        }
        if let g = match(s, "^(?:turn |switch |set )?(?:the )?dark ?mode (?:to )?(on|off)$") ?? match(s, "^(?:turn|switch) (on|off) (?:the )?dark ?mode$")
            ?? match(s, "^(enable|activate|disable|deactivate) (?:the )?dark ?mode$") {
            return .darkMode(["on", "enable", "activate"].contains(g[0].lowercased()))
        }
        if let g = match(s, "^(?:mach(?:e)? |stell(?:e)? |setz(?:e)? )?(?:die )?lautstärke (?:auf )?(\\d{1,3}) ?(?:%|prozent)?(?: stellen| setzen)?$"), let v = Int(g[0]), v <= 100 {
            return .setVolume(v)
        }
        if let g = match(s, "^(?:(?:set|turn|change|put) )?(?:the )?volume (?:(?:up |down )?to |at )?(\\d{1,3}) ?(?:%|percent)?$"), let v = Int(g[0]), v <= 100 {
            return .setVolume(v)
        }
        let more = "(?: a (?:bit|little))?$", make = "^(?:(?:make|turn) it )?(?:a (?:bit|little) )?"
        for (up, word) in [(true, "louder"), (false, "(?:quieter|softer)")] {
            let way = up ? "up" : "down"
            if match(s, make + word + "$") != nil || match(s, "^turn it \(way)" + more) != nil
                || match(s, "^(?:turn )?(?:the )?(?:volume|sound) \(way)" + more) != nil
                || match(s, "^turn \(way) (?:the )?(?:volume|sound)" + more) != nil { return .changeVolume(up ? 10 : -10) }
        }
        if match(s, "^(?:mute(?: (?:the |my )?(?:sound|volume|audio|mac))?|(?:turn )?(?:the )?sound off|turn off (?:the )?sound)$") != nil { return .mute(true) }
        if match(s, "^(?:unmute(?: (?:the |my )?(?:sound|volume|audio|mac))?|(?:turn )?(?:the )?sound (?:back )?on|turn on (?:the )?sound)$") != nil { return .mute(false) }
        if match(s, "^(?:mach(?:e)? )?(?:etwas |ein bisschen )?lauter$") != nil { return .changeVolume(10) }
        if match(s, "^(?:mach(?:e)? )?(?:etwas |ein bisschen )?leiser$") != nil { return .changeVolume(-10) }
        if match(s, "^(?:ton aus|stumm|stummschalten|mach(?:e)? (?:den )?ton aus|schalte? (?:den )?ton (?:aus|stumm))$") != nil { return .mute(true) }
        if match(s, "^(?:ton an|mach(?:e)? (?:den )?ton (?:wieder )?an|stummschaltung aus)$") != nil { return .mute(false) }

        if let g = match(s, "^(?:geh(?:e)?|surf(?:e)?|navigiere) (?:auf|zu|nach) (.+)$") ?? match(s, "^(?:(?:go|navigate|browse) to|visit) (.+)$") { return website(g[0]) }
        if let g = match(s, "^(?:öffne|starte?|mach(?:e)?) (?:mir )?(?:die (?:app|seite|website|webseite) )?(.+?)(?: auf)?$") {
            if let a = apps[g[0].lowercased()].map(Action.openApp) ?? website(g[0]) { return a }
        }
        if let g = match(s, "^(?:open|launch|start|run)(?: up)? (?:the |my )?(?:(?:app|site|website|page) )?(.+?)(?: app)?$") {
            return apps[g[0].lowercased()].map(Action.openApp) ?? website(g[0])
        }
        return nil
    }

    /// Nur mit Doppelpunkt: „Schreib Mama, dass ich später komme“ muss die KI erst umformulieren.
    private func message(_ input: String) -> Action? {
        var s = input, service: Messenger?
        // Den Dienst nur vor dem Doppelpunkt suchen: „Schreib Max: Bist du auf Discord?“ meint ihn nicht.
        if let colon = s.firstIndex(of: ":") {
            var head = String(s[..<colon])
            if let g = match(head, "\\b(imessage|sms)\\b") { service = Messenger(named: g[0]) }
            for pattern in ["(?:^| )(?:auf|in|bei|über|per|via|mit|on|with|using) (discord|root|imessage|sms)(?= |$)", "\\b(discord|root)[ -](?=(?:nachricht|message)\\b)"] {
                guard let g = match(head, pattern) else { continue }
                service = Messenger(named: g[0])
                head = head.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
            }
            if service != nil {
                head = head.replacingOccurrences(of: " (?:eine?|an?) (?:neue |new )?(?:nachricht|message) *$", with: "", options: [.regularExpression, .caseInsensitive])
                    .replacingOccurrences(of: " +", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
                s = head + s[colon...]
            }
        }
        let verb = "(?:schreibe?|sende?|schicke?|send|text|message|write)"
        let to = "(?:(?:(?:eine? |a )?(?:neue |new )?(?:nachricht|message|imessage|sms|text) )?(?:an |to )|(?:(?:eine? |a )?(?:nachricht|imessage|sms) ))?"
        guard let g = match(s, "^(?:(?:bitte|please),? )?(?:\(verb) \(to)|(?:nachricht|message|imessage|sms) (?:an |to )?)([^:\\n]{1,60}?) ?: ?([\\s\\S]+)$") else { return nil }
        // „Schreib eine Mail an Max: …“ oder „Schreib Notiz: …“ ist etwas anderes.
        guard match(g[0], "\\b(?:notiz|note|e-?mail|mail|brief|letter|text|gedicht|poem|liste|list|whatsapp|discord|slack|telegram|signal|und|and|eine?n?|an?|me|mir|in|auf|on|via|über|per)\\b") == nil,
              g[0].split(separator: " ").count <= 4 else { return nil }
        return .sendMessage(name: g[0], handle: "", text: g[1], service: service)
    }

    private func call(_ s: String) -> Action? {
        var name = "", video = false
        if let g = match(s, "^rufe? (.+?)(?: (?:per|mit|über) (facetime(?:[ -]?video|[ -]?audio)?|video))? an$") {
            name = g[0]
            video = !g[1].isEmpty && !g[1].lowercased().hasSuffix("audio")
        } else if let g = match(s, "^(?:(?:starte?|mache?|make) )?(?:einen? |an? )?(facetime(?:[ -]?audio|[ -]?video)?|video[ -]?(?:anruf|call)|audio[ -]?anruf|anruf)(?:[ -](?:anruf|call))?(?: (?:mit|an|bei|zu|with|to))? (.+)$") {
            name = g[1]
            let kind = g[0].lowercased()
            video = !kind.contains("audio") && kind != "anruf"
        } else if let g = match(s, "^(?:call|phone) (.+?)(?: (?:on|via|over|using|with) (facetime(?:[ -]?video|[ -]?audio)?|video))?$"),
                  // „Call a taxi“ oder „call Mom when I’m home“ versteht nur die KI.
                  match(g[0], "^(?:an?|the|my|me|it|off|for|back|him|her|them|us|in)\\b|\\b(?:at|when|if|about|tomorrow|later|because|that)\\b") == nil {
            name = g[0]
            video = !g[1].isEmpty && !g[1].lowercased().hasSuffix("audio")
        }
        // „FaceTime öffnen“ meint die App.
        guard !name.isEmpty, !["öffnen", "starten", "auf", "beenden", "schließen", "an", "open", "start", "close", "quit"].contains(name.lowercased()) else { return nil }
        return .call(name: name, handle: "", video: video)
    }

    private static let numbers = ["ein": 1, "eine": 1, "einen": 1, "einer": 1, "zwei": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6, "sieben": 7,
                                  "acht": 8, "neun": 9, "zehn": 10, "elf": 11, "zwölf": 12, "fünfzehn": 15, "zwanzig": 20, "dreißig": 30,
                                  "vierzig": 40, "fünfundvierzig": 45, "fünfzig": 50, "sechzig": 60,
                                  "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
                                  "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "thirty": 30,
                                  "forty": 40, "fifty": 50, "sixty": 60]
    private static let number = "(?:\\d{1,4}|" + numbers.keys.sorted { $0.count > $1.count }.joined(separator: "|") + ")"
    private static let part = "(?:(?:eine )?(?:halbe|viertel|dreiviertel) ?stunde|\\b\(number)[ -]?(?:stunden?|std|hours?|hrs?|h|minuten?|minutes?|mins?|sekunden?|seconds?|sek|secs?|s)\\b)"
    private static let span = "\(part)(?:(?:,? und |,? and |, | )\(part))*"

    /// „half an hour“ und „twenty-five“ in die Form bringen, die `seconds` versteht.
    private func plain(_ s: String) -> String {
        var s = s
        for (pattern, with) in [("\\ban? hour and a half\\b", "90 minutes"), ("\\ban? minute and a half\\b", "90 seconds"),
                                ("\\b(?:a )?half (?:an? )?hour\\b", "30 minutes"), ("\\bhalf a minute\\b", "30 seconds"),
                                ("\\b(?:a )?quarter (?:of an )?hour\\b", "15 minutes")] {
            s = s.replacingOccurrences(of: pattern, with: with, options: [.regularExpression, .caseInsensitive])
        }
        if let g = match(s, "\\b(twenty|thirty|forty|fifty)[ -](one|two|three|four|five|six|seven|eight|nine)\\b"),
           let tens = Self.numbers[g[0].lowercased()], let ones = Self.numbers[g[1].lowercased()] {
            s = s.replacingOccurrences(of: "\(g[0])[ -]\(g[1])", with: "\(tens + ones)", options: .regularExpression)
        }
        return s
    }

    private func timer(_ input: String) -> Action? {
        let s = plain(input)
        if match(s, "^(?:(?:show|list)(?: me)? )?(?:all )?(?:the |my )?timers?$") != nil
            || match(s, "^(?:which|what) timers (?:are (?:running|active|there|set)|do i have)$") != nil
            || match(s, "^how (?:long|much time)(?: is)? left(?: on (?:the|my) timers?)?$") != nil { return .showTimers }
        let one = "(?:all )?(?:the |my )?(?:(\(Self.span))[ -]?timers?|timers?(?: (?:with |for |of )?(\(Self.span)))?)"
        if let g = match(s, "^(?:stop|cancel|delete|remove|end|clear|turn off) \(one)$") ?? match(s, "^\(one) (?:stop|cancel|delete|off)$") {
            let span = g[0] + g[1]
            return .cancelTimers(seconds: span.isEmpty ? nil : Self.seconds(span))
        }
        let begin = "^(?:(?:set|start|create|make)(?: me)? )?(?:up )?(?:another |an? |the )?(?:new )?"
        if let g = match(s, begin + "timer (?:for |of |to )?(\(Self.span)|\\d{1,4})$") ?? match(s, begin + "(\(Self.span))[ -]?timer$") {
            let seconds = Int(g[0]).map { $0 * 60 } ?? Self.seconds(g[0])
            return (1...86_400).contains(seconds) ? .setTimer(seconds: seconds) : nil
        }
        if match(s, "^(?:(?:zeige?) (?:mir )?(?:die |alle |meine )?timer(?: an)?|(?:die |alle |meine )?timer(?: anzeigen)?|welche timer (?:laufen|gibt es)|wie lange (?:noch|(?:läuft|geht|dauert) (?:der |mein )?timer(?: noch)?))$") != nil {
            return .showTimers
        }
        let which = "(?:den |die |alle )?(?:(\(Self.span))[ -]?timer|timer(?: (?:mit |auf |von |für )?(\(Self.span)))?)"
        if let g = match(s, "^(?:stopp?e?|lösche?|brich|beende) \(which)(?: ab)?$")
            ?? match(s, "^\(which) (?:stoppen|stopp|stop|aus|abbrechen|löschen|beenden)$") {
            let span = g[0] + g[1]
            return .cancelTimers(seconds: span.isEmpty ? nil : Self.seconds(span))
        }
        let verb = "(?:(?:stelle?|starte?|setze?|mache?) )?(?:mir )?(?:bitte )?(?:einen |den |ein )?"
        let end = "(?: stellen| starten| setzen| ein)?$"
        // Ohne Einheit sind Minuten gemeint.
        guard let g = match(s, "^\(verb)timer (?:auf |für |von |to )?(\(Self.span)|\\d{1,4})\(end)")
                ?? match(s, "^\(verb)(\(Self.span))[ -]?timer\(end)") else { return nil }
        let seconds = Int(g[0]).map { $0 * 60 } ?? Self.seconds(g[0])
        return (1...86_400).contains(seconds) ? .setTimer(seconds: seconds) : nil
    }

    private static func seconds(_ span: String) -> Int {
        var total = 0, count = 0
        for word in span.lowercased().split(whereSeparator: { " ,-".contains($0) }).map(String.init) {
            let digits = word.prefix(while: \.isNumber)
            let unit = String(word.dropFirst(digits.count))
            if let n = Int(digits) { count = n }
            if let n = numbers[unit] { count = n }
            else if unit.hasPrefix("halbe") { total += 1800; count = 0 }
            else if unit.hasPrefix("dreiviertel") { total += 2700; count = 0 }
            else if unit.hasPrefix("viertel") { total += 900; count = 0 }
            else if unit.hasPrefix("st") || unit.hasPrefix("h") { total += count * 3600; count = 0 }
            else if unit.hasPrefix("m") { total += count * 60; count = 0 }
            else if unit.hasPrefix("s") { total += count; count = 0 }
        }
        return total
    }

    private func website(_ raw: String) -> Action? {
        let name = raw.lowercased()
        let host = Self.sites[name] ?? name
        guard host.range(of: "^(https?://)?[a-z0-9äöü-]+(\\.[a-z0-9-]+)*\\.(com|de|org|net|io|ai|tv|at|ch|app|dev|eu|info|gg|co)(/\\S*)?$", options: .regularExpression) != nil,
              let url = URL(string: host.hasPrefix("http") ? host : "https://" + host) else { return nil }
        return .openURL(url, browser: nil)
    }

    private func note(_ s: String) -> Action? {
        if let g = match(s, "^(?:(?:create|make|write|add|take)(?: me)? )?(?:an? )?(?:new )?note(?: (with)| saying| that says|:) (.+)$") {
            guard !g[0].isEmpty else { return .createNote(g[1]) }
            // „with a poem about …“ braucht die KI.
            if match(g[1], "^(?:an?|the|all|my|some) .*$") != nil || g[1].lowercased().contains("summar") { return nil }
            return .createNote(split(g[1], ", and |, | and ").joined(separator: "\n"))
        }
        guard let g = match(s, "^(?:erstell(?:e)?|mach(?:e)?|schreib(?:e)?|neue)(?: mir)? (?:eine )?(?:neue )?notiz (?:mit )?(.+)$") else { return nil }
        let body = g[0]
        // Umschreibungen ("mit einem Gedicht über …") braucht die KI.
        if match(body, "^(?:einem|einer|dem|den|der|allen|meinen|meiner) .*$") != nil || body.lowercased().contains("zusammenfass") { return nil }
        return .createNote(split(body, ", und |, | und ").joined(separator: "\n"))
    }

    private func trash(_ s: String) -> Action? {
        guard let g = match(s, "^(?:lösch(?:e)?|entfern(?:e)?) (?:bitte )?(?:die |meine )?(?:datei )?(\\S+\\.\\w{1,8}) (?:auf|in|im|aus) (?:dem |den |meinem |meinen |der )?(\\S+?)(?:-ordner| ordner)?$")
                ?? match(s, "^(?:delete|remove|trash) (?:the |my )?(?:file )?(\\S+\\.\\w{1,8}) (?:on|from|in) (?:the |my )?(\\S+?)(?: folder)?$")
                ?? match(s, "^move (?:the |my )?(?:file )?(\\S+\\.\\w{1,8}) (?:on|from|in) (?:the |my )?(\\S+?)(?: folder)? to (?:the )?(?:trash|bin)$"),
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
