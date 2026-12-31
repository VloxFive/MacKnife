import AppKit
import ApplicationServices
import SidelightCore

/// Zugriff auf die Bedienungshilfen (AXUIElement).
enum UI {
    static func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }
    static func string(_ e: AXUIElement, _ name: String) -> String { attr(e, name) as? String ?? "" }
    static func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = attr(e, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
    static func children(_ e: AXUIElement) -> [AXUIElement] { attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    static func pid(_ e: AXUIElement) -> pid_t { var p: pid_t = 0; AXUIElementGetPid(e, &p); return p }

    static func app(_ pid: pid_t) -> AXUIElement {
        let a = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(a, 0.5)
        // Electron- und Chrome-Apps liefern ihren Baum erst auf Anfrage.
        AXUIElementSetAttributeValue(a, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        return a
    }

    static func isSecure(_ e: AXUIElement) -> Bool {
        string(e, kAXSubroleAttribute) == "AXSecureTextField" || string(e, kAXRoleAttribute) == "AXSecureTextField"
    }

    static func label(_ e: AXUIElement) -> String {
        for a in [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute] {
            let s = string(e, a)
            if !s.isEmpty { return s }
        }
        return innerLabel(e, string(e, kAXRoleAttribute)) ?? string(e, kAXHelpAttribute)
    }
    /// Text im Element selbst oder in seinen Kindern, wenn Titel und Beschreibung fehlen.
    private static func innerLabel(_ e: AXUIElement, _ role: String) -> String? {
        if role == "AXStaticText" { return string(e, kAXValueAttribute) }
        if ["AXButton", "AXLink", "AXRow", "AXCell", "AXMenuItem"].contains(role) {
            // Text steckt oft ein bis zwei Ebenen tiefer.
            func collect(_ n: AXUIElement, _ depth: Int) -> [String] {
                if string(n, kAXRoleAttribute) == "AXStaticText" { return [string(n, kAXValueAttribute)] }
                return depth < 4 ? children(n).prefix(6).flatMap { collect($0, depth + 1) } : []
            }
            let texts = collect(e, 0).filter { !$0.isEmpty }
            if !texts.isEmpty { return texts.joined(separator: " ") }
        }
        return nil
    }

    static func info(_ e: AXUIElement) -> ElementInfo {
        let app = NSRunningApplication(processIdentifier: pid(e))
        return ElementInfo(app: app?.localizedName ?? "", bundleID: app?.bundleIdentifier ?? "",
                           role: string(e, kAXRoleAttribute), label: String(label(e).prefix(120)), isSecure: isSecure(e))
    }

    static let interesting: Set<String> = ["AXButton", "AXLink", "AXTextField", "AXTextArea", "AXSearchField", "AXComboBox",
        "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXMenuItem", "AXSlider", "AXRow", "AXCell",
        "AXStaticText", "AXHeading", "AXImage", "AXSecureTextField", "AXDisclosureTriangle", "AXTab"]

    /// Vorderstes Fenster als kompakter Text. Die Nummer jeder Zeile ist der Index in `elements`.
    static func webArea(_ root: AXUIElement) -> AXUIElement? {
        var queue = [root], i = 0
        while i < queue.count, i < 800 {
            if string(queue[i], kAXRoleAttribute) == "AXWebArea" { return queue[i] }
            queue += children(queue[i]); i += 1
        }
        return nil
    }

    struct Snapshot: @unchecked Sendable {
        var text: String, elements: [AXUIElement], hasWebPage: Bool, webCount: Int, loaded: Bool
    }

    /// Alles auf einmal abfragen: Jede einzelne Frage an die andere App kostet Zeit, bei 200 Elementen spürbar.
    /// Der Wert ist absichtlich nicht dabei, weil Passwortfelder nie gelesen werden.
    private static let batch = [kAXRoleAttribute, kAXChildrenAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
                                kAXSubroleAttribute, kAXPlaceholderValueAttribute, kAXHelpAttribute] as CFArray

    static func snapshot(pid: pid_t) -> Snapshot {
        let root = app(pid)
        let window = element(root, kAXFocusedWindowAttribute) ?? (attr(root, kAXWindowsAttribute) as? [AXUIElement])?.first
        guard let window else { return Snapshot(text: "Kein Fenster offen.", elements: [], hasWebPage: false, webCount: 0, loaded: true) }
        let web = webArea(window)
        var lines = ["Fenster: \(string(window, kAXTitleAttribute))"]
        var elements: [AXUIElement] = []
        var visited = 0
        var limit = 90
        var deadline = Date().addingTimeInterval(1)
        var skip = web
        var cut = false
        func walk(_ e: AXUIElement, _ depth: Int) {
            if let skip, CFEqual(skip, e) { return }
            guard elements.count < limit, visited < 8000, Date() < deadline else { cut = true; return }
            guard depth < 70 else { return }
            visited += 1
            var raw: CFArray?
            AXUIElementCopyMultipleAttributeValues(e, batch, [], &raw)
            let values = raw as? [AnyObject] ?? []
            func text(_ i: Int) -> String { i < values.count ? values[i] as? String ?? "" : "" }
            let role = text(0)
            let kids = values.count > 1 ? values[1] as? [AXUIElement] ?? [] : []
            if interesting.contains(role) {
                let secure = role == "AXSecureTextField" || text(4) == "AXSecureTextField"
                let direct = [text(2), text(3), text(5)].first { !$0.isEmpty }
                let name = String((direct ?? innerLabel(e, role) ?? text(6)).replacingOccurrences(of: "\n", with: " ").prefix(80))
                var value = ""
                if !secure, ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXSlider", "AXStaticText"].contains(role),
                   let v = attr(e, kAXValueAttribute) {
                    value = String("\(v)".replacingOccurrences(of: "\n", with: " ").prefix(80))
                }
                // Bei Anzeigen (z. B. Rechner-Display) steckt der Inhalt im Wert, nicht in der Beschriftung.
                if role == "AXStaticText", value == name { value = "" }
                let textless = name.isEmpty && value.isEmpty && ["AXStaticText", "AXImage", "AXCell", "AXRow", "AXHeading"].contains(role)
                if !textless {
                    let kind = secure ? "Passwortfeld(gesperrt)" : String(role.dropFirst(2))
                    lines.append("\(elements.count) \(kind) \"\(name)\"" + (value.isEmpty ? "" : " = \"\(value)\""))
                    elements.append(e)
                    // Der Text steckt schon in der Zeile, die Unterelemente würden ihn nur wiederholen.
                    if role == "AXLink" || role == "AXButton", !name.isEmpty { return }
                }
            }
            for child in kids { walk(child, depth + 1) }
        }
        if web == nil { limit = 220; deadline = Date().addingTimeInterval(2.5) }
        // Die Elemente stehen auch außerhalb des sichtbaren Bereichs im Baum: Scrollen hilft hier nicht.
        let note = "(Liste gekürzt, es gibt weitere Elemente. Fehlt etwas, nutze die Suche der App oder screenshot.)"
        walk(window, 0)
        if cut { lines.append(note); cut = false }
        var webCount = 0
        if let web {
            let outside = elements.count
            skip = nil; limit = 220; visited = 0; deadline = Date().addingTimeInterval(2)
            lines.append("Webinhalt:")
            walk(web, 0)
            if cut { lines.append(note) }
            webCount = elements.count - outside
        }
        let loaded = web.map { attr($0, "AXLoaded") as? Bool ?? true } ?? true
        return Snapshot(text: lines.joined(separator: "\n"), elements: elements, hasWebPage: web != nil, webCount: webCount, loaded: loaded)
    }

    static func center(_ e: AXUIElement) -> CGPoint? {
        guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &point)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        guard size.width > 1, size.height > 1 else { return nil }
        return CGPoint(x: point.x + size.width / 2, y: point.y + size.height / 2)
    }

    static func hitTest(_ p: CGPoint) -> AXUIElement? {
        var e: AXUIElement?
        AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &e)
        return e
    }
}

