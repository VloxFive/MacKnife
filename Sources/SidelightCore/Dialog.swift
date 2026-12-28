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
    /// Die KI wartet auf eine Antwort.
    public let asked: Bool
    private let until: Date

    /// `acted`: Es liefen Aktionen, die Antwort kann also fremde Titel mit Fragezeichen enthalten.
    public init(after previous: Dialog?, _ turn: Turn, sawContent: Bool, acted: Bool = false, now: Date = Date()) {
        turns = Array(((previous?.turns ?? []) + [turn]).suffix(Self.maxTurns))
        self.sawContent = sawContent || previous?.sawContent == true
        asked = Self.asks(turn.assistant) || (!acted && turn.assistant.contains("?"))
        until = now.addingTimeInterval(Self.lifetime)
    }

    public func isFresh(now: Date = Date()) -> Bool { now < until }

    public static func asks(_ reply: String) -> Bool {
        // Nur am Ende: „Geklickt: Was ist das? 23 Minuten“ ist keine Frage.
        reply.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") || reply.range(of: "\\b(?:nenne?|sag|schreib|verrate?|erzähle?) mir\\b|\\b(?:tell me|let me know (?:which|what|who|where|when|how)|please (?:specify|clarify))\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Ein eindeutiger Befehl läuft auch bei offener Frage sofort lokal. „Ja, …“ oder nur „Timer“ ist dagegen eine Antwort.
    public static func isAnswer(_ text: String, actions: [Action]) -> Bool {
        if text.range(of: "^\\s*(?:ja|jo|jap|nein|nee?|ok|okay|genau|klar|gerne?|yes|yeah|yep|yup|no|nope|sure|exactly|right)\\b", options: [.regularExpression, .caseInsensitive]) != nil { return true }
        return actions == [.showTimers]
    }
}
