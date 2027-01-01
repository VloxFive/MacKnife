import AppKit
import SidelightCore
import SwiftUI

/// Was die Vorschau zeigt und wie sie eingestellt ist.
@MainActor
final class PreviewModel: ObservableObject {
    private static let d = UserDefaults.standard
    @Published var place = PreviewPlace(rawValue: d.string(forKey: "previewPlace") ?? "") ?? .off { didSet { Self.d.set(place.rawValue, forKey: "previewPlace"); onChange() } }
    @Published var buttons = ModuleList.load("previewButtons", PreviewButton.self, hidden: { _ in false }) { didSet { buttons.save("previewButtons", PreviewButton.self) } }
    @Published var size = d.object(forKey: "previewSize") as? Double ?? 260 { didSet { Self.d.set(size, forKey: "previewSize") } }
    /// So lange muss der Zeiger auf dem Symbol im Dock stehen.
    @Published var delay = d.object(forKey: "previewDelay") as? Double ?? 0.3 { didSet { Self.d.set(delay, forKey: "previewDelay") } }
    /// Bei Cmd+Tab auch Apps, die auf diesem Schreibtisch kein Fenster haben.
    @Published var bare = d.object(forKey: "previewBare") as? Bool ?? true { didSet { Self.d.set(bare, forKey: "previewBare") } }
    var onChange: () -> Void = {}
    static let sizes = 160.0...420.0

    @Published var items: [WindowItem] = []
    @Published var selected = 0
    @Published var shots: [CGWindowID: CGImage] = [:]
    @Published var grid = (columns: 1, card: 260.0)
    /// Fenster, die auf einem anderen Bildschirm liegen als die Vorschau.
    @Published var elsewhere: Set<String> = []
    @Published var scrolls = false
    var pick: (WindowItem) -> Void = { _ in }, press: (PreviewButton, WindowItem) -> Void = { _, _ in }, hover: (Int) -> Void = { _ in }

    func shown(_ i: WindowItem) -> [PreviewButton] {
        buttons.visible(PreviewButton.self).filter {
            switch $0 {
            // Der Finder lässt sich nicht beenden.
            case .quit: return i.app?.bundleIdentifier != "com.apple.finder"
            case .bring: return elsewhere.contains(i.id)
            default: return i.element != nil
            }
        }
    }
}

/// Vorschau der Fenster über dem Dock und bei Cmd+Tab. Bilder liegen nur im Arbeitsspeicher.
@MainActor
final class Previews: NSObject {
    let m = PreviewModel()
    private let panel = FloatingPanel(width: 300, height: 200)
    private let host: FirstClickHost<PreviewView>
    private enum Mode { case dock(pid_t, NSRect), tab }
    private var mode: Mode?
    private var recent: [pid_t] = []
    private lazy var tap = SwitchTap { [weak self] in self?.act($0) }
    private var loading: Task<Void, Never>?, shooting: Task<Void, Never>?, hovering: Task<Void, Never>?, pointer: Timer?, check: Timer?
    /// Bei Cmd+Tab vor dem Laden gedrückt.
    /// Gerade beendet oder geschlossen: nicht mehr wählen, sonst startete das Loslassen von Cmd die App gleich wieder.
    private var gone = Set<String>()
    private var steps = 0, done = false, back = false, loaded = false, resting = NSPoint.zero, left: Date?
    private var dock: (pid: pid_t, list: AXUIElement, observer: AXObserver)?
    private var clicks: Any?
    private var locked = false { didSet { apply() } }
    /// Während Fake Sleep und Putzmodus gibt es keine Vorschau, sonst stünden Fensterbilder auf dem Sperrbild.
    var paused = false { didSet { if paused != oldValue { apply() } } }
    var onEvent: (LogText) -> Void = { _ in }

