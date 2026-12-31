import AppKit
import SidelightCore

/// Merkt sich, wo der Benutzer gerade arbeitet, und holt diese App zurück, falls sich eine der genannten nach vorne drängt.
@MainActor
struct FocusGuard {
    private let front = NSWorkspace.shared.frontmostApplication
    private let pushy: Set<String>
    init(_ pushy: Set<String>) { self.pushy = pushy }

    func restore() {
        guard let front, !front.isTerminated, !pushy.contains(front.bundleIdentifier ?? ""),
              let now = NSWorkspace.shared.frontmostApplication, now.processIdentifier != front.processIdentifier,
              // Hat der Benutzer inzwischen selbst gewechselt, bleibt es dabei.
              pushy.contains(now.bundleIdentifier ?? "") else { return }
        front.activate()
    }
}

/// Startet Anrufe über die Karte „Anrufen“, die macOS seit Version 26 zeigt, ohne dass eine App nach vorne kommt.
@MainActor
struct Caller {
    static let apps: Set<String> = ["com.apple.FaceTime", "com.apple.mobilephone"]
    /// Je nach Version von macOS zeichnet ein anderes Programm die Karte.
    private static let hosts = ["com.apple.MenuBarAgent", "com.apple.notificationcenterui", "com.apple.controlcenter", "com.apple.UserNotificationCenter", "com.apple.FaceTime", "com.apple.mobilephone"]
    let log: ActionLog?

    private final class Button {
        let element: AXUIElement, label: String
        var host = ""
        /// Texte der Gruppen um den Knopf, von innen nach außen. `calls`: Anrufen-Knöpfe in dieser Gruppe.
        var levels: [(texts: [String], calls: Int)] = []
        init(_ element: AXUIElement, _ label: String) { self.element = element; self.label = label }

        func belongs(to name: String, _ handle: String, _ names: [String]) -> Bool {
            for level in levels {
                // Ab hier gehört noch eine andere Karte dazu.
                if level.calls > 1 { return false }
                if CallCard.matches(texts: level.texts, name: name, handle: handle, names: names) { return true }
                if CallCard.fromUnknownNumber(texts: level.texts, name: name, names: names), host == "com.apple.MenuBarAgent" { return true }
            }
            return false
        }
    }

    private func buttons() -> [Button] {
        var found: [Button] = []
        for host in Self.hosts {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: host) {
                let root = AXUIElementCreateApplication(app.processIdentifier)
                AXUIElementSetMessagingTimeout(root, 0.5)
                var windows = UI.attr(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
                // Live-Aktivitäten hängen an der Menüleiste, nicht in einem Fenster.
                if let bar = UI.element(root, "AXExtrasMenuBar") { windows.append(bar) }
                // Dieselbe Karte kann über das Fenster und über die Menüleiste erreichbar sein.
                for button in windows.flatMap(scan) where !found.contains(where: { CFEqual($0.element, button.element) }) { found.append(button) }
                for b in found where b.host.isEmpty { b.host = host }
            }
        }
        return found
    }

