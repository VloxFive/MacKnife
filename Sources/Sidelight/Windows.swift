import AppKit
import ScreenCaptureKit
import SidelightCore

/// Ein Fenster oder eine App, die gerade keines zeigt.
struct WindowItem: Identifiable, @unchecked Sendable {
    let id: String, pid: pid_t, name: String, title: String
    var window: CGWindowID = 0
    var element: AXUIElement?
    var minimized = false
    /// Von oben links gemessen, wie bei den Bedienungshilfen.
    var frame = CGRect.zero
    var app: NSRunningApplication? { NSRunningApplication(processIdentifier: pid) }
}

/// Liest und steuert Fenster über die Bedienungshilfen. Alles abseits des Hauptthreads: Eine hängende App darf MacKnife nicht anhalten.
enum Windows {
    private typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    /// Einziger Weg von einem Fenster der Bedienungshilfen zu seinem Bild. Nicht dokumentiert, fehlt er, gibt es nur das Symbol der App.
    private static let getWindow: GetWindow? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow").map { unsafeBitCast($0, to: GetWindow.self) }

    /// Nicht `UI.app`: Das schaltete in jeder Electron-App den ganzen Baum für Bedienungshilfen ein.
    static func element(_ pid: pid_t) -> AXUIElement {
        let e = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(e, 0.25)
        return e
    }
    static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = UI.attr(e, kAXPositionAttribute), let s = UI.attr(e, kAXSizeAttribute), CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var at = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &at), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: at, size: size)
    }
    private static func set(_ e: AXUIElement, _ f: CGRect) {
        var at = f.origin, size = f.size
        // Größe, Ort, Größe: macOS begrenzt die Größe nach dem Bildschirm, auf dem das Fenster gerade steht.
        func resize() { if let v = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(e, kAXSizeAttribute as CFString, v) } }
        resize()
        if let v = AXValueCreate(.cgPoint, &at) { AXUIElementSetAttributeValue(e, kAXPositionAttribute as CFString, v) }
        resize()
    }

    struct Source: Sendable { let pid: pid_t, name: String }
    /// Alle Fenster dieser Apps. `recent`: zuletzt benutzte Apps zuerst. `bare`: auch Apps, die gerade kein Fenster zeigen.
    static func read(_ apps: [Source], recent: [pid_t], bare: Bool) async -> [WindowItem] {
        await Task.detached(priority: .userInteractive) {
            let shown = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            var depth: [CGWindowID: Int] = [:]
            for (i, w) in shown.enumerated() { if let id = w[kCGWindowNumber as String] as? CGWindowID { depth[id] = i } }
            // Gleichzeitig fragen: Eine träge App hält die anderen nicht auf.
            let found = await withTaskGroup(of: [WindowItem].self) { g in
                for a in apps { g.addTask { await at(a.pid) { windows(a) } } }
                return await g.reduce(into: []) { $0 += $1 }
            }
            let front = found.filter { !$0.minimized && depth[$0.window] != nil }.sorted { depth[$0.window]! < depth[$1.window]! }
            let small = found.filter { $0.minimized }
            let hidden = found.filter { !$0.minimized && depth[$0.window] == nil }
            let with = Set(found.map(\.pid))
            let empty = bare ? apps.filter { !with.contains($0.pid) }.map { WindowItem(id: "app-\($0.pid)", pid: $0.pid, name: $0.name, title: "") } : []
            func rank(_ i: WindowItem) -> Int { recent.firstIndex(of: i.pid) ?? 999 }
            return WindowPlan.merge(front, hidden + empty, rank: rank) + small.sorted { rank($0) < rank($1) }
        }.value
    }
    private static func windows(_ a: Source) -> [WindowItem] {
        let list = UI.attr(element(a.pid), kAXWindowsAttribute) as? [AXUIElement] ?? []
        return list.enumerated().compactMap { i, e in
            AXUIElementSetMessagingTimeout(e, 0.25)
            guard [kAXStandardWindowSubrole, kAXDialogSubrole].contains(UI.string(e, kAXSubroleAttribute)) else { return nil }
            var id: CGWindowID = 0
            _ = getWindow?(e, &id)
            return WindowItem(id: id > 0 ? "\(id)" : "\(a.pid)-\(i)", pid: a.pid, name: a.name, title: UI.string(e, kAXTitleAttribute), window: id, element: e,
                              minimized: UI.attr(e, kAXMinimizedAttribute) as? Bool ?? false, frame: frame(e) ?? .zero)
        }
    }

    /// Bilder nacheinander liefern, sobald sie da sind.
    static func shots(_ items: [WindowItem], width: Int, _ done: @escaping @MainActor @Sendable (CGWindowID, CGImage) -> Void) async {
        guard CGPreflightScreenCaptureAccess(), let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) else { return }
        let byID = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { a, _ in a })
        var queue = items.filter { $0.window > 0 && !$0.minimized }.compactMap { byID[$0.window] }[...]
        await withTaskGroup(of: (CGWindowID, CGImage?).self) { g in
            func next() {
                guard !Task.isCancelled, let w = queue.popFirst(), w.frame.width > 1, w.frame.height > 1 else { return }
                g.addTask {
                    let c = SCStreamConfiguration()
                    let scale = min(2, Double(width) / w.frame.width)
                    c.width = max(1, Int(w.frame.width * scale)); c.height = max(1, Int(w.frame.height * scale))
                    c.showsCursor = false; c.ignoreShadowsSingleWindow = true
                    return (w.windowID, try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: c))
                }
            }
            for _ in 0..<4 { next() }
            for await (id, image) in g { if let image { await done(id, image) }; next() }
        }
    }

    // MARK: Steuern

    /// Fenster fremder Apps im Hintergrund, eigene auf dem Hauptthread: Die führt macOS direkt hier aus, und AppKit stürzt sonst ab.
    private static func at<T: Sendable>(_ pid: pid_t, _ work: @escaping @Sendable () -> T) async -> T {
        if pid == getpid() { return await MainActor.run(body: work) }
        return await Task.detached(priority: .userInteractive, operation: work).value
    }

    static func focus(_ i: WindowItem) async {
        guard let e = i.element else {
            // Kein Fenster hier: wie ein Klick im Dock. macOS wechselt dann selbst zum richtigen Schreibtisch.
            guard let url = i.app?.bundleURL else { return }
            let c = NSWorkspace.OpenConfiguration(); c.activates = true
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: c)
            return
        }
        i.app?.unhide()
        await at(i.pid) {
            if i.minimized { AXUIElementSetAttributeValue(e, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
            AXUIElementSetAttributeValue(e, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(e, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(element(i.pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
        i.app?.activate()
    }
    static func close(_ i: WindowItem) async {
        guard let e = i.element else { return }
        // Der eigene Schließen-Knopf des Fensters: Die App fragt dann selbst, ob noch etwas zu sichern ist.
        await at(i.pid) { if let b = UI.element(e, kAXCloseButtonAttribute) { AXUIElementPerformAction(b, kAXPressAction as CFString) } }
    }
    static func minimize(_ i: WindowItem) async {
        guard let e = i.element else { return }
        await at(i.pid) { _ = AXUIElementSetAttributeValue(e, kAXMinimizedAttribute as CFString, i.minimized ? kCFBooleanFalse : kCFBooleanTrue) }
    }
    static func place(_ i: WindowItem, _ f: CGRect) async {
        guard let e = i.element else { return }
        let full = await at(i.pid) {
            if i.minimized { AXUIElementSetAttributeValue(e, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
            // Im Vollbild nimmt ein Fenster keine neue Größe an.
            return UI.attr(e, "AXFullScreen") as? Bool == true && AXUIElementSetAttributeValue(e, "AXFullScreen" as CFString, kCFBooleanFalse) == .success
        }
        if full { try? await Task.sleep(for: .milliseconds(900)) }
        await at(i.pid) { set(e, f) }
    }

    /// Zwischen AppKit (von unten) und Bedienungshilfen (von oben) umrechnen. Gilt in beide Richtungen.
    @MainActor static func flip(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - r.maxY, width: r.width, height: r.height)
    }
}

/// Fängt Cmd+Tab ab. Eigener Thread, damit Tippen nie auf MacKnife wartet. Passwortfelder sperren ihn, dort gilt der Wechsler von macOS.
final class SwitchTap: @unchecked Sendable {
    private let lock = NSLock()
    private var keys = SwitchKeys(), tap: CFMachPort?, loop: CFRunLoop?
    private let action: @MainActor @Sendable (SwitchKeys.Action) -> Void
    init(_ action: @escaping @MainActor @Sendable (SwitchKeys.Action) -> Void) { self.action = action }
    var on: Bool { lock.withLock { tap != nil } }

    func start() -> Bool {
        guard !on else { return true }
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) { $0 | 1 << CGEventMask($1.rawValue) }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, e, ref in
            Unmanaged<SwitchTap>.fromOpaque(ref!).takeUnretainedValue().take(type, e) ? nil : Unmanaged.passUnretained(e)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        lock.withLock { tap = t; keys.reset() }
        let thread = Thread { [self] in
            let source = CFMachPortCreateRunLoopSource(nil, t, 0)
            lock.withLock { loop = CFRunLoopGetCurrent() }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            // Gleich wieder abgeschaltet: nicht erst anfangen, sonst bliebe der Thread für immer.
            while on, lock.withLock({ tap === t }) { CFRunLoopRunInMode(.defaultMode, 2, false) }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }
    func stop() {
        let (t, l) = lock.withLock { let old = (tap, loop); tap = nil; loop = nil; keys.reset(); return old }
        if let t { CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t) }
        if let l { CFRunLoopStop(l) }
    }
    /// Von außen beendet, z. B. per Klick.
    func reset() { lock.withLock { keys.reset() } }

    private func take(_ type: CGEventType, _ e: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = lock.withLock({ tap }) { CGEvent.tapEnable(tap: t, enable: true) }
            return false
        }
        let f = e.flags, cmd = f.contains(.maskCommand)
        let (swallow, next): (Bool, SwitchKeys.Action?) = lock.withLock {
            switch type {
            case .flagsChanged: return (false, keys.flags(cmd: cmd))
            case .keyDown: return keys.down(Int(e.getIntegerValueField(.keyboardEventKeycode)), cmd: cmd, shift: f.contains(.maskShift), other: f.contains(.maskControl) || f.contains(.maskAlternate),
                                               again: e.getIntegerValueField(.keyboardEventAutorepeat) != 0)
            case .keyUp: return (keys.active, nil)
            default: return (false, nil)
            }
        }
        if let next { DispatchQueue.main.async { MainActor.assumeIsolated { self.action(next) } } }
        return swallow
    }
}
