import AppKit
import SidelightCore

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ m: String) { errorDescription = m }
}

/// Führt geprüfte Aktionen aus. Wird nur vom `Gate` aufgerufen.
@MainActor
final class Executor {
    let catalog: AppCatalog
    /// Die App, die bedient wird (beim Aufruf die vorderste).
    var target: NSRunningApplication?
    /// Ziel des nächsten Klicks bzw. der nächsten Eingabe.
    var element: AXUIElement?
    var point: CGPoint?
    /// Gesetzt, wenn unklar ist, ob der letzte Klick etwas ausgelöst hat.
    var unsure = false
    /// Auftrag kommt von Claude: Terminals, Editoren und Claude selbst sind tabu.
    var remote = false
    private let log: ActionLog?

    init(catalog: AppCatalog, log: ActionLog? = nil) { self.catalog = catalog; self.log = log }

    private func guardRemote(_ action: Action) throws {
        guard remote else { return }
        let bundle: String?
        switch action {
        case .openApp(let name): bundle = catalog.url(for: name).flatMap { Bundle(url: $0)?.bundleIdentifier }
        case .click(let e), .setValue(let e, _): bundle = e.bundleID
        case .typeText, .pressKey, .menu, .scroll: bundle = target?.bundleIdentifier
        default: bundle = nil
        }
        if let bundle, Safety.offLimitsForRemote(bundle) { throw Failure("Diese App darf Claude nicht steuern.") }
    }