    init(hub: Hub) {
        host = FirstClickHost(rootView: PreviewView(hub: hub, m: m))
        super.init()
        host.sizingOptions = []
        panel.contentView = host
        // Über dem Dock und seinem Namensschild, unter Warnungen von macOS.
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hasShadow = true
        m.onChange = { [weak self] in self?.apply() }
        m.pick = { [weak self] i in self?.finish(i) }
        m.hover = { [weak self] n in
            guard let self, NSEvent.mouseLocation != resting else { return }
            m.selected = n
        }
        m.press = { [weak self] b, i in self?.press(b, i) }
        recent = NSWorkspace.shared.frontmostApplication.map { [$0.processIdentifier] } ?? []
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let pid = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier else { return }
            MainActor.assumeIsolated { self?.recent.removeAll { $0 == pid }; self?.recent.insert(pid, at: 0) }
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] { center.addObserver(self, selector: #selector(hideNow), name: name, object: nil) }
        // Bei gesperrtem Bildschirm gestartet, etwa nach einem Update in der Nacht.
        locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
        let all = DistributedNotificationCenter.default()
        all.addObserver(self, selector: #selector(lock), name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        all.addObserver(self, selector: #selector(unlock), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
    }
    @objc private func hideNow() { hide() }
    @objc private func lock() { locked = true }
    @objc private func unlock() { locked = false }

    func apply() {
        let on = !paused && !locked, wasTab = tap.on
        if !on || m.place == .off { hide(); m.shots = [:] }
        if on, m.place.tab, AXIsProcessTrusted() { _ = tap.start() } else { tap.stop() }
        if tap.on != wasTab { onEvent(tap.on ? "window switcher on" : "window switcher off") }
        if on, m.place.dock { watchDock() } else { leaveDock() }
        check?.invalidate(); check = nil
        guard on, m.place != .off else { return }
        // Das Dock startet manchmal neu, und die Bedienungshilfen werden oft erst später erlaubt.
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.recheck() } }
        t.tolerance = 2
        RunLoop.main.add(t, forMode: .common)
        check = t
    }
    private func recheck() {
        if m.place.dock { watchDock() }
        if m.place.tab, !tap.on, AXIsProcessTrusted() { _ = tap.start() }
    }
    func stop() { hide(); tap.stop(); leaveDock(); check?.invalidate() }

    // MARK: Dock

