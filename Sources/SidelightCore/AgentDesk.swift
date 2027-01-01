import Foundation

/// KI-Programme auf diesem Mac, die MacKnife fragen können.
public enum AgentService: String, Codable, CaseIterable, Sendable {
    case claude, codex
    public var title: String { self == .claude ? "Claude Code" : "Codex" }
}

/// Eine Rückfrage von Claude Code oder Codex. Kommt über deren offizielle Hooks.
public struct AgentRequest: Identifiable {
    public struct Question: Equatable, Sendable {
        public var text: String, header: String, options: [Option], multiple: Bool
        public struct Option: Equatable, Sendable { public var label: String, detail: String }
    }
    public enum Kind: Equatable, Sendable {
        /// Werkzeug und was genau es tun will.
        case permission(tool: String, detail: String)
        case questions([Question])
        case plan(String)
    }
    public let id: UUID
    public let service: AgentService
    public let session: String
    /// Name des Projektordners.
    public let project: String
    public let kind: Kind
    public let date: Date
    let input: JSON

    /// nil bei allem, was keine Antwort braucht.
    public init?(service: AgentService, _ event: JSON, now: Date = Date()) {
        guard event["hook_event_name"] as? String == "PermissionRequest", let tool = event["tool_name"] as? String else { return nil }
        id = UUID(); date = now; self.service = service
        session = event["session_id"] as? String ?? ""
        project = ((event["cwd"] as? String ?? "") as NSString).lastPathComponent
        input = event["tool_input"] as? JSON ?? [:]
        switch tool {
        case "AskUserQuestion":
            let list = (input["questions"] as? [JSON] ?? []).compactMap { q -> Question? in
                guard let text = q["question"] as? String else { return nil }
                let options = (q["options"] as? [JSON] ?? []).compactMap { o in (o["label"] as? String).map { Question.Option(label: $0, detail: o["description"] as? String ?? "") } }
                return Question(text: text, header: q["header"] as? String ?? "", options: options, multiple: q["multiSelect"] as? Bool ?? false)
            }
            guard !list.isEmpty else { return nil }
            kind = .questions(list)
        case "ExitPlanMode":
            kind = .plan(input["plan"] as? String ?? L("The plan is shown in Claude Code.", "Der Plan steht in Claude Code."))
        default:
            kind = .permission(tool: tool, detail: Self.detail(tool, input))
        }
    }

    /// Alles, was freigegeben wird, muss sichtbar sein: nie kürzen, ohne es zu sagen.
    static func detail(_ tool: String, _ input: JSON) -> String {
        if let command = input["command"] as? String { return command }
        if let path = input["file_path"] as? String ?? input["notebook_path"] as? String {
            let new = input["content"] as? String ?? input["new_string"] as? String ?? input["new_source"] as? String
            return path + (new.map { "\n\n" + $0 } ?? "")
        }
        if let url = input["url"] as? String { return url }
        guard !input.isEmpty, let data = try? JSONSerialization.data(withJSONObject: input, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private func answer(_ decision: JSON) -> JSON {
        ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision] as JSON]
    }
    public func allow() -> JSON {
        // Claude verlangt beim Plan die Eingabe zurück, Codex lehnt eine solche Antwort ab.
        if case .plan = kind { return answer(["behavior": "allow", "updatedInput": input]) }
        return answer(["behavior": "allow"])
    }
    public func deny() -> JSON { answer(["behavior": "deny", "message": "The user declined this in MacKnife."]) }

    /// `choices`: Frage → gewählte oder selbst geschriebene Antworten. nil, solange etwas fehlt.
    public func reply(_ choices: [String: [String]]) -> JSON? {
        guard case .questions(let questions) = kind else { return nil }
        var answers: [String: String] = [:]
        for q in questions {
            guard let chosen = choices[q.text]?.filter({ !$0.isEmpty }), !chosen.isEmpty else { return nil }
            answers[q.text] = chosen.joined(separator: ", ")
        }
        var new = input
        new["answers"] = answers
        return answer(["behavior": "allow", "updatedInput": new])
    }
}

