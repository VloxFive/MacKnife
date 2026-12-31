import Foundation

/// Seit macOS 26 startet eine FaceTime-Adresse keinen Anruf mehr: Es erscheint nur eine Karte mit einem Anrufen-Knopf.
/// Diese Regeln entscheiden, welcher Knopf gedrückt werden darf. Im Zweifel keiner.
public enum CallCard {
    static let callLabels: Set<String> = ["call", "anrufen", "anruf starten", "start call", "facetime", "facetime audio", "facetime video", "facetime-audio", "facetime-video"]
    static let endLabels: Set<String> = ["end", "end call", "hang up", "leave", "leave call", "beenden", "anruf beenden", "auflegen", "verlassen", "anruf verlassen", "cancel call", "anruf abbrechen"]
    static let answerLabels: Set<String> = ["accept", "answer", "decline", "annehmen", "ablehnen", "end & accept", "hold & accept", "call back", "zurückrufen", "rückruf"]

    private static func clean(_ s: String) -> String {
        s.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .…\n\u{200E}\u{200F}"))
    }
    public static func isCall(_ label: String) -> Bool { callLabels.contains(clean(label)) }
    /// Schließt eine Karte, die noch auf den Klick wartet.
    public static func isCancel(_ label: String) -> Bool { ["cancel", "abbrechen"].contains(clean(label)) }
    public static func isEnd(_ label: String) -> Bool { endLabels.contains(clean(label)) }

    /// Bei einer gewählten Nummer, die nicht in den Kontakten steht, zeigt macOS manchmal trotzdem einen Namen, z. B. vom eigenen
    /// Apple-Konto. Vergleichen lässt er sich nicht. Dann zählt, dass die Karte vom Anrufdienst kommt; dass sie neu ist, prüft `Caller`.
    public static func fromUnknownNumber(texts: [String], name: String, names: [String]) -> Bool {
        CallBook.direct(name) != nil && names.isEmpty && texts.contains("MacInCallService")
            && !texts.contains { answerLabels.contains(clean($0)) }
    }

    /// `names`: So heißt der Kontakt mit dieser Nummer; macOS zeigt ihn auch, wenn eine Nummer gewählt wurde.
    /// `texts`: alles, was auf der Karte steht. Name oder Nummer muss vorkommen, und es darf kein eingehender Anruf sein.
    public static func matches(texts: [String], name: String, handle: String, names: [String] = []) -> Bool {
        guard !texts.contains(where: { answerLabels.contains(clean($0)) }) else { return false }
        func digits(_ s: String) -> String { String(s.filter { $0.isASCII && $0.isNumber }) }
        let all = texts.joined(separator: "\n").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        func has(_ s: String) -> Bool { !s.isEmpty && all.contains(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)) }
        if CallBook.direct(name) == nil, has(name) { return true }
        if names.contains(where: has) { return true }
        if handle.contains("@") { return has(handle) }
        // Ohne Vorwahl vergleichen: Die Karte zeigt „+43 660 …“, der Kontakt vielleicht „0660 …“.
        let number = String(digits(handle).drop(while: { $0 == "0" }))
        return number.count >= 6 && texts.contains { digits($0).hasSuffix(number) }
    }
}