    private func watchDock() {
        guard AXIsProcessTrusted(), let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier else { return }
        if dock?.pid == pid { return }
        leaveDock()
        let list = UI.children(Windows.element(pid)).first { UI.string($0, kAXRoleAttribute) == kAXListRole }
        var o: AXObserver?
        guard let list, AXObserverCreate(pid, { _, _, _, ref in
            let me = Unmanaged<Previews>.fromOpaque(ref!).takeUnretainedValue()
            MainActor.assumeIsolated { me.dockChanged() }
        }, &o) == .success, let o,
            AXObserverAddNotification(o, list, kAXSelectedChildrenChangedNotification as CFString, Unmanaged.passUnretained(self).toOpaque()) == .success else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes)
        dock = (pid, list, o)
    }
    private func leaveDock() {
        if let dock { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(dock.observer), .commonModes) }
        dock = nil
        if case .dock = mode { hide() }
    }
    private func dockChanged() {
        hovering?.cancel()
        if case .tab = mode { return }
        // Beim Verlassen meldet das Dock eine leere Auswahl. Ob die Vorschau zugeht, entscheidet dann der Zeiger.
        guard let dock, let item = (UI.attr(dock.list, kAXSelectedChildrenAttribute) as? [AXUIElement])?.first,
              UI.string(item, kAXSubroleAttribute) == "AXApplicationDockItem", let url = UI.attr(item, kAXURLAttribute) as? URL else { return }
        let app = NSWorkspace.shared.runningApplications.first { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
        hovering = Task {
            try? await Task.sleep(for: .seconds(panel.isVisible ? 0.08 : m.delay))
            guard !Task.isCancelled else { return }
            guard let app, !app.isTerminated, let at = Windows.frame(item) else { return hide() }
            // Das Dock meldet dieselbe App mehrmals, etwa beim Vergrößern der Symbole. Dann bliebe die Vorschau sonst nicht ruhig.
            if case .dock(app.processIdentifier, _) = mode, panel.isVisible { return }
            showDock(app, Windows.flip(at))
        }
    }
    func showDock(_ app: NSRunningApplication, _ icon: NSRect) {
        loading?.cancel()
        loading = Task {
            let found = await Windows.read([.init(pid: app.processIdentifier, name: app.localizedName ?? "")], recent: recent, bare: false)
            guard !Task.isCancelled else { return }
            guard !found.isEmpty else { return hide() }
            mode = .dock(app.processIdentifier, icon)
            m.items = found; m.selected = -1
            present()
        }
    }

    // MARK: Cmd+Tab

    private func act(_ a: SwitchKeys.Action) {
        switch a {
        case .start(let back): begin(back)
        case .step(let n): if loaded { move(n) } else { steps += n }
        case .row(let n): if loaded { m.selected = WindowPlan.row(m.selected, by: n, count: m.items.count, columns: m.grid.columns) }
        case .commit: if loaded { finish(m.items.indices.contains(m.selected) ? m.items[m.selected] : nil) } else { done = true }
        case .cancel: hide()
        case .press(let b): if loaded, m.items.indices.contains(m.selected), m.shown(m.items[m.selected]).contains(b) || b != .bring { press(b, m.items[m.selected]) }
        }
    }
    private func move(_ n: Int) { let c = m.items.count; if c > 0 { m.selected = ((m.selected + n) % c + c) % c } }
    private static var apps: [Windows.Source] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }.map { .init(pid: $0.processIdentifier, name: $0.localizedName ?? "") }
    }
    private func begin(_ back: Bool) {
        hide(keys: false)
        mode = .tab
        self.back = back; steps = 0; done = false; loaded = false
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, start = Date()
        loading = Task {
            let found = await Windows.read(Self.apps, recent: recent, bare: m.bare)
            guard !Task.isCancelled else { return }
            m.items = found
            guard !found.isEmpty else { return hide() }
            // Vorne steht das Fenster, in dem man gerade ist. Gemeint ist das davor benutzte.
            m.selected = back ? found.count - 1 : found.count > 1 && found[0].pid == front ? 1 : 0
            move(steps)
            loaded = true
            if done { return finish(found[m.selected]) }
            // Kurz getippt: wechseln, ohne dass etwas aufblitzt.
            let rest = 0.14 - Date().timeIntervalSince(start)
            if rest > 0 { try? await Task.sleep(for: .seconds(rest)) }
            guard !Task.isCancelled, case .tab = mode else { return }
            present()
        }
    }

    // MARK: Anzeigen

    private func present() {
        guard let mode, !paused, !locked else { return hide() }
        resting = NSEvent.mouseLocation
        layout()
        if !panel.isVisible { panel.alphaValue = 0 }
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
        shoot()
        left = nil
        pointer?.invalidate()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        RunLoop.main.add(t, forMode: .common)
        pointer = t
        if case .dock = mode, clicks == nil {
            // Ein Klick ins Dock oder daneben meint nicht mehr die Vorschau.
            clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in MainActor.assumeIsolated { self?.hovering?.cancel(); self?.hide() } }
        }
    }
    private func screen() -> NSScreen? {
        if case .dock(_, let icon) = mode { return NSScreen.screens.first { $0.frame.intersects(icon) } ?? NSScreen.main }
        return NSScreen.main ?? NSScreen.screens.first
    }
    private func layout() {
        guard let s = screen() else { return }
        let g = WindowPlan.grid(count: m.items.count, card: m.size, screen: s.frame.size)
        if m.grid != g { m.grid = g }
        let rows = (m.items.count + g.columns - 1) / g.columns
        let width = Double(g.columns) * (g.card + WindowPlan.gap) - WindowPlan.gap + WindowPlan.margin * 2
        let full = Double(rows) * (WindowPlan.height(g.card) + WindowPlan.gap) - WindowPlan.gap + WindowPlan.margin * 2, height = min(full, s.frame.height * 0.86)
        m.scrolls = full > height
        let all = NSScreen.screens.map { Windows.flip($0.frame) }, mine = Windows.flip(s.frame)
        m.elsewhere = Set(m.items.filter { $0.element != nil && WindowPlan.screen(of: $0.frame, in: all).map { all[$0] != mine } ?? false }.map(\.id))
        var r = NSRect(x: s.frame.midX - width / 2, y: s.frame.midY - height / 2, width: width, height: height)
        if case .dock(_, let icon) = mode {
            let gap = 6.0
            let upright = dock.map { UI.string($0.list, kAXOrientationAttribute) == kAXVerticalOrientationValue } ?? false
            if !upright { r.origin = NSPoint(x: icon.midX - width / 2, y: icon.maxY + gap) }
            else if icon.midX < s.frame.midX { r.origin = NSPoint(x: icon.maxX + gap, y: icon.midY - height / 2) }
            else { r.origin = NSPoint(x: icon.minX - gap - width, y: icon.midY - height / 2) }
            let room = s.frame.insetBy(dx: 8, dy: 8)
            r.origin.x = min(max(r.minX, room.minX), room.maxX - width); r.origin.y = min(max(r.minY, room.minY), room.maxY - height)
        }
        panel.appearance = host.rootView.hub.style.appearance
        panel.setFrame(r.integral, display: true)
        panel.invalidateShadow()
    }
    private func shoot() {
        shooting?.cancel()
        let items = m.items, keep = Set(items.map(\.window))
        // Alte Bilder behalten: Ein minimiertes Fenster lässt sich nicht mehr aufnehmen. Aber nicht unbegrenzt.
        if m.shots.count > 60 { m.shots = m.shots.filter { keep.contains($0.key) } }
        shooting = Task { [m] in await Windows.shots(items, width: Int(m.grid.card * 2)) { id, image in m.shots[id] = image } }
    }
    private func look() {
        switch mode {
        case .dock(_, let icon):
            // Symbol, Vorschau und der Weg dazwischen.
            let p = NSEvent.mouseLocation
            var way = icon.insetBy(dx: -4, dy: -4)
            if panel.frame.minY >= icon.maxY { way.size.height += 14 } else if panel.frame.minX >= icon.maxX { way.size.width += 14 } else { way.origin.x -= 14; way.size.width += 14 }
            if panel.frame.insetBy(dx: -6, dy: -6).contains(p) || way.contains(p) { left = nil; return }
            left = left ?? Date()
            if Date().timeIntervalSince(left!) > 0.3 { hide() }
        case .tab:
            #if TESTLAUF
            if demo { return }
            #endif
            // Ging das Loslassen verloren, bliebe die Vorschau sonst stehen.
            if !CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) { tap.reset(); act(.commit) }
        case nil: break
        }
    }
    func hide(keys: Bool = true) {
        hovering?.cancel(); loading?.cancel(); gone = []; shooting?.cancel(); pointer?.invalidate(); pointer = nil
        if let clicks { NSEvent.removeMonitor(clicks) }; clicks = nil
        if keys { tap.reset() }
        mode = nil; loaded = false; left = nil
        panel.orderOut(nil)
    }
    private func finish(_ i: WindowItem?) {
        let skip = i.map { gone.contains($0.id) } ?? true
        hide()
        if let i, !skip { Task { await Windows.focus(i) } }
    }

    // MARK: Knöpfe

    private func press(_ b: PreviewButton, _ i: WindowItem) {
        guard !gone.contains(i.id) else { return }
        if b == .quit, i.app?.bundleIdentifier != "com.apple.finder" { gone.formUnion(m.items.filter { $0.pid == i.pid }.map(\.id)) }
        if b == .close { gone.insert(i.id) }
        if case .tab = mode, !gone.isEmpty, m.items.indices.contains(m.selected), gone.contains(m.items[m.selected].id) {
            // Weiter zum nächsten Fenster, das es noch gibt.
            let n = m.items.count
            if let next = (1..<max(2, n)).map({ (m.selected + $0) % n }).first(where: { !gone.contains(m.items[$0].id) }) { m.selected = next }
        }
        let s = screen() ?? NSScreen.main
        Task {
            switch b {
            case .quit: if i.app?.bundleIdentifier != "com.apple.finder" { i.app?.terminate() }
            case .close: await Windows.close(i)
            case .minimize: await Windows.minimize(i)
            case .zoom: await zoom(i)
            case .bring: if let s { await bring(i, to: s) }
            }
            // Nachsehen, was daraus wurde: Die App kann auch erst nachfragen.
            for wait in [0.25, 0.7] { try? await Task.sleep(for: .seconds(wait)); await refresh() }
        }
    }
    /// Füllt den Bildschirm ohne Vollbild. Noch einmal gedrückt: wieder die alte Größe.
    private var before: [String: CGRect] = [:]
    private func zoom(_ i: WindowItem) async {
        let screens = NSScreen.screens, now = i.element.flatMap(Windows.frame) ?? i.frame
        guard let n = WindowPlan.screen(of: now, in: screens.map { Windows.flip($0.frame) }) ?? (screens.isEmpty ? nil : 0) else { return }
        let room = Windows.flip(screens[n].visibleFrame)
        if let old = before.removeValue(forKey: i.id), WindowPlan.fills(now, room) { return await Windows.place(i, old) }
        before[i.id] = now
        await Windows.place(i, room)
    }
    private func bring(_ i: WindowItem, to s: NSScreen) async {
        let screens = NSScreen.screens, now = i.element.flatMap(Windows.frame) ?? i.frame
        guard let n = WindowPlan.screen(of: now, in: screens.map { Windows.flip($0.frame) }) else { return }
        await Windows.place(i, WindowPlan.moved(now, from: Windows.flip(screens[n].visibleFrame), to: Windows.flip(s.visibleFrame)))
        await Windows.focus(i)
    }
    private func refresh() async {
        guard let mode, panel.isVisible else { return }
        let found: [WindowItem]
        switch mode {
        case .dock(let pid, _): found = await Windows.read(Self.apps.filter { $0.pid == pid }, recent: recent, bare: false)
        case .tab: found = await Windows.read(Self.apps, recent: recent, bare: m.bare)
        }
        guard self.mode != nil, panel.isVisible else { return }
        if found.isEmpty { return hide() }
        // Reihenfolge behalten, sonst springt die Karte unter dem Zeiger weg.
        let chosen = m.items.indices.contains(m.selected) ? m.items[m.selected].id : nil
        let order = Dictionary(m.items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        m.items = found.sorted { (order[$0.id] ?? 999) < (order[$1.id] ?? 999) }
        m.selected = m.items.firstIndex { $0.id == chosen } ?? min(m.selected, m.items.count - 1)
        layout(); shoot()
    }

    #if TESTLAUF
    var demo = false
    var tapOn: Bool { tap.on }
    /// Erfundene Fenster für Bilder.
    func sample() {
        func picture(_ a: NSColor, _ b: NSColor) -> CGImage {
            let i = NSImage(size: NSSize(width: 520, height: 320), flipped: false) { r in
                NSGradient(starting: a, ending: b)?.draw(in: r, angle: -60)
                NSColor.white.withAlphaComponent(0.85).setFill(); NSBezierPath(roundedRect: NSRect(x: 40, y: 60, width: 200, height: 190), xRadius: 10, yRadius: 10).fill()
                NSColor.white.withAlphaComponent(0.4).setFill(); for n in 0..<5 { NSBezierPath(roundedRect: NSRect(x: 270, y: 70 + n * 38, width: 200 - n * 18, height: 18), xRadius: 6, yRadius: 6).fill() }
                return true
            }
            return i.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        }
        let pid = { (id: String) in NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.processIdentifier ?? getpid() }
        let finder = pid("com.apple.finder"), any = Windows.element(getpid())
        m.items = [WindowItem(id: "1", pid: finder, name: "Finder", title: L("Documents", "Dokumente"), window: 1, element: any), WindowItem(id: "2", pid: getpid(), name: "MacKnife", title: L("Settings", "Einstellungen"), window: 2, element: any),
                   WindowItem(id: "3", pid: getpid(), name: "MacKnife", title: L("File converter", "Datei-Konverter"), window: 3, element: any, minimized: true), WindowItem(id: "4", pid: finder, name: "Finder", title: "")]
        m.shots = [1: picture(.systemTeal, .systemBlue), 2: picture(.systemPink, .systemOrange), 3: picture(.systemIndigo, .systemPurple)]
        m.selected = 1; m.elsewhere = ["2"]; m.grid = (4, 260)
    }
    func dockIcon(_ id: String) -> CGRect? {
        guard let dock, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return UI.children(dock.list).first { (UI.attr($0, kAXURLAttribute) as? URL)?.standardizedFileURL == url.standardizedFileURL }.flatMap(Windows.frame)
    }
    func play(_ a: SwitchKeys.Action) { act(a) }
    var state: String { "\(mode.map { if case .tab = $0 { "tab" } else { "dock" } } ?? "zu") sichtbar \(panel.isVisible) fenster \(m.items.count) bilder \(m.shots.count) gewählt \(m.selected) \(panel.frame)" }
    #endif
}

