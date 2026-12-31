import AppKit
import ApplicationServices
import SidelightCore

/// Discord und Root haben für normale Konten keine Schnittstelle zum Senden. Sidelight öffnet deshalb nur den richtigen Chat
/// in der App und tippt den Text hinein. Die Eingabetaste wird hier nie gedrückt: Abschicken muss der Benutzer selbst.
extension Executor {
    func writeInChat(_ text: String, to name: String, in service: Messenger) async throws -> String {
        guard AXIsProcessTrusted() else { throw Failure(L("Accessibility is not allowed.", "Bedienungshilfen sind nicht erlaubt.")) }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: service.bundleID) else { throw Failure(L("\(service.title) is not installed.", "\(service.title) ist nicht installiert.")) }
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
        target = app
        try await bringToFront()
        let root = UI.app(app.processIdentifier)

        // Nach einem Kaltstart dauert es, bis die Oberfläche da ist.
        let search = try await openSearch(root, service)
        try type(name)
        let hit = try await findHit(name, from: search, service)
        let waiter = try await bringToFront()
        if AXUIElementPerformAction(hit.element, kAXPressAction as CFString) != .success {
            element = hit.element
            point = nil
            try await clickElement()
        } else {
            try await waiter.settle()
        }

        // Erst tippen, wenn feststeht, dass wirklich dieser Chat offen ist.
        guard let field = try await wait(4, { self.composer(root, hit.label) }) else {
            throw Failure(L("Could not confirm that the chat with \(name) is open in \(service.title). Nothing was typed.", "Ich konnte nicht sicher erkennen, dass in \(service.title) der Chat mit \(name) offen ist. Es wurde nichts getippt."))
        }
        try await bringToFront()
        AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        guard try await wait(1, { self.focused(root).flatMap { ChatMatch.isComposer(UI.label($0), for: hit.label) ? $0 : nil } }) != nil else {
            throw Failure(L("The message field in \(service.title) could not be selected. Nothing was typed.", "Das Nachrichtenfeld in \(service.title) ließ sich nicht auswählen. Es wurde nichts getippt."))
        }
        // Ein angefangener Entwurf würde sonst mit der neuen Nachricht vermischt.
        guard draft(field).isEmpty else {
            throw Failure(L("There is already an unsent draft in the chat with \(name). I left it untouched.", "Im Chat mit \(name) steht schon ein nicht abgeschickter Entwurf. Ich habe ihn nicht angerührt."))
        }
        try type(ChatText.clean(text, for: service))
        return L("The message to \(name) is typed in \(service.title) but not sent. Check it and press Return.", "Die Nachricht an \(name) steht in \(service.title), ist aber nicht abgeschickt. Prüf sie und drück Enter.")
    }

    private func focused(_ root: AXUIElement) -> AXUIElement? { UI.element(root, kAXFocusedUIElementAttribute) }

    private func draft(_ field: AXUIElement) -> String {
        let value = UI.string(field, kAXValueAttribute).trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}\u{200B}").union(.whitespacesAndNewlines))
        // Manche Felder melden ihren Platzhalter als Inhalt.
        return value == UI.label(field) ? "" : value
    }

    private func wait<T>(_ seconds: Double, _ check: () -> T?) async throws -> T? {
        let end = Date().addingTimeInterval(seconds)
        while true {
            try Task.checkCancellation()
            if let found = check() { return found }
            if Date() > end { return nil }
            try await Task.sleep(for: .milliseconds(60))
        }
    }

    /// Öffnet die Suche der App (Cmd+K) und stellt sicher, dass der Cursor dort steht und nicht in einem Chat.
    private func openSearch(_ root: AXUIElement, _ service: Messenger) async throws -> AXUIElement {
        guard try await wait(12, { (UI.attr(root, kAXWindowsAttribute) as? [AXUIElement])?.first }) != nil else {
            throw Failure(L("\(service.title) shows no window.", "\(service.title) zeigt kein Fenster."))
        }
        for _ in 0..<3 {
            try await bringToFront()
            try press("cmd+k")
            let field = try await wait(1.5) { () -> AXUIElement? in
                guard let e = self.focused(root), ["AXTextField", "AXSearchField", "AXComboBox"].contains(UI.string(e, kAXRoleAttribute)),
                      !UI.isSecure(e), !ChatMatch.looksLikeComposer(UI.label(e)), self.draft(e).isEmpty else { return nil }
                return e
            }
            if let field { return field }
            try press("escape")
        }
        throw Failure(L("The search in \(service.title) could not be opened. Nothing was typed.", "Die Suche in \(service.title) ließ sich nicht öffnen. Es wurde nichts getippt."))
    }

    /// Sucht vom Suchfeld aus nach außen: So zählt die Trefferliste und nicht ein gleicher Name irgendwo im Chat dahinter.
    private func findHit(_ name: String, from field: AXUIElement, _ service: Messenger) async throws -> (element: AXUIElement, label: String) {
        var several: [String] = [], readable = false
        let found = try await wait(4) { () -> (element: AXUIElement, label: String)? in
            var box = UI.element(field, kAXParentAttribute)
            for _ in 0..<6 {
                guard let here = box, !["AXWebArea", "AXWindow", "AXApplication"].contains(UI.string(here, kAXRoleAttribute)) else { return nil }
                let rows = self.labelled(here, except: field)
                if rows.count > 1 { readable = true }
                switch ChatMatch.pick(name, from: rows.map(\.label)) {
                case .one(let i): several = []; return rows[i]
                case .several(let labels): several = labels; return nil
                case .none: several = []
                }
                box = UI.element(here, kAXParentAttribute)
            }
            return nil
        }
        if let found { return found }
        try press("escape")
        if !several.isEmpty {
            let list = several.prefix(5).joined(separator: "; ")
            throw Failure(L("Several chats in \(service.title) match “\(name)”: \(list). Please say the exact name.", "In \(service.title) passen mehrere Chats zu „\(name)“: \(list). Bitte den genauen Namen nennen."))
        }
        // Eine unlesbare Trefferliste heißt nicht, dass es die Person nicht gibt.
        guard readable else { throw Failure(L("The search results in \(service.title) could not be read. Nothing was typed into a chat.", "Die Suchergebnisse in \(service.title) ließen sich nicht lesen. In keinen Chat wurde etwas getippt.")) }
        throw NotFoundThere(name: name, service: service)
    }

    private func labelled(_ box: AXUIElement, except field: AXUIElement) -> [(element: AXUIElement, label: String)] {
        var found: [(element: AXUIElement, label: String)] = [], queue = [box], i = 0
        while i < queue.count, i < 400 {
            let e = queue[i]; i += 1
            if CFEqual(e, field) { continue }
            let label = UI.label(e)
            if !label.isEmpty { found.append((e, label)) }
            queue += UI.children(e)
        }
        return found
    }

    private func composer(_ root: AXUIElement, _ hit: String) -> AXUIElement? {
        if let e = focused(root), ChatMatch.isComposer(UI.label(e), for: hit) { return e }
        guard let window = UI.element(root, kAXFocusedWindowAttribute) else { return nil }
        var queue = [window], i = 0
        while i < queue.count, i < 6000 {
            let e = queue[i]; i += 1
            if ["AXTextArea", "AXTextField"].contains(UI.string(e, kAXRoleAttribute)), ChatMatch.isComposer(UI.label(e), for: hit) { return e }
            queue += UI.children(e)
        }
        return nil
    }
}
