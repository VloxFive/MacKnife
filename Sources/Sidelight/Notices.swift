import AppKit
import ApplicationServices
import SidelightCore

/// Liest Mitteilungen anderer Apps und schiebt ihr Banner aus dem Bild. Dafür gibt es keine offizielle Schnittstelle:
/// MacKnife schaut wie ein Vorleseprogramm über die Bedienungshilfen zu. In der Mitteilungszentrale bleibt alles erhalten.
@MainActor
final class Notices {
    struct Notice {
        let id = "notice-" + UUID().uuidString
        let title: String, body: String, element: AXUIElement
        /// Hinweis statt Banner: bleibt stehen, bis man ihn wegklickt.
        let stays: Bool
    }
    var onNotice: (Notice) -> Void = { _ in }
    /// Kann die Notch sie gerade zeigen? Sonst bleibt das Banner, wo es ist.
    var canShow: () -> Bool = { false }
    var onGone: (String) -> Void = { _ in }
    private var shown: [Notice] = []
    var onEvent: (LogText) -> Void = { _ in }
    private var observer: AXObserver?
    private var app: AXUIElement?
    private var home: [(window: AXUIElement, place: CGPoint)] = []
    private var seen: [AXUIElement] = []
    private var check: Timer?
    private var pid: pid_t = 0
    private var ids: [CGWindowID] = []
    private var searched = Date.distantPast
    private(set) var running = false
    private static let process = "com.apple.notificationcenterui"
    private static let away = CGPoint(x: -8000, y: -8000)

