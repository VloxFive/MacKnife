import AppKit
import ApplicationServices
import SidelightCore

/// Discord und Root haben für normale Konten keine Schnittstelle zum Senden. MacKnife öffnet deshalb nur den richtigen Chat
/// in der App und tippt den Text hinein. Die Eingabetaste wird hier nie gedrückt: Abschicken muss der Benutzer selbst.
extension Executor {
    func writeInChat(_ text: String, to name: String, in service: Messenger) async throws -> String {
        guard AXIsProcessTrusted() else { throw Failure(L("Accessibility is not allowed.", "Bedienungshilfen sind nicht erlaubt.")) }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: service.bundleID) else { throw Failure(L("\(service.title) is not installed.", "\(service.title) ist nicht installiert.")) }
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
        target = app
        try await bringToFront()
        let root = UI.app(app.processIdentifier)

        if service == .root { return try await writeInRoot(text, to: name, root) }

        // Nach einem Kaltstart dauert es, bis die Oberfläche da ist.
        let before = openComposer(root)
        let search = try await openSearch(root, service)
        try type(name)
        let hit = try await findHit(name, from: search, service)
        if hit.twin, let before, ChatMatch.isComposer(before, for: hit.label) {
            try press("escape")
            throw Failure(L("Two people in \(service.title) are shown with this name and one of those chats is already open. I can’t tell which. Open another chat first, then try again.", "In \(service.title) heißen zwei Personen gleich und einer dieser Chats ist schon offen. Welcher, kann ich nicht erkennen. Öffne zuerst einen anderen Chat und versuch es noch einmal."))
        }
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

    // MARK: - Root

    /// Root zeigt Direktnachrichten in einer eigenen Spalte. Verzierte Namen gibt die App nicht als Text heraus,
    /// deshalb wird zuerst danach gesucht und der geöffnete Chat danach noch einmal geprüft.
    private func writeInRoot(_ text: String, to name: String, _ root: AXUIElement) async throws -> String {
        let start = try await wait(12) { () -> AXUIElement? in self.find(root, id: "DirectMessagesButton") }
        guard let start else { throw Failure(L("Root shows no window.", "Root zeigt kein Fenster.")) }
        // Ist schon ein Chat offen, führt nur dessen Zurück-Pfeil zur Liste; der Knopf oben klappt die Spalte auf und zu.
        func list() -> AXUIElement? { find(root, id: "SearchTextbox").flatMap { UI.center($0) == nil ? nil : $0 } }
        var box = list()
        for _ in 0..<3 where box == nil {
            try await tap(rootBack(root) ?? start)
            box = try await wait(1.5) { () -> AXUIElement? in list() }
        }
        guard let box, let field = find(box, id: "MainTextBox") else {
            throw Failure(L("The direct messages in Root could not be opened. Nothing was typed.", "Die Direktnachrichten in Root ließen sich nicht öffnen. Es wurde nichts getippt."))
        }
        try await tap(field)
        let ready = try await wait(1.5) { () -> Bool? in
            guard let now = self.focused(root) else { return nil }
            return CFEqual(now, field) ? true : nil
        }
        guard ready == true else {
            throw Failure(L("The search in Root could not be opened. Nothing was typed.", "Die Suche in Root ließ sich nicht öffnen. Es wurde nichts getippt."))
        }
        try press("cmd+a")
        try type(name)
        try await Task.sleep(for: .milliseconds(900))
        let rows = rootRows(root)
        typealias Row = (button: AXUIElement, name: String?, group: Bool)
        let exact: [Row] = rows.filter { (row: Row) -> Bool in ChatMatch.same(row.name ?? "", name) }
        let hidden: [Row] = rows.filter { (row: Row) -> Bool in row.name == nil && !row.group }
        let candidates = exact.isEmpty ? hidden : exact
        guard candidates.count == 1, let row = candidates.first else {
            if candidates.isEmpty { throw NotFoundThere(name: name, service: .root) }
            throw Failure(L("Several chats in Root could be “\(name)”. Nothing was typed into a chat.", "In Root könnten mehrere Chats „\(name)“ sein. In keinen Chat wurde etwas getippt."))
        }
        try await tap(row.button)
        // „Message @Max“ steht nur im leeren Eingabefeld. Fehlt es, ist es der falsche Chat oder dort liegt schon ein Entwurf.
        let hint = try await wait(4) { () -> AXUIElement? in
            self.all(root) { self.identifier($0) == "PlaceholderTextBlock" }.first { ChatMatch.isComposer(UI.string($0, kAXValueAttribute), for: name) }
        }
        guard let hint else {
            throw Failure(L("Could not confirm that the empty chat with \(name) is open in Root. Nothing was typed.", "Ich konnte nicht sicher erkennen, dass in Root der Chat mit \(name) offen und das Eingabefeld leer ist. Es wurde nichts getippt."))
        }
        let inside = try await wait(1.5) { () -> Bool? in self.cursorNear(hint, root) ? true : nil }
        guard inside == true else {
            throw Failure(L("The message field in Root could not be selected. Nothing was typed.", "Das Nachrichtenfeld in Root ließ sich nicht auswählen. Es wurde nichts getippt."))
        }
        try await bringToFront()
        try type(ChatText.clean(text, for: .root))
        return L("The message to \(name) is typed in Root but not sent. Check it and press Return.", "Die Nachricht an \(name) steht in Root, ist aber nicht abgeschickt. Prüf sie und drück Enter.")
    }

