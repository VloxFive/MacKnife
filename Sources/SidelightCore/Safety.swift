import Foundation

public enum Verdict: Equatable, Sendable {
    case allow
    case confirm
    case deny(String)
}

/// Was der Benutzer in den Einstellungen dauerhaft erlaubt hat. Voreingestellt ist nichts.
public struct Permissions: Equatable, Sendable {
    public var calls: Bool, messages: Bool
    public init(calls: Bool = false, messages: Bool = false) { self.calls = calls; self.messages = messages }

    public static func load(_ defaults: UserDefaults = .standard) -> Permissions {
        Permissions(calls: defaults.bool(forKey: "allowCalls"), messages: defaults.bool(forKey: "allowMessages"))
    }
    public func save(_ defaults: UserDefaults = .standard) {
        defaults.set(calls, forKey: "allowCalls")
        defaults.set(messages, forKey: "allowMessages")
    }
}

/// Die Sicherheitsregeln stehen im Code. Das Modell kann sie nicht wegdiskutieren.
public enum Safety {
    static let riskyWords = [
        "lösch", "delete", "entfern", "remove", "trash", "papierkorb", "leeren", "empty", "erase",
        "send", "senden", "abschicken", "schicken", "posten", "publish", "veröffentlich", "teilen", "share", "reply", "antwort",
        "kauf", "buy", "purchase", "bestell", "order", "bezahl", "pay", "checkout", "abonn", "subscribe", "überweis", "transfer",
        "anruf", "facetime", "install", "laden", "download", "update", "aktualisier",
        "zurücksetz", "reset", "format", "beenden erzwingen", "force quit", "abmelden", "log out", "sign out",
        "akzeptier", "accept", "zustimm", "agree", "erlauben", "allow", "überschreib", "replace", "ersetzen", "verwerfen", "discard", "don't save", "nicht sichern",
    ]
    /// Knöpfe, deren Wirkung vom Dialog abhängt, der gerade offen ist.
    static let vagueLabels: Set<String> = ["ok", "ja", "yes", "weiter", "continue", "fortfahren", "bestätigen", "confirm", "fertig", "done", "submit"]
    static let sensitiveApps: Set<String> = [
        "com.apple.systempreferences", "com.apple.installer", "com.apple.terminal", "com.googlecode.iterm2",
        "com.apple.scripteditor2", "com.apple.appstore", "com.apple.facetime", "com.apple.mobilephone", "dev.warp.warp-stable", "com.mitchellh.ghostty",
    ]
    /// Sonst könnte Claude über Sidelight eigene Nachfragen bestätigen oder frei Befehle tippen.
    public static func offLimitsForRemote(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return ["com.anthropic.", "com.jetbrains."].contains(where: id.hasPrefix) || [
            AppHome.release, AppHome.test, "com.apple.terminal", "com.googlecode.iterm2", "com.apple.scripteditor2",
            "dev.warp.warp-stable", "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "org.alacritty",
            "com.microsoft.vscode", "com.todesktop.230313mzl4w4u92", "dev.zed.zed", "com.apple.dt.xcode",
        ].contains(id)
    }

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

    /// Ein Tastendruck oder Menü löscht, was gerade ausgewählt ist, auch die falsche Notiz.
    static func deletesBlindlyInNotes(_ action: Action) -> Bool {
        func deletes(_ s: String) -> Bool { ["lösch", "delete", "papierkorb", "trash"].contains { s.lowercased().contains($0) } }
        switch action {
        case .pressKey(let key, let e):
            return e.bundleID.lowercased() == "com.apple.notes" && key.lowercased().hasSuffix("delete")
                && !["AXTextArea", "AXTextField", "AXSearchField"].contains(e.role)
        case .click(let e):
            return e.bundleID.lowercased() == "com.apple.notes" && ["AXButton", "AXMenuItem"].contains(e.role) && deletes(e.label)
        case .menu(let path, let app):
            return ["notes", "notizen"].contains(app.lowercased()) && path.contains(where: deletes)
        default:
            return false
        }
    }