    func start() {
        recover()
        guard !running, AXIsProcessTrusted(), let pid = NSRunningApplication.runningApplications(withBundleIdentifier: Self.process).first?.processIdentifier else { return }
        let callback: AXObserverCallback = { _, _, _, ref in
            let me = Unmanaged<Notices>.fromOpaque(ref!).takeUnretainedValue()
            MainActor.assumeIsolated { me.look() }
        }
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        self.app = app
        self.pid = pid
        for n in [kAXWindowCreatedNotification, kAXCreatedNotification, kAXLayoutChangedNotification] { AXObserverAddNotification(observer, app, n as CFString, Unmanaged.passUnretained(self).toOpaque()) }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        running = true
        // macOS meldet neue Banner nicht zuverlässig. Deshalb kurz nachsehen, ob das Fenster sichtbar ist; erst dann wird gelesen.
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        t.tolerance = 0.03
        RunLoop.main.add(t, forMode: .common)
        check = t
        onEvent("notification takeover on")
        look()
    }
    /// Nach einem Absturz stünde das Fenster der Mitteilungszentrale noch außerhalb des Bildschirms.
    func recover() {
        guard !running, let place = UserDefaults.standard.array(forKey: Self.key) as? [Double], place.count == 2, AXIsProcessTrusted(),
              let pid = NSRunningApplication.runningApplications(withBundleIdentifier: Self.process).first?.processIdentifier else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        for window in UI.attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] where (Self.place(window)?.x ?? 0) < -4000 { Self.move(window, CGPoint(x: place[0], y: place[1])) }
        UserDefaults.standard.removeObject(forKey: Self.key)
    }
    private static let key = "noticesHome"

    func stop() {
        guard running else { return }
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        observer = nil
        restore()
        check?.invalidate(); check = nil
        ids = []; searched = .distantPast
        app = nil; seen = []; running = false
        shown.forEach { onGone($0.id) }; shown = []
        onEvent("notification takeover off")
    }

    private var beat = 0
    private func tick() {
        beat += 1
        // Solange etwas verschoben ist, auf das Ende warten.
        if !home.isEmpty || !shown.isEmpty { if beat % 3 == 0 { look() }; return }
        if Date().timeIntervalSince(searched) > 5 {
            searched = Date()
            guard kill(pid, 0) == 0 || errno == EPERM else { stop(); return start() }
            ids = (CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? [])
                .filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid && ($0[kCGWindowLayer as String] as? Int ?? 0) > 0 }
                .compactMap { $0[kCGWindowNumber as String] as? CGWindowID }
        }
        guard !ids.isEmpty else { return }
        // Nur diese Fenster abfragen, das kostet fast nichts.
        var raw = ids.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        guard let list = CFArrayCreate(nil, &raw, raw.count, nil), let about = CGWindowListCreateDescriptionFromArray(list) as? [[String: Any]] else { return }
        if about.count < ids.count { searched = .distantPast }
        if about.contains(where: { $0[kCGWindowIsOnscreen as String] as? Bool == true }) { look() }
    }

    private static let banners: Set<String> = ["AXNotificationCenterBanner", "AXNotificationCenterAlert"]
    private func look() {
        guard let app else { return }
        var alive: [AXUIElement] = []
        let windows = UI.attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        for gone in home.map(\.window) where !windows.contains(where: { CFEqual($0, gone) }) { putBack(gone) }
        for window in windows {
            var queue = [window], i = 0, found: [AXUIElement] = [], center = false
            while i < queue.count, i < 400 {
                let e = queue[i]; i += 1
                let sub = UI.string(e, kAXSubroleAttribute)
                if Self.banners.contains(sub) { found.append(e); continue }
                // Die geöffnete Mitteilungszentrale ist dasselbe Fenster. Dort nichts verschieben.
                // Das Element für die Widgets gibt es immer, ohne geöffnete Zentrale aber ohne Größe.
                if UI.string(e, kAXIdentifierAttribute).lowercased().contains("widget"), Self.size(e).width > 1 { center = true }
                queue += UI.children(e)
            }
            if center { putBack(window); continue }
            guard !found.isEmpty else { putBack(window); continue }
            alive += found
            var readable = true
            for banner in found {
                if seen.contains(where: { CFEqual($0, banner) }) { continue }
                // Was sich nicht lesen lässt, bleibt sichtbar, sonst ginge es verloren.
                guard canShow(), let notice = Self.read(banner) else { readable = false; continue }
                shown.append(notice)
                seen.append(banner)
                if seen.count > 50 { seen.removeFirst() }
                onNotice(notice)
                onEvent("notification shown in the notch")
            }
            if readable { hide(window) }
        }
        shown.removeAll { n in
            guard !alive.contains(where: { CFEqual($0, n.element) }) else { return false }
            if n.stays { onGone(n.id) }
            return true
        }
    }
    private static func read(_ banner: AXUIElement) -> Notice? {
        var queue = [banner], i = 0, parts: [String: String] = [:], loose: [String] = []
        while i < queue.count, i < 60 {
            let e = queue[i]; i += 1
            if UI.string(e, kAXRoleAttribute) == "AXStaticText" {
                let text = UI.string(e, kAXValueAttribute), id = UI.string(e, kAXIdentifierAttribute)
                if !text.isEmpty { if id.isEmpty { loose.append(text) } else { parts[id] = text } }
            }
            queue += UI.children(e)
        }
        let title = parts["title"] ?? loose.first ?? ""
        let body = [parts["subtitle"], parts["body"]].compactMap { $0 }.joined(separator: "\n")
        guard !title.isEmpty else { return nil }
        return Notice(title: title, body: body.isEmpty ? loose.dropFirst().joined(separator: "\n") : body, element: banner, stays: UI.string(banner, kAXSubroleAttribute) == "AXNotificationCenterAlert")
    }
    private static func place(_ window: AXUIElement) -> CGPoint? {
        guard let v = UI.attr(window, kAXPositionAttribute) else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
    }
    private static func size(_ e: AXUIElement) -> CGSize {
        var s = CGSize.zero
        if let v = UI.attr(e, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &s) }
        return s
    }
    private static func move(_ window: AXUIElement, _ p: CGPoint) {
        var p = p
        if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, v) }
    }
    private func hide(_ window: AXUIElement) {
        guard let now = Self.place(window), now.x > -4000 else { return }
        if !home.contains(where: { CFEqual($0.window, window) }) { home.append((window, now)); UserDefaults.standard.set([now.x, now.y], forKey: Self.key) }
        Self.move(window, Self.away)
    }
    private func putBack(_ window: AXUIElement) {
        guard let i = home.firstIndex(where: { CFEqual($0.window, window) }) else { return }
        Self.move(window, home.remove(at: i).place)
        if home.isEmpty { UserDefaults.standard.removeObject(forKey: Self.key) }
    }
    private func restore() { home.forEach { Self.move($0.window, $0.place) }; home = []; UserDefaults.standard.removeObject(forKey: Self.key) }

    /// Wie ein Klick auf das Banner: öffnet die App an der richtigen Stelle.
    static func open(_ n: Notice) { AXUIElementPerformAction(n.element, kAXPressAction as CFString) }
}