    /// Steht der Cursor im selben Kasten wie der Platzhalter? Suchfelder zählen nie.
    private func cursorNear(_ hint: AXUIElement, _ root: AXUIElement) -> Bool {
        guard let now = focused(root), !["AXTextField", "AXWindow"].contains(UI.string(now, kAXRoleAttribute)) else { return false }
        var box = UI.element(hint, kAXParentAttribute)
        for _ in 0..<8 {
            guard let here = box, UI.string(here, kAXRoleAttribute) != "AXWindow" else { return false }
            let inside = all(here) { _ in true }
            if inside.contains(where: { identifier($0) == "MainTextBox" }) { return false }
            if inside.contains(where: { CFEqual($0, now) }) { return true }
            box = UI.element(here, kAXParentAttribute)
        }
        return false
    }

    private func tap(_ e: AXUIElement) async throws {
        // Root kennt „Drücken“ nicht und verschachtelt tief: mit der Maus, aber nur, wenn dort wirklich dieses Element liegt.
        try await bringToFront()
        // Eingeblendete Spalten bewegen sich noch: warten, bis das Element zweimal an derselben Stelle liegt.
        var last: CGPoint?
        let still = try await wait(1.5) { () -> CGPoint? in
            let now = UI.center(e)
            defer { last = now }
            return now != nil && now == last ? now : nil
        }
        guard let p = still else { throw Failure(L("A button in Root has no position. Nothing was typed.", "Ein Knopf in Root hat keine Position. Es wurde nichts getippt.")) }
        guard var hit = try await wait(1.5, { UI.hitTest(p) }) else { throw Failure(L("Root does not answer at that spot. Nothing was typed.", "Root antwortet an dieser Stelle nicht. Es wurde nichts getippt.")) }
        var between: [String] = []
        for _ in 0..<40 where !CFEqual(hit, e) {
            between.append(UI.string(hit, kAXRoleAttribute))
            guard let parent = UI.element(hit, kAXParentAttribute) else { break }
            hit = parent
        }
        guard CFEqual(hit, e), Safety.clickReaches(between) else {
            throw Failure(L("Something else is at that spot now.", "An der Stelle ist inzwischen etwas anderes."))
        }
        let waiter = UIWaiter(pid: UI.pid(e))
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        try await waiter.settle()
    }
    private func identifier(_ e: AXUIElement) -> String { UI.string(e, kAXIdentifierAttribute) }
    private func all(_ root: AXUIElement, _ match: (AXUIElement) -> Bool) -> [AXUIElement] {
        var found: [AXUIElement] = [], queue = [root], i = 0
        while i < queue.count, i < 6000 {
            if match(queue[i]) { found.append(queue[i]) }
            queue += UI.children(queue[i]); i += 1
        }
        return found
    }
    private func find(_ root: AXUIElement, id: String) -> AXUIElement? { all(root) { identifier($0) == id }.first }

