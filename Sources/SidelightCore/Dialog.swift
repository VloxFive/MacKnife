import Foundation

/// Merkt sich das laufende Gespräch, damit eine Antwort auf eine Rückfrage verstanden wird.
public struct Dialog: Sendable {
    public struct Turn: Sendable {
        public let user: String, assistant: String
        /// Bildschirmausschnitt (JPEG, Base64), um den es ging.
        public let image: String?
        public init(user: String, assistant: String, image: String? = nil) {
            self.user = user; self.assistant = assistant; self.image = image
        }
    }
    static let maxTurns = 6
    static let lifetime: TimeInterval = 600

    public private(set) var turns: [Turn]
    /// In den Antworten kann Text aus Webseiten oder vom Bildschirm stecken: Die strengeren Regeln gelten weiter.
    public let sawContent: Bool
    private let until: Date

    public init(after previous: Dialog?, _ turn: Turn, sawContent: Bool, now: Date = Date()) {
        turns = Array(((previous?.turns ?? []) + [turn]).suffix(Self.maxTurns))
        self.sawContent = sawContent || previous?.sawContent == true
        until = now.addingTimeInterval(Self.lifetime)
    }

    public func isFresh(now: Date = Date()) -> Bool { now < until }
    /// Die KI wartet auf eine Antwort.
    public var asked: Bool { turns.last.map { Self.asks($0.assistant) } ?? false }

    public static func asks(_ reply: String) -> Bool {
        // Nur am Ende: „Geklickt: Was ist das? 23 Minuten“ ist keine Frage.
        reply.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") || reply.range(of: "\\b(?:nenne?|sag|schreib) mir\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Ein eindeutiger Befehl läuft auch bei offener Frage sofort lokal. „Ja, …“ oder nur „Timer“ ist dagegen eine Antwort.
    public static func isAnswer(_ text: String, actions: [Action]) -> Bool {
        if text.range(of: "^\\s*(?:ja|jo|jap|nein|nee?|ok|okay|genau|klar|gerne?|yes|no|yep)\\b", options: [.regularExpression, .caseInsensitive]) != nil { return true }
        return actions == [.showTimers]
    }
}