/// Was die KI-Programme gerade tun. Ohne Texte: nur Sitzung, Ordnername und Zustand.
public enum AgentEvent: Equatable, Sendable {
    case working(session: String, project: String), done(session: String, project: String), ended(session: String)
    public init?(_ event: JSON) {
        let session = event["session_id"] as? String ?? "", project = ((event["cwd"] as? String ?? "") as NSString).lastPathComponent
        switch event["hook_event_name"] as? String {
        case "UserPromptSubmit": self = .working(session: session, project: project)
        case "Stop": self = .done(session: session, project: project)
        case "SessionEnd", "Interrupt": self = .ended(session: session)
        default: return nil
        }
    }
    /// Der Hook bekommt auch Aufträge und Antworten. Weitergereicht wird nur, was MacKnife zeigt.
    public static func slim(_ event: JSON) -> JSON {
        let keep = event["hook_event_name"] as? String == "PermissionRequest" ? ["session_id", "cwd", "hook_event_name", "tool_name", "tool_input"] : ["session_id", "cwd", "hook_event_name"]
        return event.filter { keep.contains($0.key) }
    }
}

/// Trägt die Hooks in die Einstellungen von Claude Code oder Codex ein und wieder aus. Alles andere bleibt unverändert.
public enum HookSetup {
    static let mark = "--agent-hook"
    public static func events(_ service: AgentService) -> [String] {
        service == .claude ? ["PermissionRequest", "UserPromptSubmit", "Stop", "SessionEnd"] : ["PermissionRequest", "UserPromptSubmit", "Stop"]
    }
    /// So lange darf man überlegen. Claude zeigt währenddessen auch seine eigene Nachfrage.
    public static let wait = 3600

    public static func isInstalled(_ settings: JSON) -> Bool {
        (settings["hooks"] as? JSON ?? [:]).values.contains { ($0 as? [JSON] ?? []).contains(where: isOurs) }
    }
    private static func isOurs(_ group: JSON) -> Bool {
        (group["hooks"] as? [JSON] ?? []).contains { ($0["command"] as? String)?.contains(mark) == true }
    }
    public static func install(_ service: AgentService, binary: String, into settings: JSON) -> JSON {
        var settings = remove(from: settings)
        var hooks = settings["hooks"] as? JSON ?? [:]
        let path = "'" + binary.replacingOccurrences(of: "'", with: "'\\''") + "'"
        for event in events(service) {
            // Fehlt die App (gelöscht oder verschoben), darf der Hook die KI nicht stören.
            let command = "[ ! -x \(path) ] || \(path) \(mark) \(service.rawValue)"
            let hook: JSON = ["type": "command", "command": command, "timeout": event == "PermissionRequest" ? wait : 5]
            var group: JSON = ["hooks": [hook]]
            if event == "PermissionRequest" { group["matcher"] = service == .claude ? "*" : ".*" }
            hooks[event] = (hooks[event] as? [JSON] ?? []) + [group]
        }
        settings["hooks"] = hooks
        return settings
    }
    public static func remove(from settings: JSON) -> JSON {
        guard var hooks = settings["hooks"] as? JSON else { return settings }
        var settings = settings
        for (event, value) in hooks {
            guard let groups = value as? [JSON], groups.contains(where: isOurs) else { continue }
            let rest = groups.filter { !isOurs($0) }
            hooks[event] = rest.isEmpty ? nil : rest
        }
        settings["hooks"] = hooks.isEmpty ? nil : hooks
        return settings
    }
}

/// Ein Kontingent: wie viel davon verbraucht ist und wann es neu beginnt.
public struct UsageLimit: Equatable, Sendable, Identifiable {
    public var name: String
    /// 0 bis 1.
    public var used: Double
    public var reset: String?
    public var id: String { name }
    public init(name: String, used: Double, reset: String? = nil) { self.name = name; self.used = used; self.reset = reset }
}