struct PreviewView: View {
    let hub: Hub
    @ObservedObject var m: PreviewModel

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: hub.style.kind == .classic ? 14 : hub.style.panelRadius)
        Group {
            if m.scrolls { ScrollViewReader { r in ScrollView { cards }.onChange(of: m.selected) { if m.items.indices.contains(m.selected) { r.scrollTo(m.items[m.selected].id) } } } }
            else { cards }
        }
        .background { background(shape) }
        .clipShape(shape)
        .glassRoot(hub.style.inPanel)
    }
    private var cards: some View {
        let rows = stride(from: 0, to: m.items.count, by: max(1, m.grid.columns)).map { Array(m.items.indices[$0..<min($0 + m.grid.columns, m.items.count)]) }
        return VStack(spacing: WindowPlan.gap) {
            ForEach(rows, id: \.first) { row in HStack(spacing: WindowPlan.gap) { ForEach(row, id: \.self) { n in card(m.items[n], n).id(m.items[n].id) } } }
        }
        .padding(WindowPlan.margin)
    }
    @ViewBuilder private func background(_ shape: RoundedRectangle) -> some View {
        if let s = hub.style.stops {
            shape.fill(LinearGradient(colors: [Color(nsColor: s.top.nsColor), Color(nsColor: s.bottom.nsColor)], startPoint: .top, endPoint: .bottom)).glassFill(.displays, shape, plain: Color(nsColor: .windowBackgroundColor))
        } else { MatteBackground(style: hub.style, radius: 14) }
    }

    private func card(_ i: WindowItem, _ n: Int) -> some View {
        let on = m.selected == n, shape = RoundedRectangle(cornerRadius: 14), list = m.shown(i)
        return VStack(spacing: 0) {
            HStack(spacing: 7) {
                if !list.isEmpty {
                    HStack(spacing: 6) { ForEach(list, id: \.self) { PreviewKnob(b: $0, i: i, press: m.press) } }
                        .padding(.horizontal, 7).padding(.vertical, 5).glassFill(.displays, Capsule(), plain: .quaternary.opacity(0.7))
                }
                Spacer(minLength: 0)
                if let icon = i.app?.icon { Image(nsImage: icon).resizable().frame(width: 22, height: 22) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(i.name).font(.system(size: 11, weight: .semibold))
                    if !i.title.isEmpty, i.title != i.name { Text(i.title).font(.system(size: 10)).foregroundStyle(.secondary) }
                }
                .lineLimit(1)
            }
            .padding(.horizontal, 7).frame(height: WindowPlan.header)
            picture(i).frame(width: m.grid.card - 10, height: WindowPlan.height(m.grid.card) - WindowPlan.header - 5).clipShape(RoundedRectangle(cornerRadius: 10)).padding(.bottom, 5)
        }
        .frame(width: m.grid.card, height: WindowPlan.height(m.grid.card))
        .glassFill(.displays, shape, tint: on ? .accentColor.opacity(0.35) : nil, plain: on ? AnyShapeStyle(Color.accentColor.opacity(0.35)) : AnyShapeStyle(.quaternary.opacity(0.45)))
        .overlay(shape.strokeBorder(on ? Color.accentColor : .white.opacity(0.08), lineWidth: on ? 2.5 : 1))
        .contentShape(shape)
        .onTapGesture { m.pick(i) }
        .onContinuousHover { if case .active = $0, m.selected != n { m.hover(n) } }
        .accessibilityElement(children: .contain).accessibilityLabel("\(i.name) \(i.title)").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { m.pick(i) }
    }
    @ViewBuilder private func picture(_ i: WindowItem) -> some View {
        ZStack {
            if let shot = m.shots[i.window] { Image(decorative: shot, scale: 2).resizable().scaledToFit().opacity(i.minimized ? 0.55 : 1) }
            else {
                VStack(spacing: 6) {
                    if let icon = i.app?.icon { Image(nsImage: icon).resizable().scaledToFit().frame(maxWidth: 56, maxHeight: 56) }
                    if i.element == nil { Text(L("No window on this desktop", "Kein Fenster auf diesem Schreibtisch")).font(.caption).foregroundStyle(.secondary) }
                }
            }
            if i.minimized {
                Label(L("Minimized", "Minimiert"), systemImage: "arrow.down.right.and.arrow.up.left").font(.caption.weight(.medium)).padding(.horizontal, 8).padding(.vertical, 4).background(.black.opacity(0.55), in: Capsule()).foregroundStyle(.white)
                    .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension PreviewButton {
    var color: Color {
        switch self {
        case .quit: return Color(red: 0.93, green: 0.2, blue: 0.5)
        case .close: return Color(red: 1, green: 0.37, blue: 0.34)
        case .minimize: return Color(red: 1, green: 0.74, blue: 0.18)
        case .zoom: return Color(red: 0.16, green: 0.78, blue: 0.25)
        case .bring: return Color(red: 0.25, green: 0.56, blue: 1)
        }
    }
}
private struct PreviewKnob: View {
    let b: PreviewButton, i: WindowItem, press: (PreviewButton, WindowItem) -> Void
    private var title: String { b == .minimize && i.minimized ? L("Restore", "Wieder zeigen") : b.title }
    var body: some View {
        Button { press(b, i) } label: {
            Circle().fill(b.color).frame(width: 14, height: 14)
                .overlay(Path(b.mark).fill(.black.opacity(0.6)))
                .contentShape(Rectangle().inset(by: -3))
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
}

struct PreviewSettings: View {
    @ObservedObject var m: PreviewModel
    let accessibility: Bool, screen: Bool
    var body: some View {
        Section {
            Picker(L("Show previews", "Vorschau zeigen"), selection: $m.place) { ForEach(PreviewPlace.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            if m.place != .off, !accessibility { Text(L("Needs Accessibility: see Permissions.", "Braucht die Bedienungshilfen: siehe Berechtigungen.")).font(.caption).foregroundStyle(.orange) }
            if m.place != .off, !screen { Text(L("Without Screen Recording you see only app icons, not the windows: see Permissions.", "Ohne Bildschirmaufnahme siehst du nur die Symbole der Apps, nicht die Fenster: siehe Berechtigungen.")).font(.caption).foregroundStyle(.orange) }
            Text(L("Dock: hold the pointer over an app to see its windows. Cmd+Tab: replaces the app switcher of macOS and shows every window. Keep Cmd held, move with Tab, the arrows or the mouse, and let go to switch. Esc cancels. Q, W and M quit, close and minimize.",
                   "Dock: Zeiger auf eine App halten, dann siehst du ihre Fenster. Cmd+Tab: ersetzt den App-Umschalter von macOS und zeigt alle Fenster. Cmd gedrückt halten, mit Tab, Pfeilen oder Maus wählen, loslassen wechselt. Esc bricht ab. Q, W und M beenden, schließen und minimieren.")).small()
        }
        Section {
            ModuleEditor(list: $m.buttons, type: PreviewButton.self, title: \.title, symbol: \.symbol)
        } header: { Text(L("Buttons on the preview", "Knöpfe auf der Vorschau")) } footer: {
            Text(L("“Bring to this screen” appears only when a window is on another screen.", "„Auf diesen Bildschirm holen“ erscheint nur, wenn ein Fenster auf einem anderen Bildschirm liegt.")).small()
        }
        Section {
            LabeledContent(L("Size", "Größe")) { Slider(value: $m.size, in: PreviewModel.sizes).frame(width: 220).labelsHidden() }
            if m.place.dock { LabeledContent(L("Wait at the Dock", "Wartezeit am Dock")) { HStack { Slider(value: $m.delay, in: 0.1...1.5).frame(width: 180).labelsHidden(); Text(String(format: "%.1f s", m.delay)).monospacedDigit() } } }
            if m.place.tab { Toggle(L("Also show apps without a window on this desktop", "Auch Apps ohne Fenster auf diesem Schreibtisch zeigen"), isOn: $m.bare) }
            Text(L("The pictures stay in memory and are never stored or sent. Windows on other desktops have no preview: pick the app, and macOS takes you there. Password fields turn off Cmd+Tab previews for as long as you type in them. Turn off similar features in other apps, otherwise both appear.",
                   "Die Bilder bleiben im Arbeitsspeicher und werden nie gespeichert oder verschickt. Fenster auf anderen Schreibtischen haben keine Vorschau: Wähl die App, macOS bringt dich dann hin. Solange du in ein Passwortfeld tippst, gilt der Umschalter von macOS. Schalte ähnliche Funktionen in anderen Apps aus, sonst erscheinen beide.")).small()
        }
    }
}
