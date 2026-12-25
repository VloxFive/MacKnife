import Foundation

public enum Verdict: Equatable, Sendable {
    case allow
    case confirm
    case deny(String)
}

/// Die Sicherheitsregeln stehen im Code. Das Modell kann sie nicht wegdiskutieren.
public enum Safety {
    static let riskyWords = [
        "lösch", "delete", "entfern", "remove", "trash", "papierkorb", "leeren", "empty", "erase",
        "send", "senden", "abschicken", "schicken", "posten", "publish", "veröffentlich", "teilen", "share", "reply", "antwort",
        "kauf", "buy", "purchase", "bestell", "order", "bezahl", "pay", "checkout", "abonn", "subscribe", "überweis", "transfer",
        "install", "laden", "download", "update", "aktualisier",
        "zurücksetz", "reset", "format", "beenden erzwingen", "force quit", "abmelden", "log out", "sign out",
        "akzeptier", "accept", "zustimm", "agree", "erlauben", "allow", "überschreib", "replace", "ersetzen", "verwerfen", "discard", "don't save", "nicht sichern",
    ]
    /// Knöpfe, deren Wirkung vom Dialog abhängt, der gerade offen ist.
    static let vagueLabels: Set<String> = ["ok", "ja", "yes", "weiter", "continue", "fortfahren", "bestätigen", "confirm", "fertig", "done", "submit"]
    static let sensitiveApps: Set<String> = [
        "com.apple.systempreferences", "com.apple.installer", "com.apple.terminal", "com.googlecode.iterm2",
        "com.apple.scripteditor2", "com.apple.appstore", "dev.warp.warp-stable", "com.mitchellh.ghostty",
    ]
    /// Tasten, die nichts auslösen, was man nicht zurücknehmen kann.
    static let harmlessKeys: Set<String> = [
        "tab", "shift+tab", "escape", "up", "down", "left", "right", "pageup", "pagedown", "home", "end",
        "cmd+a", "cmd+c", "cmd+f", "cmd+l", "cmd+n", "cmd+t", "cmd+r", "cmd+=", "cmd+-",
    ]

    static let ownAction: Set<String> = ["AXButton", "AXLink", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton",
        "AXMenuItem", "AXDisclosureTriangle", "AXTextField", "AXSlider"]

    /// Ein Mausklick darf nur dann auf das geprüfte Element zählen, wenn zwischen Trefferpunkt und Element
    /// nichts liegt, das selbst etwas auslöst (z. B. ein Löschen-Knopf mitten in einer Zeile).
    public static func clickReaches(_ rolesBetween: [String]) -> Bool {
        !rolesBetween.contains(where: ownAction.contains)
    }

    public static func isRisky(_ label: String) -> Bool {
        let l = label.lowercased()
        return vagueLabels.contains(l.trimmingCharacters(in: CharacterSet(charactersIn: " .…!"))) || riskyWords.contains { l.contains($0) }
    }

    /// `sawContent`: Die KI hat in diesem Auftrag schon Bildschirminhalte gelesen.
    public static func assess(_ action: Action, sawContent: Bool = false) -> Verdict {
        switch action {
        case .openApp, .setVolume, .changeVolume, .mute, .createNote, .scroll:
            return .allow
        case .openURL(let url, _):
            guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return .deny("Nur http- und https-Adressen sind erlaubt.") }
            // Adressen können Daten nach außen tragen, z. B. wenn eine Webseite die KI dazu überredet.
            return sawContent || url.absoluteString.count > 200 ? .confirm : .allow
        case .darkMode, .trashFile, .runShortcut, .runAppleScript:
            return .confirm
        case .click(let e):
            if e.isSecure { return .deny("Passwortfelder sind gesperrt.") }
            if sensitiveApps.contains(e.bundleID.lowercased()) || e.label.isEmpty || isRisky(e.label) { return .confirm }
            return .allow
        case .setValue(let e, _):
            if e.isSecure { return .deny("Passwortfelder werden nie ausgefüllt.") }
            return sensitiveApps.contains(e.bundleID.lowercased()) ? .confirm : .allow
        case .typeText(let text, let e):
            if e.isSecure { return .deny("Passwortfelder werden nie ausgefüllt.") }
            // Ein Zeilenumbruch kann wie Enter wirken und z. B. eine Nachricht abschicken.
            if sensitiveApps.contains(e.bundleID.lowercased()) || text.contains(where: \.isNewline) { return .confirm }
            return .allow
        case .pressKey(let key, let e):
            if e.isSecure { return .deny("Passwortfelder sind gesperrt.") }
            if sensitiveApps.contains(e.bundleID.lowercased()) { return .confirm }
            let k = key.lowercased()
            if harmlessKeys.contains(k) { return .allow }
            // Enter im Such- oder Adressfeld ist ungefährlich, sonst kann es senden oder bestätigen.
            let field = e.label.lowercased()
            // Hat die KI Bildschirminhalt gelesen, kann auch eine Suche Daten nach außen tragen.
            if k == "return", !sawContent, e.role == "AXTextField" || e.role == "AXComboBox",
               ["such", "search", "adress", "address", "url"].contains(where: field.contains) { return .allow }
            return .confirm
        case .menu(let path, _):
            return path.isEmpty || path.contains(where: isRisky) ? .confirm : .allow
        }
    }
}