public enum UsageParser {
    /// Antwort von `claude -p "/usage"`, z. B. „Current session: 49% used · … · resets Jan 1 at 4:20am (Europe/Vienna)“.
    public static func claude(_ text: String, now: Date = Date()) -> [UsageLimit] {
        text.components(separatedBy: "\n").compactMap { line in
            guard let m = line.wholeMatch(of: #/\s*(Current [^:]+):\s*(\d+(?:\.\d+)?)% used(.*)/#), let percent = Double(m.2) else { return nil }
            let raw = String(m.1)
            let reset = String(m.3).firstMatch(of: #/resets ([^·(]+)(?:\(([^)]+)\))?/#).map { r in
                let text = String(r.1).trimmingCharacters(in: .whitespaces)
                return date(text, zone: r.2.map(String.init), now: now).map(moment) ?? text
            }
            return UsageLimit(name: name(raw), used: min(1, percent / 100), reset: reset)
        }
    }
    /// „Jan 1 at 4:20am“, „Jan 5 at 7am“ oder nur „4:20am“. Ohne Jahr, gemeint ist das nächste Mal.
    static func date(_ text: String, zone: String?, now: Date) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone.flatMap(TimeZone.init(identifier:)) ?? .current
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = calendar; f.timeZone = calendar.timeZone
        for (format, day) in [("MMM d 'at' h:mma", true), ("MMM d 'at' ha", true), ("h:mma", false), ("ha", false)] {
            f.dateFormat = format
            guard let found = f.date(from: text) else { continue }
            let parts = calendar.dateComponents(day ? [.month, .day, .hour, .minute] : [.hour, .minute], from: found)
            // Kurz Vergangenes nicht gleich auf das nächste Jahr schieben.
            return calendar.nextDate(after: now.addingTimeInterval(-3600), matching: parts, matchingPolicy: .nextTime)
        }
        return nil
    }
    private static func name(_ raw: String) -> String {
        if raw == "Current session" { return L("5 hours", "5 Stunden") }
        if raw == "Current week (all models)" { return L("Week", "Woche") }
        if let m = raw.wholeMatch(of: #/Current week \((.+)\)/#) { return L("Week, \(String(m.1))", "Woche, \(String(m.1))") }
        return raw.replacingOccurrences(of: "Current ", with: "")
    }

    /// Antwort von `account/rateLimits/read` des Codex-App-Servers.
    public static func codex(_ result: JSON) -> [UsageLimit] {
        let limits = result["rateLimits"] as? JSON ?? result
        return ["primary", "secondary"].compactMap { key in
            guard let w = limits[key] as? JSON, let percent = (w["usedPercent"] as? NSNumber)?.doubleValue else { return nil }
            let minutes = (w["windowDurationMins"] as? NSNumber)?.intValue
            let reset = (w["resetsAt"] as? NSNumber).map { moment(Date(timeIntervalSince1970: $0.doubleValue)) }
            return UsageLimit(name: minutes.map(window) ?? key, used: min(1, max(0, percent / 100)), reset: reset)
        }
    }
    static func window(_ minutes: Int) -> String {
        if minutes == 10_080 { return L("Week", "Woche") }
        return minutes >= 1440 ? L("\(minutes / 1440) days", "\(minutes / 1440) Tage") : minutes >= 60 ? L("\(minutes / 60) hours", "\(minutes / 60) Stunden") : L("\(minutes) minutes", "\(minutes) Minuten")
    }
    static func moment(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: AppLanguage.current.locale))
    }

    /// Limits, die ein Anbieter mit jeder Antwort mitschickt. Andere schicken nichts, dann bleibt die Liste leer.
    public static func headers(_ get: (String) -> String?) -> [UsageLimit] {
        func number(_ s: String?) -> Double? { s.flatMap(Double.init) }
        var found: [UsageLimit] = []
        for (kind, title) in [("requests", L("Requests", "Anfragen")), ("tokens", "Tokens"), ("input-tokens", L("Input tokens", "Eingabe-Tokens")), ("output-tokens", L("Output tokens", "Ausgabe-Tokens"))] {
            for (limit, rest) in [("anthropic-ratelimit-\(kind)-limit", "anthropic-ratelimit-\(kind)-remaining"), ("x-ratelimit-limit-\(kind)", "x-ratelimit-remaining-\(kind)")] {
                guard let all = number(get(limit)), let left = number(get(rest)), all > 0 else { continue }
                found.append(UsageLimit(name: title, used: min(1, max(0, 1 - left / all))))
            }
        }
        return found
    }
}

/// Zuletzt gemeldete API-Limits je Anbieter. Nur im Speicher.
public final class APILimits: @unchecked Sendable {
    public static let shared = APILimits()
    private let lock = NSLock()
    private var found: [Provider: (limits: [UsageLimit], at: Date)] = [:]
    func record(_ provider: Provider, _ response: URLResponse) {
        guard let http = response as? HTTPURLResponse else { return }
        let limits = UsageParser.headers { http.value(forHTTPHeaderField: $0) }
        guard !limits.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        found[provider] = (limits, Date())
    }
    public func last(_ provider: Provider) -> (limits: [UsageLimit], at: Date)? { lock.lock(); defer { lock.unlock() }; return found[provider] }
}