/// Wartet auf UI-Änderungen statt feste Zeit zu schlafen.
final class UIWaiter {
    private var observer: AXObserver?
    private var last: Date?

    init(pid: pid_t) {
        let callback: AXObserverCallback = { _, _, _, ref in
            Unmanaged<UIWaiter>.fromOpaque(ref!).takeUnretainedValue().last = Date()
        }
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { return }
        let app = AXUIElementCreateApplication(pid)
        for n in [kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification, kAXWindowCreatedNotification,
                  kAXValueChangedNotification, kAXUIElementDestroyedNotification, kAXLayoutChangedNotification,
                  kAXTitleChangedNotification, kAXMenuClosedNotification] {
            AXObserverAddNotification(observer, app, n as CFString, Unmanaged.passUnretained(self).toOpaque())
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
    deinit {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
    }

    /// Fertig, sobald nach der ersten Änderung 80 ms Ruhe ist. Ohne Änderung nach `idle` Sekunden.
    @MainActor
    func settle(idle: Double = 0.4, max: Double = 1.5, quiet: Double = 0.08) async throws {
        let start = Date()
        while Date().timeIntervalSince(start) < max {
            try await Task.sleep(for: .milliseconds(20))
            if let last { if Date().timeIntervalSince(last) > quiet { return } }
            else if Date().timeIntervalSince(start) > idle { return }
        }
    }
}
