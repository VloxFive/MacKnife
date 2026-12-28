import Foundation

public enum WakeWord {
    /// Schreibweisen, die die deutsche Erkennung für „Jarvis“ liefert.
    private static let jarvis = "\\b(?:(?:j|dsch)ar?[vw]is|davv?is)\\b"

    /// Was nach dem Namen gesagt wurde; "" wenn noch nichts, nil ohne Aufwachwort.
    public static func command(_ transcript: String, name wake: String = "Jarvis") -> String? {
        let custom = wake.trimmingCharacters(in: .whitespaces)
        // Unter drei Zeichen würde ständig ausgelöst.
        let name = custom.count < 3 || custom.lowercased() == "jarvis" ? jarvis
            : "\\b" + NSRegularExpression.escapedPattern(for: custom) + "\\b"
        guard var found = transcript.range(of: name, options: [.regularExpression, .caseInsensitive]) else { return nil }
        // Wiederholtes Rufen gehört nicht zum Befehl.
        while let again = transcript.range(of: "^[\\s,.!?]*" + name, options: [.regularExpression, .caseInsensitive],
                                           range: found.upperBound..<transcript.endIndex) { found = again }
        return String(transcript[found.upperBound...].drop { " ,.!?:".contains($0) })
    }
}