    public static func isRisky(_ label: String) -> Bool {
        let l = label.lowercased()
        return vagueLabels.contains(l.trimmingCharacters(in: CharacterSet(charactersIn: " .…!"))) || riskyWords.contains { l.contains($0) }
    }

    /// `sawContent`: Die KI hat in diesem Auftrag schon Bildschirminhalte gelesen.
    public static func assess(_ action: Action, sawContent: Bool = false, permissions: Permissions = Permissions()) -> Verdict {
        if deletesBlindlyInNotes(action) { return .deny(L("Delete notes only with delete_note, using the exact title.", "Notizen nur mit delete_note über den genauen Titel löschen.")) }
        switch action {
        case .openApp, .setVolume, .changeVolume, .mute, .createNote, .scroll, .setTimer, .showTimers, .cancelTimers:
            return .allow
        case .openURL(let url, _):
            guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return .deny(L("Only http and https addresses are allowed.", "Nur http- und https-Adressen sind erlaubt.")) }
            // Adressen können Daten nach außen tragen, z. B. wenn eine Webseite die KI dazu überredet.
            return sawContent || url.absoluteString.count > 200 ? .confirm : .allow
        case .call(_, let handle, _):
            if handle.isEmpty { return .deny(L("No contact selected.", "Kein Kontakt ausgewählt.")) }
            // Hat die KI fremden Inhalt gelesen, könnte der Anruf von dort kommen statt vom Benutzer.
            return permissions.calls && !sawContent ? .allow : .confirm
        case .sendMessage(let name, let handle, let text, let service):
            if let service, service != .messages {
                if name.trimmingCharacters(in: .whitespaces).isEmpty { return .deny(L("No contact selected.", "Kein Kontakt ausgewählt.")) }
                // Der Name landet als Suchbegriff in der App, ein Zeilenumbruch darin wäre die Eingabetaste.
                if name.contains(where: \.isNewline) { return .deny(L("Invalid name.", "Ungültiger Name.")) }
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .deny(L("The message is empty.", "Die Nachricht ist leer.")) }
                // Es wird nur getippt. Abschicken muss der Benutzer selbst.
                return sawContent || text.contains(where: \.isNewline) ? .confirm : .allow
            }
            if handle.isEmpty { return .deny(L("No contact selected.", "Kein Kontakt ausgewählt.")) }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .deny(L("The message is empty.", "Die Nachricht ist leer.")) }
            return permissions.messages && !sawContent ? .allow : .confirm
        case .fakeSleep:
            return sawContent ? .confirm : .allow
        case .darkMode, .trashFile, .deleteNote, .runShortcut, .runAppleScript:
            return .confirm
        case .click(let e):
            if e.isSecure { return .deny(L("Password fields are off limits.", "Passwortfelder sind gesperrt.")) }
            if sensitiveApps.contains(e.bundleID.lowercased()) || e.label.isEmpty || isRisky(e.label) { return .confirm }
            return .allow
        case .setValue(let e, _):
            if e.isSecure { return .deny(L("Password fields are never filled in.", "Passwortfelder werden nie ausgefüllt.")) }
            return sensitiveApps.contains(e.bundleID.lowercased()) ? .confirm : .allow
        case .typeText(let text, let e):
            if e.isSecure { return .deny(L("Password fields are never filled in.", "Passwortfelder werden nie ausgefüllt.")) }
            // Ein Zeilenumbruch kann wie Enter wirken und z. B. eine Nachricht abschicken.
            if sensitiveApps.contains(e.bundleID.lowercased()) || text.contains(where: \.isNewline) { return .confirm }
            return .allow
        case .pressKey(let key, let e):
            if e.isSecure { return .deny(L("Password fields are off limits.", "Passwortfelder sind gesperrt.")) }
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
