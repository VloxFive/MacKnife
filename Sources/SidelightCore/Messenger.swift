import Foundation

/// Dienste, über die MacKnife Nachrichten schreiben kann.
public enum Messenger: String, CaseIterable, Sendable {
    case messages, discord, root

    public var title: String {
        switch self {
        case .messages: return L("Messages (iMessage, SMS)", "Nachrichten (iMessage, SMS)")
        case .discord: return "Discord"
        case .root: return "Root"
        }
    }
    public var short: String { self == .messages ? L("Messages", "Nachrichten") : title }
    public var bundleID: String {
        switch self {
        case .messages: return "com.apple.MobileSMS"
        case .discord: return "com.hnc.Discord"
        case .root: return "com.rootcommunications.root"
        }
    }

    /// So, wie der Benutzer oder die KI den Dienst nennt.
    public init?(named name: String) {
        switch name.lowercased().trimmingCharacters(in: .whitespaces) {
        case "discord": self = .discord
        case "root": self = .root
        case "messages", "message", "nachrichten", "imessage", "i-message", "sms": self = .messages
        default: return nil
        }
    }
}

/// Welcher Dienst gilt, wenn der Benutzer keinen nennt. Der zweite springt ein, wenn die Person im ersten nicht zu finden ist.
public struct MessengerConfig: Equatable, Sendable {
    public var main: Messenger, second: Messenger?
    public init(main: Messenger = .messages, second: Messenger? = nil) { self.main = main; self.second = second }
    public var order: [Messenger] { [main] + (second.map { $0 == main ? [] : [$0] } ?? []) }

    public static func load(_ d: UserDefaults = .standard) -> MessengerConfig {
        func stored(_ key: String) -> Messenger? { d.string(forKey: key).flatMap { Messenger(rawValue: $0) } }
        return MessengerConfig(main: stored("mainMessenger") ?? .messages, second: stored("secondMessenger"))
    }
    public func save(_ d: UserDefaults = .standard) {
        d.set(main.rawValue, forKey: "mainMessenger")
        d.set(second?.rawValue, forKey: "secondMessenger")
    }
}

/// Die Person gibt es in diesem Dienst nicht. Nur dann darf der zweite Dienst einspringen.
public struct NotFoundThere: LocalizedError, Equatable {
    public let name: String, service: Messenger
    public init(name: String, service: Messenger) { self.name = name; self.service = service }
    public var errorDescription: String? { L("“\(name)” was not found in \(service.short). Nothing was typed into a chat.", "„\(name)“ wurde in \(service.short) nicht gefunden. In keinen Chat wurde etwas getippt.") }
}

public enum ChatText {
    /// Einheitliche Zeilenumbrüche. In Root ist ungeprüft, ob Umschalt+Enter abschickt: dort alles in eine Zeile.
    public static func clean(_ text: String, for service: Messenger) -> String {
        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        return service == .root ? lines.filter { !$0.isEmpty }.joined(separator: " ") : lines.joined(separator: "\n")
    }
}

/// Findet in einer fremden App den richtigen Chat. Im Zweifel lieber keinen.
public enum ChatMatch {
    public enum Result: Equatable, Sendable { case one(Int), none, several([String]) }

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func bare(_ s: String) -> String { fold(s).trimmingCharacters(in: CharacterSet(charactersIn: "@# \u{200B}")) }
    /// „Max, max_99“ -> ["max", "max_99"]
    static func parts(_ label: String) -> [String] {
        label.components(separatedBy: CharacterSet(charactersIn: ",\n|•·()")).map(bare).filter { !$0.isEmpty }
    }

    /// Derselbe Name, ohne Rücksicht auf Groß- und Kleinschreibung und ein vorangestelltes @.
    public static func same(_ a: String, _ b: String) -> Bool { !bare(a).isEmpty && bare(a) == bare(b) }

    /// Treffer in der Trefferliste. Genaue Namen schlagen Teilnamen; bei zwei verschiedenen gleich guten wird nicht geraten.
    public static func pick(_ query: String, from labels: [String]) -> Result {
        let q = bare(query)
        guard !q.isEmpty else { return .none }
        let exact = labels.indices.filter { parts(labels[$0]).contains(q) }
        // „@max_99“ meint den Benutzernamen, der in der Trefferzeile hinten steht. So lassen sich zwei gleich angezeigte Namen unterscheiden.
        let users = fold(query).hasPrefix("@") ? exact.filter { parts(labels[$0]).count > 1 && parts(labels[$0]).last == q } : []
        let hits = !users.isEmpty ? users : exact.isEmpty ? labels.indices.filter { parts(labels[$0]).contains { $0.split(separator: " ").first.map(String.init) == q } } : exact
        // Dieselbe Zeile steht oft mehrfach im Baum: außen als Knopf, innen als Text.
        var different: [Int] = []
        for i in hits where !different.contains(where: { fold(labels[$0]) == fold(labels[i]) }) { different.append(i) }
        switch different.count {
        case 0: return .none
        case 1: return .one(different[0])
        default: return .several(different.map { labels[$0] })
        }
    }

    /// Steht noch jemand mit demselben angezeigten Namen in der Liste? Dann beweist „Message @Name“ allein nicht, welcher Chat offen ist.
    public static func hasTwin(_ hit: String, in labels: [String]) -> Bool {
        let mine = parts(hit)
        return labels.contains { let other = parts($0); return other.count > 1 && other != mine && other.first == mine.first }
    }

    /// Gehört dieses Eingabefeld („Message @Max“) zum gewählten Treffer?
    public static func isComposer(_ label: String, for hit: String) -> Bool {
        let l = fold(label)
        // Nur Namen aus der Trefferzeile. „Max“ allein könnte sonst ein anderer, schon offener Chat sein.
        let names = Set(parts(hit))
        if let mark = l.firstIndex(where: { $0 == "@" || $0 == "#" }) { return names.contains(bare(String(l[mark...]))) }
        return ["message ", "nachricht an ", "nachricht "].contains { l.hasPrefix($0) && names.contains(bare(String(l.dropFirst($0.count)))) }
    }
    /// Dort hinein darf nie ein Suchbegriff getippt werden.
    public static func looksLikeComposer(_ label: String) -> Bool { ["message ", "nachricht "].contains { fold(label).hasPrefix($0) } }
}
