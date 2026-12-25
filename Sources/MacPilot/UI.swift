import AppKit
import ApplicationServices
import MacPilotCore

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
        let role = string(e, kAXRoleAttribute)
        if role == "AXStaticText" { return string(e, kAXValueAttribute) }
        if ["AXButton", "AXLink", "AXRow", "AXCell", "AXMenuItem"].contains(role) {
            // Text steckt oft ein bis zwei Ebenen tiefer.
            let texts = children(e).prefix(6).flatMap { [$0] + children($0).prefix(4) }
                .filter { string($0, kAXRoleAttribute) == "AXStaticText" }.map { string($0, kAXValueAttribute) }
            if !texts.isEmpty { return texts.joined(separator: " ") }
        }
        return string(e, kAXHelpAttribute)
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
    static func snapshot(pid: pid_t) -> (text: String, elements: [AXUIElement]) {
        let root = app(pid)
        let window = element(root, kAXFocusedWindowAttribute) ?? (attr(root, kAXWindowsAttribute) as? [AXUIElement])?.first
        guard let window else { return ("Kein Fenster offen.", []) }
        var lines = ["Fenster: \(string(window, kAXTitleAttribute))"]
        var elements: [AXUIElement] = []
        var visited = 0
        let deadline = Date().addingTimeInterval(1.5)
        func walk(_ e: AXUIElement, _ depth: Int) {
            guard elements.count < 150, visited < 2500, depth < 30, Date() < deadline else { return }
            visited += 1
            let role = string(e, kAXRoleAttribute)
            if interesting.contains(role) {
                let secure = isSecure(e)
                let name = String(label(e).replacingOccurrences(of: "\n", with: " ").prefix(80))
                var value = ""
                if !secure, ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXSlider"].contains(role),
                   let v = attr(e, kAXValueAttribute) {
                    value = String("\(v)".replacingOccurrences(of: "\n", with: " ").prefix(80))
                }
                let textless = name.isEmpty && value.isEmpty && ["AXStaticText", "AXImage", "AXCell", "AXRow", "AXHeading"].contains(role)
                if !textless {
                    let kind = secure ? "Passwortfeld(gesperrt)" : String(role.dropFirst(2))
                    lines.append("\(elements.count) \(kind) \"\(name)\"" + (value.isEmpty ? "" : " = \"\(value)\""))
                    elements.append(e)
                }
            }
            for child in children(e) { walk(child, depth + 1) }
        }
        walk(window, 0)
        return (lines.joined(separator: "\n"), elements)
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
    func settle(idle: Double = 0.4, max: Double = 1.5) async throws {
        let start = Date()
        while Date().timeIntervalSince(start) < max {
            try await Task.sleep(for: .milliseconds(20))
            if let last { if Date().timeIntervalSince(last) > 0.08 { return } }
            else if Date().timeIntervalSince(start) > idle { return }
        }
    }
}