    func perform(_ action: Action) async throws -> String {
        try guardRemote(action)
        switch action {
        case .openApp(let name):
            guard let url = catalog.url(for: name) else { throw Failure("App „\(name)“ nicht gefunden.") }
            let app = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
            try await waitForFront(app)
            return "\(name) ist offen."
        case .openURL(let url, let browser):
            let app: NSRunningApplication
            if let browser {
                guard let appURL = catalog.url(for: browser) else { throw Failure("\(browser) nicht gefunden.") }
                app = try await NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: .init())
            } else {
                app = try await NSWorkspace.shared.open(url, configuration: .init())
            }
            try await waitForFront(app)
            return "\(url.host ?? "Seite") geöffnet."
        case .setVolume(let v):
            try script("set volume output volume \(min(100, max(0, v)))"); return "Lautstärke \(v) %."
        case .changeVolume(let d):
            try script("set volume output volume ((output volume of (get volume settings)) + (\(d)))"); return d > 0 ? "Lauter." : "Leiser."
        case .mute(let m):
            try script("set volume output muted \(m)"); return m ? "Ton aus." : "Ton an."
        case .darkMode(let on):
            try script("tell application \"System Events\" to tell appearance preferences to set dark mode to \(on)")
            return "Dark Mode \(on ? "an" : "aus")."
        case .setTimer(let seconds):
            guard (1...86_400).contains(seconds) else { throw Failure("Timer nur zwischen 1 Sekunde und 24 Stunden.") }
            let end = Timers.shared.start(seconds: seconds)
            return "Timer auf \(Action.duration(seconds)) gestellt, klingelt um \(end.formatted(date: .omitted, time: .shortened))."
        case .call(let name, let handle, let video):
            guard CallBook.direct(handle) == handle, let encoded = handle.addingPercentEncoding(withAllowedCharacters: .urlUserAllowed.union(CharacterSet(charactersIn: "@"))),
                  let url = URL(string: "\(video ? "facetime" : "facetime-audio")://\(encoded)") else { throw Failure("Ungültige Nummer.") }
            guard NSWorkspace.shared.open(url) else { throw Failure("FaceTime ließ sich nicht öffnen.") }
            // Ohne Nummer: Der Text kann an die KI oder an Claude zurückgehen.
            return "FaceTime-Anruf an \(CallBook.direct(name) == nil ? name : "die Nummer") gestartet."
        case .showTimers:
            return Timers.shared.list()
        case .cancelTimers(let seconds):
            return Timers.shared.cancel(seconds)
        case .createNote(let text):
            let html = text.split(separator: "\n", omittingEmptySubsequences: false)
                .map { "<div>\($0.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;"))</div>" }.joined()
            try script("tell application \"Notes\"\nshow (make new note with properties {body:\(quote(html))})\nactivate\nend tell")
            return "Notiz erstellt."
        case .deleteNote(let title):
            // Nur bei genau einem Treffer; schon Gelöschtes bleibt unberührt, sonst wäre es endgültig weg.
            let found = try script("""
            tell application "Notes"
                set hits to {}
                set places to {}
                repeat with f in folders
                    if name of f is not in {"Recently Deleted", "Zuletzt gelöscht"} then
                        repeat with n in (notes of f whose name is \(quote(title)))
                            considering case
                                if name of n is \(quote(title)) then
                                    set end of hits to contents of n
                                    set end of places to name of f
                                end if
                            end considering
                        end repeat
                    end if
                end repeat
                if (count of hits) is 1 then delete item 1 of hits
                set AppleScript's text item delimiters to ", "
                return ((count of hits) as text) & "|" & (places as text)
            end tell
            """, app: "Notizen").split(separator: "|", omittingEmptySubsequences: false)
            switch found.first {
            case "1": return "„\(title)“ liegt in „Zuletzt gelöscht“."
            case "0": throw Failure("Keine Notiz mit genau dem Titel „\(title)“. Nichts gelöscht.")
            default: throw Failure("Mehrere Notizen heißen „\(title)“ (Ordner: \(found.last ?? "")). Nichts gelöscht. Frag den Benutzer, welche gemeint ist.")
            }
        case .trashFile(let folder, let name):
            guard ["Desktop", "Documents", "Downloads"].contains(folder), !name.contains("/"), !name.hasPrefix(".") else {
                throw Failure("Nur Dateien direkt auf dem Schreibtisch, in Dokumente oder Downloads.")
            }
            let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(folder).appendingPathComponent(name)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
                throw Failure("Datei \(name) nicht gefunden in \(folder).")
            }
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            } catch {
                // Ohne Ordnerzugriff nichts umgehen, sondern sagen, wo man ihn erlaubt.
                guard (try? FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) != nil else {
                    throw Failure("Kein Zugriff auf \(folder): Systemeinstellungen › Datenschutz & Sicherheit › Dateien & Ordner › Sidelight.")
                }
                // Ordner lesbar, Verschieben trotzdem abgelehnt (z. B. iCloud Drive): Der Finder erledigt das.
                let e = error as NSError
                log?.write("hinweis", "Papierkorb direkt abgelehnt (\(e.domain) \(e.code), \((e.userInfo[NSUnderlyingErrorKey] as? NSError)?.code ?? 0)), nutze Finder.")
                try script("tell application \"Finder\" to delete (POSIX file \(quote(url.path)) as alias)", app: "Finder")
            }
            return "\(name) liegt im Papierkorb."
        case .runShortcut(let name):
            return try await process("/usr/bin/shortcuts", ["run", name])
        case .runAppleScript(let source):
            return try await process("/usr/bin/osascript", ["-e", source])
        case .click(let info):
            if target != nil { try await bringToFront() }
            try await click()
            let name = info.label.isEmpty ? info.role : info.label
            return unsure ? "Unklar, ob der Klick gewirkt hat (\(name)). Prüfe den Bildschirm." : "Geklickt: \(name)"
        case .setValue(_, let text):
            guard let element else { throw Failure("Element fehlt.") }
            let waiter = UIWaiter(pid: UI.pid(element))
            AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            guard AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, text as CFString) == .success else {
                throw Failure("Feld lässt sich nicht direkt füllen. Klick hinein und nutze type_text.")
            }
            try await waiter.settle(idle: 0.15)
            return "Eingetragen."
        case .typeText(let text, _):
            let waiter = try await bringToFront()
            try type(text)
            try await waiter.settle(idle: 0.2)
            return "Getippt."
        case .pressKey(let key, _):
            let waiter = try await bringToFront()
            try press(key)
            try await waiter.settle()
            return "Taste \(key) gedrückt."
        case .menu(let path, _):
            return try await menu(path)
        case .scroll(let down, _):
            let waiter = try await bringToFront()
            guard let target, let window = UI.element(UI.app(target.processIdentifier), kAXFocusedWindowAttribute),
                  let middle = UI.center(window) else { throw Failure("Kein Fenster zum Scrollen.") }
            let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: down ? -700 : 700, wheel2: 0, wheel3: 0)
            event?.location = middle
            event?.post(tap: .cghidEventTap)
            try await waiter.settle()
            return "Gescrollt."
        }
    }

    // MARK: - Hilfen

    private func waitForFront(_ app: NSRunningApplication) async throws {
        target = app
        if !app.isActive, let url = app.bundleURL {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
        let start = Date()
        while Date().timeIntervalSince(start) < 4 {
            if app.isActive {
                let windows = UI.attr(UI.app(app.processIdentifier), kAXWindowsAttribute) as? [AXUIElement] ?? []
                // Manche Apps haben kein Fenster: nach 0,6 s reicht "aktiv".
                if !windows.isEmpty || !AXIsProcessTrusted() || Date().timeIntervalSince(start) > 0.6 { return }
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Nur für feste Skripte aus diesem Code.
    @discardableResult
    private func script(_ source: String, app: String? = nil) throws -> String {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            if error[NSAppleScript.errorNumber] as? Int == -1743 {
                throw Failure("Automation nicht erlaubt: Systemeinstellungen › Datenschutz & Sicherheit › Automation › Sidelight\(app.map { " › \($0)" } ?? "").")
            }
            throw Failure(error[NSAppleScript.errorMessage] as? String ?? "AppleScript-Fehler")
        }
        return result?.stringValue ?? ""
    }

    private func process(_ path: String, _ args: [String]) async throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        let reader = Task.detached { out.fileHandleForReading.readDataToEndOfFile() }
        let data = await withTaskCancellationHandler { await reader.value } onCancel: { p.terminate() }
        try Task.checkCancellation()
        p.waitUntilExit()
        let text = String(String(decoding: data, as: UTF8.self).prefix(2000))
        if p.terminationStatus != 0 { throw Failure(text) }
        return text.isEmpty ? "Ausgeführt." : text
    }

    private func click() async throws {
        if let point {
            guard let element, let now = UI.hitTest(point), UI.info(now) == UI.info(element) else {
                throw Failure("An der Stelle ist inzwischen etwas anderes.")
            }
            let waiter = UIWaiter(pid: target?.processIdentifier ?? 0)
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
            }
            try await waiter.settle()
            return
        }
        guard let element else { throw Failure("Element fehlt.") }
        let waiter = UIWaiter(pid: UI.pid(element))
        switch AXUIElementPerformAction(element, kAXPressAction as CFString) {
        case .success:
            break
        case .cannotComplete:
            // Zeitüberschreitung: Der Druck kann angekommen sein. Kein zweiter Klick.
            unsure = true
        default:
            if try await mouseClick(element) { break }
            // Ersatz: Zeile auswählen oder Fokus setzen. Kein blinder Mausklick.
            if AXUIElementSetAttributeValue(element, kAXSelectedAttribute as CFString, kCFBooleanTrue) != .success,
               AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue) != .success {
                throw Failure("Element lässt sich nicht anklicken. Versuch screenshot und click_at.")
            }
            unsure = true
        }
        try await waiter.settle()
    }

    /// Klickt mit der Maus, aber nur, wenn an der Stelle wirklich dieses Element liegt.
    private func mouseClick(_ element: AXUIElement) async throws -> Bool {
        AXUIElementPerformAction(element, "AXScrollToVisible" as CFString)
        try await UIWaiter(pid: UI.pid(element)).settle(idle: 0.15, max: 0.6)
        guard let p = UI.center(element), var hit = UI.hitTest(p) else { return false }
        var between: [String] = []
        for _ in 0..<6 {
            if CFEqual(hit, element) {
                guard Safety.clickReaches(between) else {
                    // Nicht auf Auswählen ausweichen: das sähe wie ein gelungener Klick aus.
                    throw Failure("In der Mitte dieses Elements liegt ein eigener Knopf. Lies neu und klicke gezielt das Gewünschte.")
                }
                for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
                }
                return true
            }
            between.append(UI.string(hit, kAXRoleAttribute))
            guard let parent = UI.element(hit, kAXParentAttribute) else { break }
            hit = parent
        }
        return false
    }

    /// Tasten, Klicks und Bildschirmfotos treffen die vorderste App: sicherstellen, dass das die richtige ist.
    @discardableResult
    func bringToFront() async throws -> UIWaiter {
        guard let target else { throw Failure("Keine Ziel-App.") }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != target.processIdentifier {
            try await waitForFront(target)
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier else {
            throw Failure("\(target.localizedName ?? "Ziel-App") ist nicht im Vordergrund.")
        }
        return UIWaiter(pid: target.processIdentifier)
    }

    private func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
    }

    private func type(_ text: String) throws {
        for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            try Task.checkCancellation()
            if i > 0 { key(36, .maskShift) }
            // Ein Zeichen je Ereignis: Manche Apps (Rechner) nehmen aus einem Block nur das erste.
            for character in line {
                try Task.checkCancellation()
                var chunk = Array(String(character).utf16)
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                    e?.flags = []
                    e?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                    e?.post(tap: .cghidEventTap)
                }
                usleep(2000)
            }
        }
    }

    private func press(_ combo: String) throws {
        var parts = combo.lowercased().split(separator: "+").map(String.init)
        guard let name = parts.popLast(), let code = Keys.code(for: name) else { throw Failure("Unbekannte Taste: \(combo)") }
        var flags: CGEventFlags = []
        for m in parts {
            switch m {
            case "cmd": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "alt", "option": flags.insert(.maskAlternate)
            case "ctrl": flags.insert(.maskControl)
            default: throw Failure("Unbekannte Zusatztaste: \(m)")
            }
        }
        // Sonst fängt unser eigenes Stopp-Kürzel das Escape ab.
        if code == 53 { AppController.shared?.stopKey(false) }
        key(code, flags)
        if code == 53 {
            Task { try? await Task.sleep(for: .milliseconds(100)); AppController.shared?.stopKey(true) }
        }
    }

    private func menu(_ path: [String]) async throws -> String {
        guard let target, var node = UI.element(UI.app(target.processIdentifier), kAXMenuBarAttribute) else { throw Failure("Keine Menüleiste.") }
        for (i, title) in path.enumerated() {
            var items = UI.children(node)
            if items.count == 1, UI.string(items[0], kAXRoleAttribute) == "AXMenu" { items = UI.children(items[0]) }
            let wanted = title.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .…"))
            guard let next = items.first(where: { UI.string($0, kAXTitleAttribute).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .…")) == wanted }) else {
                let have = items.map { UI.string($0, kAXTitleAttribute) }.filter { !$0.isEmpty }.joined(separator: ", ")
                throw Failure("Menüpunkt „\(title)“ fehlt (Ebene \(i + 1)). Vorhanden: \(have)")
            }
            node = next
        }
        let waiter = UIWaiter(pid: target.processIdentifier)
        guard AXUIElementPerformAction(node, kAXPressAction as CFString) == .success else { throw Failure("Menüpunkt nicht auslösbar.") }
        try await waiter.settle()
        return "Menü ausgeführt."
    }
}