    private func scan(_ window: AXUIElement) -> [Button] {
        var visited = 0
        let deadline = Date().addingTimeInterval(0.8)
        func walk(_ e: AXUIElement, _ depth: Int) -> (texts: [String], buttons: [Button]) {
            guard depth < 25, visited < 1500, Date() < deadline else { return ([], []) }
            visited += 1
            // In der Menüleiste hängen auch die Menüs aller anderen Apps. Die Karte ist eine Live-Aktivität und liegt nicht darin.
            if depth > 0, UI.string(e, kAXRoleAttribute) == kAXApplicationRole { return ([], []) }
            let own = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].map { UI.string(e, $0) }.filter { !$0.isEmpty }
            var texts = own, buttons: [Button] = []
            for child in UI.children(e) {
                let inner = walk(child, depth + 1)
                texts += inner.texts; buttons += inner.buttons
            }
            if ["AXButton", "AXMenuButton"].contains(UI.string(e, kAXRoleAttribute)) {
                buttons.append(Button(e, texts.first { CallCard.isCall($0) || CallCard.isEnd($0) } ?? texts.first ?? ""))
            }
            let calls = buttons.filter { CallCard.isCall($0.label) }.count
            for button in buttons { button.levels.append((texts, calls)) }
            return (texts, buttons)
        }
        return walk(window, 0).buttons
    }

    func call(name: String, handle: String, url: URL) async throws {
        guard AXIsProcessTrusted() else {
            throw Failure(L("Accessibility is off. Sidelight needs it to press the call button.", "Bedienungshilfen sind aus. Sidelight braucht sie, um den Anrufen-Knopf zu drücken."))
        }
        let focus = FocusGuard(Self.apps)
        defer { focus.restore() }
        let names = ContactLookup.names(for: handle)
        // Eine alte, nie angeklickte Karte würde sonst mit der neuen verwechselt.
        let old = buttons()
        for card in old.filter({ CallCard.isCall($0.label) }) {
            guard let around = card.levels.dropFirst().first?.texts,
                  let cancel = old.first(where: { CallCard.isCancel($0.label) && $0.levels.dropFirst().first?.texts == around }) else { continue }
            AXUIElementPerformAction(cancel.element, kAXPressAction as CFString)
            try await Task.sleep(for: .milliseconds(700))
        }
        let before = buttons()
        guard !before.contains(where: { CallCard.isEnd($0.label) }) else {
            throw Failure(L("A call is already running.", "Es läuft schon ein Anruf."))
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        _ = try await NSWorkspace.shared.open(url, configuration: config)

        // Die Karte erscheint erst nach einem Moment.
        var target: Button?
        var last: [Button] = []
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(200))
            focus.restore()
            last = buttons()
            // Ältere Versionen von macOS rufen ohne Karte sofort an.
            if last.contains(where: { CallCard.isEnd($0.label) }) { return }
            let new = last.filter { b in
                CallCard.isCall(b.label) && !before.contains { CFEqual($0.element, b.element) } && b.belongs(to: name, handle, names)
            }
            if new.count == 1 { target = new[0]; break }
        }
        guard let target else {
            // Nur kurze Knopfnamen. Das Protokoll bleibt auf dem Mac.
            log?.write("call", "card not found; buttons: " + last.map(\.label).filter { CallCard.isCall($0) || $0.count < 14 }.joined(separator: ", "))
            throw Failure(L("macOS did not show a call button for \(name) that I could recognize. No call was started by Sidelight; if a card is showing, click “Call” there.",
                            "macOS hat keinen Anrufen-Knopf für \(name) gezeigt, den ich sicher erkenne. Sidelight hat nicht angerufen. Ist oben eine Karte zu sehen, klick dort auf „Anrufen“."))
        }
        let pressed = AXUIElementPerformAction(target.element, kAXPressAction as CFString)
        // Bei Zeitüberschreitung kann der Druck angekommen sein: nachsehen statt noch einmal drücken.
        guard pressed == .success || pressed == .cannotComplete else {
            throw Failure(L("The call button could not be pressed.", "Der Anrufen-Knopf ließ sich nicht drücken."))
        }
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(200))
            focus.restore()
            last = buttons()
            if last.contains(where: { CallCard.isEnd($0.label) }) {
                #if TESTLAUF
                // Nach dem Probeanruf wieder auflegen.
                try await Task.sleep(for: .seconds(6))
                if let end = buttons().first(where: { CallCard.isEnd($0.label) }) { AXUIElementPerformAction(end.element, kAXPressAction as CFString) }
                #endif
                return
            }
        }
        log?.write("call", "pressed, no running call seen; buttons: " + last.map(\.label).filter { $0.count < 14 }.joined(separator: ", "))
        throw Failure(L("I pressed the call button, but cannot see a running call. Please check.", "Ich habe den Anrufen-Knopf gedrückt, sehe aber keinen laufenden Anruf. Bitte sieh nach."))
    }
}