    /// Der Zurück-Pfeil links neben dem Namen im Kopf des offenen Chats. Rechts daneben liegt der Anruf-Knopf, der zählt nie.
    private func rootBack(_ root: AXUIElement) -> AXUIElement? {
        let panes = all(root) { identifier($0) == "PART_PaneRoot" }
        guard panes.count > 1, let last = panes.last, let parent = UI.element(last, kAXParentAttribute), let content = find(parent, id: "ContentRoot") else { return nil }
        guard let middle = UI.center(content), let size = UI.attr(content, kAXSizeAttribute) else { return nil }
        var box = CGSize.zero
        AXValueGetValue(size as! AXValue, .cgSize, &box)
        // Nur der Kopf: Weggescrollte Nachrichten liegen rechnerisch darüber.
        let top = middle.y - box.height / 2, head = top...(top + 60)
        func role(_ role: String) -> [(element: AXUIElement, at: CGPoint)] {
            all(content) { UI.string($0, kAXRoleAttribute) == role }.compactMap { e in UI.center(e).map { (e, $0) } }.filter { head.contains($0.1.y) }
        }
        guard let title = role("AXStaticText").min(by: { $0.at.x < $1.at.x }) else { return nil }
        return role("AXButton").first { $0.at.x < title.at.x && identifier($0.element).isEmpty }?.element
    }

    private func rootRows(_ root: AXUIElement) -> [(button: AXUIElement, name: String?, group: Bool)] {
        all(root) { UI.string($0, kAXRoleAttribute) == "AXButton" }.compactMap { button in
            let texts = all(button) { UI.string($0, kAXRoleAttribute) == "AXStaticText" }
            guard texts.contains(where: { identifier($0).hasPrefix("DirectMessageContent") }) else { return nil }
            let group = texts.contains { identifier($0).hasPrefix("DirectMessageGroup") }
            // Nur das Namensfeld, nie der Nachrichtentext: Den kann die andere Person frei wählen.
            let name = texts.first { !identifier($0).hasPrefix("DirectMessage") }.map { UI.string($0, kAXValueAttribute) }
            return (button, group ? nil : name, group)
        }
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
    private func findHit(_ name: String, from field: AXUIElement, _ service: Messenger) async throws -> (element: AXUIElement, label: String, twin: Bool) {
        var several: [String] = [], readable = false
        let found = try await wait(4) { () -> (element: AXUIElement, label: String, twin: Bool)? in
            var box = UI.element(field, kAXParentAttribute)
            for _ in 0..<6 {
                guard let here = box, !["AXWebArea", "AXWindow", "AXApplication"].contains(UI.string(here, kAXRoleAttribute)) else { return nil }
                let rows = self.labelled(here, except: field)
                if rows.count > 1 { readable = true }
                switch ChatMatch.pick(name, from: rows.map(\.label)) {
                case .one(let i): several = []; return (rows[i].element, rows[i].label, ChatMatch.hasTwin(rows[i].label, in: rows.map(\.label)))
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
            throw Failure(L("Several chats in \(service.title) match “\(name)”: \(list). Please say the user name, such as @name.", "In \(service.title) passen mehrere Chats zu „\(name)“: \(list). Bitte den Benutzernamen nennen, zum Beispiel @name."))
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

    /// Beschriftung des Eingabefelds, das gerade offen ist.
    private func openComposer(_ root: AXUIElement) -> String? {
        guard let window = UI.element(root, kAXFocusedWindowAttribute) else { return nil }
        return all(window) { ["AXTextArea", "AXTextField"].contains(UI.string($0, kAXRoleAttribute)) && ChatMatch.looksLikeComposer(UI.label($0)) }.first.map { UI.label($0) }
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
