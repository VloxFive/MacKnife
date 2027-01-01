import AppKit
import ApplicationServices
import AVFoundation
import Carbon.HIToolbox
import LocalAuthentication
import SidelightCore
import SwiftUI

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static weak var shared: AppController?

    private let menuBar = MenuBar()
    let hub = Hub()
    private lazy var overview = Overview(hub: hub)
    private lazy var notch = Notch(hub: hub, engine: engine)
    private var converterWindow: NSWindow?
    private let input = InputPanel()
    let overlay = Overlay()
    private let settings = SettingsModel()
    private let updater = Updater()
    private let engine = LocalEngine()
    let fakeSleep = FakeSleep()
    private var fakeSleepItem: NSMenuItem?
    private var window: NSWindow?
    private var refresh: Timer?
    private let catalog = AppCatalog.scan()
    private lazy var parser = CommandParser(appNames: catalog.names)
    private let dictation = Dictation()
    private let wake = WakeListener()
    let log = ActionLog(url: AppHome.folder.appendingPathComponent("protokoll.jsonl"))

    private var job: Task<Void, Never>?
    var remote = RemoteState()
    var authentication: LAContext?
    var busy: Bool { job != nil || listening }
    private var jobID = 0
    /// Bisheriges Gespräch mit der KI. Aufträge von Claude gehören nicht dazu.
    private var dialog: Dialog?
    private var questionOpen: Bool { dialog.map { $0.isFresh() && $0.asked } ?? false }
    private var pending: CheckedContinuation<Bool, Never>?
    private var target: NSRunningApplication?
    // Sprachaufnahme
    private var listening = false
    private var recorder: Task<Void, Error>?
    private var cleanup: Task<Void, Never>?
    private var pressed = Date.distantPast
    private var panelWasOpen = false
    private var questionWasShown = false

    private enum ID { static let text: UInt32 = 1, voice: UInt32 = 2, stop: UInt32 = 3, confirm: UInt32 = 4, snip: UInt32 = 5, fakeSleep: UInt32 = 6 }
    private var snipping = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        installMenus()
        installOverview()
        settings.onStyleChanged = { [weak self] in self?.input.style = $0; self?.overlay.style = $0; self?.hub.style = $0; self?.notch.apply(); self?.restyle() }
        input.style = settings.style
        overlay.style = settings.style
        settings.onLanguageChanged = { [weak self] in self?.languageChanged() }

        overlay.model.close = { [weak self] in self?.dismissAnswer() }
        overlay.model.send = { [weak self] in
            guard let self else { return }
            rememberTarget()
            run($0, speechMs: nil)
        }
        input.apps = catalog.apps
        input.onSubmit = { [weak self] in self?.run($0, speechMs: nil, image: $1) }
        // Die Testversion läuft neben der installierten App und nimmt ihr keine Kürzel weg.
        if !AppHome.isTest { HotKeys.shared.register(ID.snip, KeyCombo(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(optionKey)),
                                down: { [weak self] in self?.snip() })
            HotKeys.shared.register(ID.fakeSleep, FakeSleep.hotKey, down: { [weak self] in self?.toggleFakeSleep() }) }
        fakeSleep.onEvent = { [log] in log.write("fake sleep", $0) }
        fakeSleep.onChange = { [weak self] in self?.fakeSleepChanged() }
        input.onMic = { [weak self] in $0 ? self?.voiceDown() : self?.voiceUp() }
        // Ein Gespräch bleibt bei der KI, mit der es begann.
        settings.onProviderChanged = { [weak self] in self?.dialog = nil }
        settings.onHotKeysChanged = { [weak self] in if !AppHome.isTest { self?.registerHotKeys() } }
        dictation.vocabulary = Array(Set(catalog.names.values)) + ["YouTube", "Dark Mode", "Red Bull"]
        if !AppHome.isTest { registerHotKeys() }
        settings.onWakeWordChanged = { [weak self] in
            guard let self else { return }
            if wake.name != settings.wakeName { wake.name = settings.wakeName }
            updateWake()
        }
        wake.name = settings.wakeName
        wake.onWake = { [weak self] in self?.woke() }
        wake.onText = { [weak self] in self?.overlay.show(L("🎙 Listening …", "🎙 Ich höre …"), detail: $0) }
        wake.onCommand = { [weak self] in self?.wakeCommand($0) }
        updateWake()
        startRemote()
        updater.onFound = { [weak self] version in
            guard let self, !busy, overlay.model.reply == nil else { return }
            overlay.show(L("MacKnife \(version) is here", "MacKnife \(version) ist da"), detail: L("Install it from the MacKnife menu at the top.", "Oben im Menü von MacKnife installieren."), hideAfter: 8)
        }
        // Eine Testversion darf sich nicht durch die echte ersetzen.
        if !AppHome.isTest { updater.start() }
        #if TESTLAUF
        // --vorfuehren: Notch und Ergebnisfenster nacheinander bewegen, damit man sie filmen kann.
        if CommandLine.arguments.contains("--vorfuehren") {
            Task {
                func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
                @MainActor func say(_ t: String) { print(String(format: "%.2f", Date().timeIntervalSince1970), t, notch.view?.window?.frame ?? .zero); fflush(stdout) }
                if CommandLine.arguments.contains("--nur-einstellungen") { await wait(1); hub.settings(.notch); await wait(7); exit(0) }
                if CommandLine.arguments.contains("--zeiger") {
                    await wait(1.5)
                    let on = NSPoint(x: 900, y: 1160), deep = NSPoint(x: 900, y: 900), off = NSPoint(x: 300, y: 300)
                    notch.point(off); notch.point(on); await wait(0.6); print("drauf", notch.phase)
                    notch.point(deep); await wait(0.8); print("im Inhalt", notch.phase)
                    notch.point(off); await wait(0.8); print("weg", notch.phase)
                    notch.point(on); await wait(0.6); print("wieder drauf", notch.phase)
                    notch.point(deep); await wait(0.2); notch.close(); await wait(0.8); print("im Inhalt zugeklappt", notch.phase)
                    notch.point(on); await wait(0.6); print("danach drauf", notch.phase)
                    notch.point(off); await wait(0.8); notch.point(on); await wait(0.05); notch.point(off); await wait(0.5); print("nur vorbeigefahren", notch.phase)
                    exit(0)
                }
                if CommandLine.arguments.contains("--glas") {
                    await wait(1.5)
                    let before = hub.style
                    for kind in PanelStyle.Kind.allCases {
                        for (t, clear) in [(0.0, false), (1.0, false), (1.0, true)] where kind != .classic || !clear {
                            hub.style.kind = kind; hub.style.transparency = t; hub.style.clearGlass = clear
                            overlay.style = hub.style; notch.apply()
                            overlay.showReply("Eine Antwort zum Lesen.", sources: [], detail: "Frage"); notch.open()
                            await wait(1.1); print(String(format: "%.2f", Date().timeIntervalSince1970), kind, t, clear); fflush(stdout)
                            notch.close(); await wait(0.5)
                        }
                    }
                    hub.style = before; exit(0)
                }
                if CommandLine.arguments.contains("--fremd"), let p = hub.previews {
                    let id = "com.apple.TextEdit", was = p.m.place, before = NSWorkspace.shared.frontmostApplication
                    guard NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { print("TextEdit läuft schon"); exit(0) }
                    let file = FileManager.default.temporaryDirectory.appendingPathComponent("macknife-vorschau.txt"); try? "Test".write(to: file, atomically: true, encoding: .utf8)
                    guard let app = try? await NSWorkspace.shared.open([file], withApplicationAt: url, configuration: NSWorkspace.OpenConfiguration()) else { print("startet nicht"); exit(0) }
                    func key(_ k: CGKeyCode, _ down: Bool, _ f: CGEventFlags) { let e = CGEvent(keyboardEventSource: nil, virtualKey: k, keyDown: down); e?.flags = f; e?.post(tap: .cghidEventTap) }
                    func front() -> String { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-" }
                    func quick() async { key(55, true, .maskCommand); key(48, true, .maskCommand); key(48, false, .maskCommand); key(55, false, []); await wait(0.9) }
                    @MainActor func look() async -> WindowItem? { await Windows.read([.init(pid: app.processIdentifier, name: "TextEdit")], recent: [], bare: false).first { $0.title.contains("macknife-vorschau") } }
                    p.m.place = .both; await wait(2); print("vorne", front() == id)
                    await quick(); print("weg", front() != id, front() == before?.bundleIdentifier); await quick(); print("zurück", front() == id); fflush(stdout)
                    guard var w = await look() else { print("kein Fenster"); app.terminate(); exit(0) }
                    let old = w.frame
                    p.m.press(.zoom, w); await wait(0.8); print("groß", await look()?.frame ?? .zero); p.m.press(.zoom, w); await wait(0.8); print("alt", await look()?.frame == old)
                    p.m.press(.minimize, w); await wait(1.2); w = await look() ?? w; print("minimiert", w.minimized); p.m.pick(w); await wait(1.2); print("wieder da", await look()?.minimized == false, front() == id); fflush(stdout)
                    // Gesperrt: nichts zu sehen, Tasten frei.
                    p.showDock(app, NSRect(x: 700, y: 4, width: 50, height: 60)); p.demo = true; await wait(0.2); print("offen", p.state); p.paused = true; print("gesperrt", p.state, "Tasten", p.tapOn)
                    p.showDock(app, NSRect(x: 700, y: 4, width: 50, height: 60)); await wait(0.3); print("gesperrt bleibt zu", p.state); p.paused = false; print("frei, Tasten", p.tapOn); p.demo = false
                    p.m.press(.close, w); await wait(0.8); print("geschlossen", await look()?.id == nil)
                    p.m.press(.quit, WindowItem(id: "app-\(app.processIdentifier)", pid: app.processIdentifier, name: "TextEdit", title: "")); await wait(1.5); print("beendet", app.isTerminated)
                    p.m.place = was; try? FileManager.default.removeItem(at: file); before?.activate(); await wait(0.3); exit(0)
                }
                if CommandLine.arguments.contains("--echt"), let p = hub.previews {
                    let was = p.m.place, mouse = CGEvent(source: nil)?.location ?? .zero, front = NSWorkspace.shared.frontmostApplication
                    func key(_ k: CGKeyCode, _ down: Bool, _ f: CGEventFlags) { let e = CGEvent(keyboardEventSource: nil, virtualKey: k, keyDown: down); e?.flags = f; e?.post(tap: .cghidEventTap) }
                    func move(_ to: CGPoint) { CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: to, mouseButton: .left)?.post(tap: .cghidEventTap) }
                    p.m.place = .both; NSApp.setActivationPolicy(.regular)
                    let probes = ["Probe A", "Probe B"].enumerated().map { i, t in
                        let w = NSWindow(contentRect: NSRect(x: 500 + i * 60, y: 450, width: 420, height: 260), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
                        w.title = t; w.isReleasedWhenClosed = false; w.backgroundColor = i == 0 ? .systemTeal : .systemIndigo; return w }
                    NSApp.activate(); probes.forEach { $0.makeKeyAndOrderFront(nil) }; await wait(0.5)
                    p.showDock(.current, NSRect(x: 700, y: 4, width: 50, height: 60)); await wait(0.15); let b0 = p.m.items.first { $0.title == "Probe B" }; p.hide(); if let b0 { await Windows.focus(b0) }; await wait(0.8)
                    print("vorne", NSApp.keyWindow?.title ?? "-")
                    // Schnell: soll zum vorigen Fenster wechseln, ohne etwas zu zeigen.
                    key(55, true, .maskCommand); key(48, true, .maskCommand); key(48, false, .maskCommand); key(55, false, []); await wait(0.7)
                    print("nach kurzem Cmd+Tab", NSApp.keyWindow?.title ?? "-", p.state)
                    // Gehalten: Vorschau, Esc bricht ab.
                    key(55, true, .maskCommand); key(48, true, .maskCommand); key(48, false, .maskCommand); await wait(0.9); print("gehalten", p.state)
                    key(53, true, .maskCommand); key(53, false, .maskCommand); key(55, false, []); await wait(0.5); print("Esc", NSApp.keyWindow?.title ?? "-", p.state); fflush(stdout)
                    // Knöpfe an den eigenen Fenstern.
                    p.showDock(.current, NSRect(x: 700, y: 4, width: 50, height: 60)); p.demo = true; await wait(0.2)
                    @MainActor func item(_ t: String) -> WindowItem? { p.m.items.first { $0.title == t } }
                    if let a = item("Probe A"), let b = item("Probe B") {
                        let old = probes[0].frame
                        p.m.press(.zoom, a); await wait(0.8); print("maximiert", probes[0].frame, NSScreen.main!.visibleFrame)
                        p.m.press(.zoom, a); await wait(0.8); print("zurück", probes[0].frame == old)
                        p.m.press(.minimize, b); await wait(1.2); print("minimiert", probes[1].isMiniaturized)
                        await Windows.focus(WindowItem(id: b.id, pid: b.pid, name: b.name, title: b.title, window: b.window, element: b.element, minimized: true)); await wait(1); print("wieder da", !probes[1].isMiniaturized, NSApp.keyWindow?.title ?? "-")
                        p.m.press(.close, a); await wait(0.8); print("geschlossen", !probes[0].isVisible)
                    } else { print("Testfenster fehlen", p.m.items.count) }
                    p.hide(); p.demo = false; probes.forEach { $0.close() }; fflush(stdout)
                    // Echter Zeiger auf ein Symbol im Dock.
                    if let at = p.dockIcon("com.apple.finder") {
                        move(CGPoint(x: at.midX - 2, y: at.midY - 60)); await wait(0.1); move(CGPoint(x: at.midX, y: at.midY)); await wait(1.2); print("Dock", p.state)
                        for i in 1...6 { move(CGPoint(x: at.midX, y: at.midY - Double(i) * 20)); await wait(0.1) }
                        await wait(0.6); print("in der Vorschau", p.state); move(CGPoint(x: 900, y: 400)); await wait(0.7); print("weg", p.state)
                    } else { print("kein Dock-Symbol") }
                    move(mouse); p.m.place = was; NSApp.setActivationPolicy(.accessory); front?.activate(); await wait(0.3); exit(0)
                }
                if CommandLine.arguments.contains("--vorschau"), let p = hub.previews {
                    // Nichts anklicken, nichts wechseln: nur zeigen, dann abbrechen.
                    p.demo = true; await wait(1)
                    let t = Date(); p.play(.start(back: false)); while !p.state.contains("sichtbar true"), Date().timeIntervalSince(t) < 3 { await wait(0.01) }
                    print("offen nach", String(format: "%.2f", Date().timeIntervalSince(t)), p.state); await wait(0.8); print(p.state)
                    p.play(.step(1)); p.play(.step(-3)); print("schritte", p.state); p.play(.cancel); print("esc", p.state); fflush(stdout); await wait(0.5)
                    if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.finder" }) { p.showDock(app, NSRect(x: 520, y: 4, width: 50, height: 60)); await wait(0.25); print("dock", p.state); await wait(1.2); print("zeiger weg", p.state) }
                    exit(0)
                }
                if CommandLine.arguments.contains("--terminal") {
                    let t = hub.terminal, keep = t.stay; defer { t.stay = keep }
                    @MainActor func run(_ s: String, _ most: Double = 8) async { t.run(s); let a = Date(); while t.running, Date().timeIntervalSince(a) < most { await wait(0.05) }; print("«\(s)» \(t.status.map(String.init) ?? "läuft") \(String(format: "%.2f", Date().timeIntervalSince(a))) s", t.place, "|", t.output.lines.suffix(3)); fflush(stdout); t.clear() }
                    await run("cd /usr/share && pwd"); await run("pwd; echo fehler >&2; false"); await run("cd /tmp; exit 3"); await run("sleep 30 & echo hinten"); await run("which git python3; alias | wc -l")
                    t.run("read x; echo \"du: $x\""); await wait(1); await run("hallo")
                    t.run("sleep 100 | cat"); await wait(1); t.stop(); await wait(1.5); print("gestoppt", !t.running)
                    t.run("yes"); await wait(2); t.stop(); await wait(1.5); print("yes", !t.running, t.output.lines.count)
                    notch.point(NSPoint(x: 900, y: 1160)); notch.open(); await wait(0.5); t.stay = 3; t.touch(); print("offen", notch.phase, t.holds); notch.point(NSPoint(x: 300, y: 300))
                    await wait(1.5); print("nach 1,5 s", notch.phase); await wait(2.5); print("nach 4 s", notch.phase)
                    notch.point(NSPoint(x: 900, y: 1160)); notch.open(); await wait(0.5); notch.point(NSPoint(x: 300, y: 300)); await wait(1.2); print("unbenutzt", notch.phase)
                    t.input = "ls"; t.submit(); print("ohne Tastatur", !t.running); t.stay = keep; exit(0)
                }
                if let n = CommandLine.arguments.firstIndex(of: "--glasbild") {
                    let folder = CommandLine.arguments[n + 1], before = hub.style, look = CommandLine.arguments.contains("--hell") ? NSAppearance.Name.aqua : .darkAqua
                    let area = NSRect(x: 800, y: 250, width: 1500, height: 900)
                    let back = NSWindow(contentRect: area, styleMask: .borderless, backing: .buffered, defer: false)
                    back.isReleasedWhenClosed = false
                    back.contentView = NSHostingView(rootView: ZStack {
                        LinearGradient(colors: [.yellow, .white, .pink, .blue, .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                        VStack(alignment: .leading, spacing: 14) { ForEach(0..<30, id: \.self) { _ in Text("Erfundener Text im Hintergrund, schwarz auf bunt, damit man das Glas erkennt. Noch mehr Text hinter dem Glas.").font(.system(size: 18)).foregroundStyle(.black).lineLimit(1) } }
                    })
                    NSApp.appearance = NSAppearance(named: look)
                    showConverter(); hub.settings(.style); await wait(0.6)
                    for w in [window, converterWindow] { w?.level = .floating; w?.collectionBehavior = .canJoinAllSpaces }; back.level = .floating
                    back.orderFrontRegardless()
                    window?.setFrameOrigin(NSPoint(x: 820, y: 400)); window?.orderFrontRegardless()
                    converterWindow?.setContentSize(NSSize(width: 470, height: 340)); converterWindow?.setFrameOrigin(NSPoint(x: 1700, y: 270)); converterWindow?.orderFrontRegardless(); window?.makeKeyAndOrderFront(nil); await wait(0.3); window?.setFrameOrigin(NSPoint(x: 820, y: 400)); window?.orderFrontRegardless()
                    overview.show(at: NSPoint(x: 2000, y: 1130))
                    // Rechts daneben: Antwortfenster und eine erfundene Frage der KI.
                    let side = NSWindow(contentRect: NSRect(x: 2310, y: 780, width: 1130, height: 625), styleMask: .borderless, backing: .buffered, defer: false)
                    side.isReleasedWhenClosed = false
                    side.contentView = NSHostingView(rootView: LinearGradient(colors: [.white, .orange, .purple, .black], startPoint: .leading, endPoint: .trailing))
                    side.level = .floating; side.orderFrontRegardless()
                    let ask = FloatingPanel(width: 360, height: 300)
                    if let r = AgentRequest(service: .claude, ["hook_event_name": "PermissionRequest", "tool_name": "Bash", "session_id": "1", "cwd": "/tmp/Beispiel", "tool_input": ["command": "echo Hallo"]]) {
                        ask.contentView = NSHostingView(rootView: VStack(spacing: 10) {
                            RequestCard(m: hub.agents, r: r)
                            HStack { Button("Normal") {}; Button("Gesperrt") {}.disabled(true); Button("Wichtig") {}.prominent(); Button("Löschen", role: .destructive) {} }
                        }.padding(14).frame(width: 360).glassRoot(before).modifier(PanelBackground(style: before)))
                    }
                    ask.setFrameOrigin(NSPoint(x: 2450, y: 950)); ask.orderFrontRegardless()
                    func snap(_ t: String) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-R2310,35,1130,625", folder + "/seite-" + t + ".png"]; try? p.run(); p.waitUntilExit() }
                    func snapMain(_ t: String) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-R800,290,1500,900", folder + "/glas-" + t + ".png"]; try? p.run(); p.waitUntilExit() }
                    @MainActor func shoot(_ name: String, _ change: (inout PanelStyle) -> Void) async { var s = before; s.flat = []; change(&s); settings.style = s; overlay.showReply("Eine erfundene Antwort zum Lesen.", sources: [], detail: "Frage", field: "Antworten"); await wait(0.9); print(name, window?.frame ?? .zero, window?.isVisible ?? false, window?.screen?.localizedName ?? "-", window?.level.rawValue ?? 0, window?.isOnActiveSpace ?? false, window?.alphaValue ?? -1, window?.occlusionState.contains(.visible) ?? false, window?.windowNumber ?? 0, window?.attachedSheet != nil); snapMain(name); snap(name) }
                    await shoot("normal") { _ in }
                    await shoot("klar") { $0.clearGlass = true; $0.transparency = 1 }
                    await shoot("farbe") { $0.tintStrength = 0.8; $0.tintColor = "#FF2D8A"; $0.roundness = 1 }
                    await shoot("deckend") { $0.transparency = 0; $0.roundness = 0 }
                    await shoot("aus") { $0.flat = GlassArea.allCases }
                    settings.style = before; settings.page = .notch; notch.open(); await wait(1.4)
                    if let f = notch.view?.window?.frame, let top = NSScreen.screens.first?.frame.maxY {
                        print("Notch", f); let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-R\(Int(f.minX)),\(Int(top - f.maxY)),\(Int(f.width)),\(Int(f.height))", folder + "/notch.png"]; try? p.run(); p.waitUntilExit()
                    }
                    snapMain("editor"); exit(0)
                }
                if CommandLine.arguments.contains("--klappen"), let l = hub.lid {
                    let was = l.m.on; l.m.on = true; await wait(0.3); l.hush(); await wait(0.2)
                    l.fake(110); await wait(0.2); print("flach:", l.state)
                    for a in stride(from: 104.0, through: 20, by: -6) { l.fake(a); await wait(0.1); if Int(a) % 4 == 0 { print(Int(a), l.state) } }
                    for a in stride(from: 26.0, through: 110, by: 7) { l.fake(a); await wait(0.1) }
                    await wait(0.8); print("wieder offen:", l.state)
                    l.fake(60); await wait(1); print("halb:", l.state); await wait(2.2); print("ruht:", l.state)
                    await wait(2.5); print("danach:", l.state)
                    // Nach dem Entsperren: nur wenn der Deckel gerade zu war.
                    l.fake(110); l.unlocked(); await wait(0.4); print("nach langem Offenstehen:", l.state); l.fake(5); await wait(3); l.fake(110); l.unlocked(); await wait(0.5); print("aufgeklappt:", l.state); await wait(3)
                    if let i = CommandLine.arguments.firstIndex(of: "--aufnehmen") {
                        func snap(_ n: String) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-D", "2", CommandLine.arguments[i + 1] + "/echt-" + n + ".png"]; try? p.run(); p.waitUntilExit() }
                        snap("ohne"); l.m.probe(74.95); await wait(1); snap("start"); l.m.probe(50); await wait(1); snap("mitte"); l.m.probe(nil); await wait(1)
                    }
                    l.m.play(); await wait(1.4); print("Knopf:", l.state); await wait(4.5); print("Knopf vorbei:", l.state)
                    l.m.on = was; exit(0)
                }
                if CommandLine.arguments.contains("--raender"), let e = hub.edges {
                    let was = (e.m.on, e.m.zones, e.m.speed), pad = Trackpad.shared
                    e.m.zones = EdgeZone.standard; e.m.speed = 1; e.m.on = true; await wait(0.5)
                    print("Trackpad", e.m.found, e.m.pad, "gesund", pad.healthy)
                    let here = CGEvent(source: nil)?.location ?? .zero
                    for (edge, a) in [(PadEdge.right, EdgeAction.volume), (.left, .display), (.top, .keyboard)] {
                        guard let t = await e.read(a, at: here) else { print(a.rawValue, "nicht einstellbar"); continue }
                        func slide(_ from: Float, _ to: Float) async {
                            pad.fake([])
                            for i in 0...20 { let f = from + (to - from) * Float(i) / 20; pad.fake([(7, edge == .left ? 0.02 : edge == .right ? 0.98 : f, edge == .top ? 0.97 : f)]); await wait(0.02) }
                            await wait(0.3)
                        }
                        let down = t.value > 0.5
                        await slide(down ? 0.6 : 0.4, down ? 0.4 : 0.6); let on = e.meterOn, held = e.m.active == edge
                        pad.fake([]); await wait(0.5); let mid = await e.read(a, at: here)?.value ?? -1
                        t.set(t.value); await wait(0.6)
                        print(a.rawValue, t.name.count, "vorher", t.value, "danach", mid, "zurück", await e.read(a, at: here)?.value ?? -1, "erkannt", held, "Anzeige", on)
                    }
                    let n = pad.count; await wait(0.3); print("Zeiger frei", e.m.active == nil, "echte Bilder", pad.count - n)
                    (e.m.on, e.m.zones, e.m.speed) = was; if !was.0 { print("aus, läuft noch:", pad.found) }
                    exit(0)
                }
                if CommandLine.arguments.contains("--blaettern") {
                    await notch.rollTest(wait)
                    func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }
                    hub.showNotch(); await wait(1.2)
                    for w in NSApp.windows where w.isVisible { for v in w.contentView.map(all) ?? [] {
                        let clip = v.contentView, old = clip.bounds.origin, doc = v.documentView?.frame.size ?? .zero
                        func roll(_ x: Int32, _ y: Int32) { if let c = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0), let e = NSEvent(cgEvent: c) { v.scrollWheel(with: e) } }
                        roll(0, -60); await wait(0.5); let down = clip.bounds.origin; roll(-60, 0); await wait(0.5)
                        print("waagerecht", hub.layout.notchHorizontal, "Inhalt", doc, "Ausschnitt", clip.bounds.size, "runter bewegt", down.y - old.y, "seitlich bewegt", clip.bounds.origin.x - old.x)
                    } }
                    exit(0)
                }
                if CommandLine.arguments.contains("--kalender") {
                    await wait(2)
                    let order = hub.layout.notch, wide = hub.layout.notchHorizontal
                    for n in NotchModule.allCases { hub.layout.notch.show(n, n == .calendar) }
                    for side in [false, true] {
                        hub.layout.notchHorizontal = side; await wait(0.3); notch.open(); await wait(1.2); say("offen \(side) \(hub.agenda.access)")
                        hub.agenda.turn(1); hub.agenda.pick(hub.agenda.month); await wait(1.2); say("nächster Monat, Tag gewählt")
                        notch.close(); await wait(0.8); notch.open(); await wait(0.6)
                        print("wieder heute", Calendar.current.isDateInToday(hub.agenda.month), hub.agenda.day == nil); fflush(stdout); notch.close(); await wait(0.6)
                    }
                    hub.layout.notch = order; hub.layout.notchHorizontal = wide; exit(0)
                }
                await wait(2.5)
                say("auf"); notch.open(); await wait(1.6)
                say("zu"); notch.close(); await wait(1.2)
                if CommandLine.arguments.contains("--kurz") { exit(0) }
                if UserDefaults.standard.bool(forKey: "notchProbe") { say("auf probe"); notch.open("probe"); await wait(1.6); notch.close(); await wait(1.2) }
                let wasHorizontal = hub.layout.notchHorizontal
                say("nebeneinander"); hub.layout.notchHorizontal = true; await wait(0.3); notch.open(); await wait(1.6); notch.close(); await wait(1)
                hub.layout.notchHorizontal = wasHorizontal
                say("timer"); _ = Timers.shared.start(seconds: 1); await wait(3.5)
                print("klingelt", Timers.shared.ringing, "Notch", notch.phase); fflush(stdout); await wait(1.5)
                Timers.shared.silenceAlarm(); await wait(1); say("nach Stopp \(notch.phase)")
                overlay.show("Test", detail: "Zwischenstand"); await wait(1); print("Fenster", overlay.frames)
                overlay.pressClose(); overlay.show("Test", detail: "noch ein Zwischenstand"); print("nach X", overlay.frames)
                overlay.show("Test", detail: "fertig", hideAfter: 2); print("Ende verschluckt", overlay.frames)
                overlay.showReply("Eine Antwort, die trotzdem erscheint.", sources: [], detail: "Frage"); await wait(1); print("Antwort", overlay.frames)
                overlay.pressClose(); await wait(0.3); print("Antwort nach X", overlay.frames)
                if CommandLine.arguments.contains("--mit-einstellungen") { hub.settings(.notch); await wait(6) }
                exit(0)
            }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--notch-bilder"), i + 1 < CommandLine.arguments.count { return Snapshots.notch(to: CommandLine.arguments[i + 1], hub, engine) }
        if let i = CommandLine.arguments.firstIndex(of: "--bilder"), i + 1 < CommandLine.arguments.count { return Snapshots.write(to: CommandLine.arguments[i + 1], settings, updater, engine, hub) }
        if let i = CommandLine.arguments.firstIndex(of: "--stilwechsel"), i + 1 < CommandLine.arguments.count { return Snapshots.switchStyles(to: CommandLine.arguments[i + 1]) }
        // --wandle DATEI ZIEL [DATEI ZIEL …]: umwandeln, Ergebnis ausgeben und beenden.
        if let i = CommandLine.arguments.firstIndex(of: "--wandle") { return Snapshots.convert(Array(CommandLine.arguments.dropFirst(i + 1))) }
        // --status: Welche Berechtigungen und Keys hat die Testversion? Nennt nur ja oder nein, nie den Key.
        if CommandLine.arguments.contains("--status") {
            print("accessibility", AXIsProcessTrusted(), "screen", CGPreflightScreenCaptureAccess())
            for p in Provider.allCases where p != .local { print(p.rawValue, Keychain.hasKey(p)) }
            print("provider", settings.provider.rawValue)
            exit(0)
        }
        // --melde: eigene Mitteilung schicken und den Aufbau der Banner ausgeben, ohne deren Texte.
        if CommandLine.arguments.contains("--melde") { return Snapshots.notice() }
        // --baum KENNUNG: Aufbau des Fensters einer App ausgeben, um deren Bedienung nachzubauen. Nur in Testversionen.
        if let i = CommandLine.arguments.firstIndex(of: "--baum"), i + 1 < CommandLine.arguments.count,
           let app = NSRunningApplication.runningApplications(withBundleIdentifier: CommandLine.arguments[i + 1]).first {
            let root = UI.app(app.processIdentifier)
            var count = 0
            func walk(_ e: AXUIElement, _ depth: Int) {
                count += 1
                guard count < 2500, depth < 120 else { return }
                let parts = [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute, kAXIdentifierAttribute, kAXHelpAttribute].map { String(UI.string(e, $0).prefix(30)) }
                var actions: CFArray?
                AXUIElementCopyActionNames(e, &actions)
                print(String(repeating: " ", count: depth) + UI.string(e, kAXRoleAttribute), parts, UI.isSecure(e) ? "" : String(UI.string(e, kAXValueAttribute).prefix(30)), (actions as? [String])?.joined(separator: ",") ?? "")
                for c in UI.children(e) { walk(c, depth + 1) }
            }
            if let f = UI.element(root, kAXFocusedUIElementAttribute) { print("FOKUS", UI.string(f, kAXRoleAttribute), UI.label(f)) }
            if CommandLine.arguments.contains("--treffer") {
                var q = [root], i = 0
                while i < q.count, i < 4000 {
                    let e = q[i]; i += 1; q += UI.children(e)
                    guard UI.string(e, kAXRoleAttribute) == "AXButton", let p = UI.center(e) else { continue }
                    var a: AXUIElement?, b: AXUIElement?
                    let r1 = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &a)
                    let r2 = AXUIElementCopyElementAtPosition(root, Float(p.x), Float(p.y), &b)
                    print(p, UI.string(e, kAXIdentifierAttribute), UI.label(e).prefix(12), "system", r1.rawValue, a.map { UI.string($0, kAXRoleAttribute) } ?? "-", "app", r2.rawValue, b.map { UI.string($0, kAXRoleAttribute) } ?? "-")
                }
                exit(0)
            }
            for w in UI.attr(root, kAXWindowsAttribute) as? [AXUIElement] ?? [] { walk(w, 0) }
            exit(0)
        }
        // --druecke PID NAME …: Bedienelemente einer anderen laufenden Testversion nacheinander drücken. „?“ listet alle auf, „NAME=WERT“ setzt einen Wert.
        if let i = CommandLine.arguments.firstIndex(of: "--druecke"), i + 2 < CommandLine.arguments.count, let pid = pid_t(CommandLine.arguments[i + 1]),
           NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == Bundle.main.bundleIdentifier {
            let root = UI.app(pid)
            func names(_ e: AXUIElement) -> [String] { [kAXTitleAttribute, kAXDescriptionAttribute].map { UI.string(e, $0) }.filter { !$0.isEmpty } }
            for wanted in CommandLine.arguments.dropFirst(i + 2) {
                var q = [root], n = 0
                if let extras = UI.element(root, "AXExtrasMenuBar") { q.append(extras) }
                while n < q.count, n < 4000 { q += UI.children(q[n]); n += 1 }
                if wanted == "?" {
                    for e in q { print(UI.string(e, kAXRoleAttribute), names(e), UI.string(e, kAXValueAttribute).prefix(60)) }
                    continue
                }
                let parts = wanted.split(separator: "=", maxSplits: 1).map(String.init)
                let hit = q.first { names($0).contains(parts[0]) && UI.string($0, kAXRoleAttribute) != "AXStaticText" }
                let r = hit.map { parts.count > 1 ? AXUIElementSetAttributeValue($0, kAXValueAttribute as CFString, (Double(parts[1]).map { $0 as CFTypeRef } ?? parts[1] as CFTypeRef)) : AXUIElementPerformAction($0, kAXPressAction as CFString) }
                print(wanted, r.map { "\($0.rawValue)" } ?? "nicht gefunden")
                Thread.sleep(forTimeInterval: 1)
            }
            exit(0)
        }
        // --lesezeit KENNUNG …: wie lange das Lesen dieser Fenster dauert, je 3 Mal. Gibt nur Zeiten und Anzahl aus.
        if let i = CommandLine.arguments.firstIndex(of: "--lesezeit") {
            for id in CommandLine.arguments.dropFirst(i + 1) {
                guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { continue }
                _ = UI.snapshot(pid: app.processIdentifier)
                var ms: [Int] = [], n = 0
                for _ in 0..<3 { let t = Date(); n = UI.snapshot(pid: app.processIdentifier).elements.count; ms.append(Int(Date().timeIntervalSince(t) * 1000)) }
                print(id, "elements", n, "median", ms.sorted()[1], ms); fflush(stdout)
            }
            exit(0)
        }
        // --uebersicht: Übersicht nach dem Start öffnen.
        if CommandLine.arguments.contains("--uebersicht") { Task { try? await Task.sleep(for: .seconds(2)); overviewForTest() } }
        if let i = CommandLine.arguments.firstIndex(of: "--probe"), i + 1 < CommandLine.arguments.count { probe(CommandLine.arguments[i + 1]) }
        // --test "Befehl": führt ihn nach dem Start aus. Nur in Testversionen, siehe build.sh.
        if let i = CommandLine.arguments.firstIndex(of: "--test"), i + 1 < CommandLine.arguments.count {
            let command = CommandLine.arguments[i + 1]
            Task { try? await Task.sleep(for: .seconds(2)); run(command, speechMs: nil) }
        }
        #endif
        engine.isBusy = { [weak self] in self?.job != nil }
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { Task { try? await dictation.prepare() } }
        if !AppHome.isTest, !UserDefaults.standard.bool(forKey: "welcomed") || !AXIsProcessTrusted() {
            UserDefaults.standard.set(true, forKey: "welcomed")
            showSettings()
        }
    }

    private func installMenus() {
        let menu = NSMenu()
        for (title, action, key) in [(L("Enter Command", "Befehl eingeben"), #selector(showInput), ""), (L("Settings …", "Einstellungen …"), #selector(showSettings), ","),
                                     (L("Open Log", "Protokoll öffnen"), #selector(openLog), ""), (L("Quit MacKnife", "MacKnife beenden"), #selector(quit), "q")] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            menu.addItem(item)
        }
        updater.menuItem.menu?.removeItem(updater.menuItem)
        updater.updateTitle()
        menu.insertItem(updater.menuItem, at: 2)
        let sleep = NSMenuItem(title: L("Start Fake Sleep", "Fake Sleep starten"), action: #selector(toggleFakeSleep), keyEquivalent: "f")
        sleep.keyEquivalentModifierMask = [.control, .option, .command]
        sleep.target = self
        menu.insertItem(sleep, at: 1)
        fakeSleepItem = sleep
        menuBar.menu = menu
        installEditMenu()
    }

    #if TESTLAUF
    /// `--probe ORDNER`: bedient Menü, Notch, Konverter und KI-Rückfragen in der echten App und fotografiert nur die eigenen Fenster.
    private func probe(_ folder: String) {
        func photo(_ window: NSWindow?, _ name: String) async {
            guard let window else { return print("FEHLT", name) }
            _ = await Shell.run("/usr/sbin/screencapture", ["-x", "-o", "-l\(window.windowNumber)", "\(folder)/\(name).png"], timeout: 10)
            print("Bild", name, window.frame)
        }
        func window2() -> NSWindow? { self.window }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        setvbuf(stdout, nil, _IONBF, 0)
        Task {
            await wait(1.5)
            // Keep Awake
            hub.layout.open = []
            hub.awake.start(.minutes(15))
            let list = await Shell.run("/usr/bin/pmset", ["-g", "assertions"], timeout: 10)
            print("awake aktiv", hub.awake.active, "pmset", list.map { String(decoding: $0.output, as: UTF8.self).components(separatedBy: "MacKnife: Keep Awake").count - 1 } ?? -1, "Symbol ist Tasse", menuBar.anyButton?.image?.isTemplate == false)
            // Kopierverlauf an einer eigenen Zwischenablage
            let board = NSPasteboard(name: .init("macknife-probe")), store = ClipStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("macknife-probe-\(UUID().uuidString)"), board: board)
            let was = store.on
            store.on = true
            for (text, type) in [("erstes", nil), ("geheim", "org.nspasteboard.ConcealedType"), ("zweites", nil)] as [(String, String?)] {
                board.clearContents(); board.setString(text, forType: .string)
                if let type { board.setString("", forType: .init(type)) }
                await wait(1.2)
            }
            print("Kopiert", store.history.clips.map(\.text))
            if let c = store.history.clips.last { store.copy(c); print("Zurück", board.string(forType: .string) ?? "-") }
            store.clear(keepPinned: false); store.on = was
            print("Zugriff auf die echte Zwischenablage", NSPasteboard.general.accessBehavior.rawValue)
            // Menü
            if let b = menuBar.anyButton { overview.toggle(below: b) }
            await wait(1.5)
            let window = NSApp.windows.first { $0.isVisible && abs($0.frame.width - OverviewView.width) < 2 }
            await photo(window, "menue")
            let before = window?.frame.height ?? 0
            hub.layout.open = ["ai", "mixer", "details", "awakeOptions", "clipboard", "converter"]
            await wait(1.5)
            await photo(window, "menue-offen")
            print("Menü wächst", before, "→", window?.frame.height ?? 0, "Bildschirm", NSScreen.main?.visibleFrame.height ?? 0)
            hub.layout.open = []
            await wait(0.5)
            print("Menü schrumpft", window?.frame.height ?? 0)
            overview.close()
            // Einstellungen: wie lange jede Seite bis zum Bild braucht
            showSettings(); await wait(1)
            for page in SettingsPage.allCases + SettingsPage.allCases {
                let start = Date()
                settings.page = page
                await Task.yield()
                window2()?.layoutIfNeeded(); window2()?.displayIfNeeded()
                print("Seite", page.rawValue, Int(Date().timeIntervalSince(start) * 1000), "ms")
                await wait(0.15)
            }
            await photo(window2(), "einstellungen")
            window2()?.close()
            if let cup = menuBar.iconForTest, let tiff = cup.tiffRepresentation { try? NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/tasse.png")); print("Tasse farbig", !cup.isTemplate) }
            // Konverter
            showConverter(); await wait(0.8); await photo(converterWindow, "konverter"); converterWindow?.close()
            // Notch
            let on = hub.layout.notchOn
            hub.layout.notchOn = true
            await wait(1)
            let n = notch.view?.window
            await photo(n, "notch-zu")
            notch.open(); await wait(1); await photo(n, "notch-offen")
            notch.close(); await wait(0.8); print("Notch zu", n?.frame ?? .zero)
            notch.activities.put(Activity(id: "probe", kind: .network, title: "Probe", symbol: "wifi"), peek: true)
            await wait(0.6); await photo(n, "notch-meldung")
            print("WARTE AUF KI")
            for _ in 0..<100 where hub.agents.requests.isEmpty { await wait(0.1) }
            await wait(0.8)
            print("Rückfragen", hub.agents.requests.count, "Notch", notch.phase, "Symbol", menuBar.anyButton?.title ?? "")
            await photo(n, "notch-frage")
            if let r = hub.agents.requests.first {
                // Statt des echten Touch-ID-Fensters: ablehnen.
                hub.agents.touchID = { _ in print("Touch ID verlangt"); return false }
                hub.agents.allow(r); await wait(0.3)
                print("Ohne echten Klick erlaubt?", hub.agents.requests.isEmpty)
                hub.agents.deny(r)
            }
            await wait(1)
            print("danach", hub.agents.requests.count, notch.phase)
            hub.layout.notchOn = on
            hub.awake.stop()
            let after = await Shell.run("/usr/bin/pmset", ["-g", "assertions"], timeout: 10)
            print("awake aus", !hub.awake.active, "pmset", after.map { String(decoding: $0.output, as: UTF8.self).components(separatedBy: "MacKnife: Keep Awake").count - 1 } ?? -1, "Symbol normal", menuBar.anyButton?.image?.isTemplate == true)
            print("FERTIG")
            NSApp.terminate(nil)
        }
    }

    private func overviewForTest() {
        guard let button = menuBar.anyButton else { return }
        overview.toggle(below: button)
        hub.speed.start()
        Task {
            while hub.speed.state == .running { try? await Task.sleep(for: .milliseconds(300)) }
            log.write("speed test", hub.speed.state == .failed ? "failed" : "finished")
        }
    }
    #endif

    /// Linksklick auf das Symbol oder einen Wert: Übersicht. Rechtsklick: das kurze Menü von oben.
    private func installOverview() {
        settings.metrics = menuBar.config
        settings.onMetricsChanged = { [weak self] in self?.menuBar.config = $0; self?.hub.metrics = $0 }
        let model = overview.model
        hub.metrics = menuBar.config
        func closing(_ run: @escaping (AppController) -> Void) -> () -> Void {
            { [weak self] in
                guard let self else { return }
                overview.close()
                notch.close()
                run(self)
            }
        }
        hub.command = closing { $0.showInput() }
        hub.fakeSleep = closing { $0.toggleFakeSleep() }
        hub.clean = closing { $0.clean() }
        hub.settings = { [weak self] page in closing { if let page { $0.settings.page = page }; $0.showSettings() }(); _ = self }
        hub.openConverter = closing { $0.showConverter() }
        model.checkUpdate = closing { $0.updater.check() }
        hub.log = closing { $0.openLog() }
        hub.quit = closing { $0.quit() }
        menuBar.onClick = { [weak self] in
            guard let self, !fakeSleep.active else { return }
            overview.toggle(below: $0)
        }
        menuBar.onReadings = { [weak self] in
            guard let self, menuBar.overviewOpen else { return }
            hub.readings = $0
        }
        overview.onToggle = { [weak self] _ in self?.watchReadings() }
        notch.onOpen = { [weak self] _ in self?.watchReadings() }
        installHub()
        updater.onPending = { [weak self] in
            self?.menuBar.alert = $0 != nil
            self?.overview.model.update = $0
        }
    }

    private func watchReadings() { menuBar.overviewOpen = overview.isOpen || notch.isOpen && hub.layout.notch.isVisible(NotchModule.stats) }

    private func installHub() {
        hub.style = settings.style
        hub.awake.onEvent = { [log] in log.write("keep awake", $0) }
        hub.awake.onChange = { [weak self] in self?.menuBar.awake = self?.hub.awake.active == true; self?.notch.activities.refresh() }
        hub.cleaning.onChange = { [weak self] in
            guard let self else { return }
            hub.clips.paused = hub.cleaning.active || fakeSleep.active
            hub.previews?.paused = hub.cleaning.active || fakeSleep.active
            hub.edges?.paused = hub.cleaning.active || fakeSleep.active
            hub.lid?.paused = hub.cleaning.active || fakeSleep.active
            log.write("cleaning mode", hub.cleaning.active ? "on" : "off")
        }
        hub.converter.onEvent = { [log] in log.write("converter", $0) }
        hub.media.onChange = { [weak self] in self?.notch.activities.refresh() }
        hub.timers.onChange = { [weak self] in self?.notch.activities.refresh() }
        hub.agents.onEvent = { [log] in log.write("ai desk", $0) }
        hub.agents.onChange = { [weak self] in
            guard let self else { return }
            menuBar.question = !hub.agents.requests.isEmpty
            notch.requestsChanged()
        }
        hub.agents.onDone = { [weak self] s in
            self?.notch.activities.put(Activity(id: "done-" + s.id, kind: .aiDone, title: L("\(s.service.title) is done", "\(s.service.title) ist fertig"), detail: s.project, symbol: "checkmark.circle.fill", tint: .systemGreen), peek: true)
        }
        hub.agents.touchID = { [weak self] in await self?.touchID(L("Confirm with Touch ID", "Mit Touch ID bestätigen"), show: $0, reason: L("approve this for your AI", "das für deine KI freigeben")) ?? false }
        hub.agents.start()
        notch.notices.onEvent = { [log] in log.write("notch", $0) }
        notch.notices.recover()
        let previews = Previews(hub: hub)
        previews.onEvent = { [log] in log.write("window previews", $0) }
        hub.previews = previews
        previews.apply()
        let edges = Edges(hub: hub)
        edges.onEvent = { [log] in log.write("trackpad edges", $0) }
        hub.edges = edges
        edges.apply()
        let lid = LidFold()
        lid.onEvent = { [log] in log.write("lid animation", $0) }
        hub.lid = lid
        lid.apply()
        hub.showNotch = { [weak self] in self?.notch.open() }
        hub.layout.onChange = { [weak self] in DispatchQueue.main.async { self?.notch.apply() } }
        notch.apply()
    }

    private func clean() {
        do { try hub.cleaning.start() } catch { overlay.show(L("Cleaning Mode", "Putzmodus"), detail: error.localizedDescription, hideAfter: 8) }
    }

    private func restyle() { window?.glass(hub.style); converterWindow?.glass(hub.style); overview.restyle() }
    private func showConverter() {
        guard !fakeSleep.active else { return }
        if converterWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: ConverterView(m: hub.converter, hub: hub)))
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.glass(hub.style)
            w.collectionBehavior = .moveToActiveSpace
            w.setContentSize(NSSize(width: 560, height: 440))
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            converterWindow = w
        }
        converterWindow?.title = "MacKnife – " + L("File converter", "Datei-Konverter")
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        converterWindow?.makeKeyAndOrderFront(nil)
    }

    /// MacKnife noch einmal geöffnet: Weg zurück, falls die Menüleiste voll oder das Symbol ausgeblendet ist.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    @objc private func toggleFakeSleep() {
        do { try fakeSleep.toggle() }
        catch { overlay.show("Fake Sleep", detail: error.localizedDescription, hideAfter: 8) }
    }

    /// Während der Sperre nimmt MacKnife vor Ort nichts an: kein Textfeld, kein Mikrofon, kein Kürzel außer dem zum Entsperren.
    private func fakeSleepChanged() {
        HotKeys.shared.only = fakeSleep.active ? ID.fakeSleep : nil
        menuBar.paused = fakeSleep.active
        if fakeSleep.active {
            if listening { cancelRecording() }
            input.close()
            window?.close()
            converterWindow?.close()
            overview.close()
        }
        notch.paused = fakeSleep.active
        hub.clips.paused = fakeSleep.active || hub.cleaning.active
        hub.previews?.paused = fakeSleep.active || hub.cleaning.active
        hub.edges?.paused = fakeSleep.active || hub.cleaning.active
        hub.lid?.paused = fakeSleep.active || hub.cleaning.active
        updateWake()
        log.write("fake sleep", fakeSleep.active ? "on" : "off")
    }

    /// Auch ein Update darf die Sperre nicht beenden.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard fakeSleep.active else { return .terminateNow }
        fakeSleep.showUnlock()
        return .terminateCancel
    }

    /// Sprache der App oder der Spracherkennung geändert: alles erneuern, was nur einmal gebaut wird.
    private func languageChanged() {
        installMenus()
        menuBar.rebuild()
        window?.title = Self.settingsTitle
        notch.refreshLanguage()
        wake.restart()
    }
    private static var settingsTitle: String { L("MacKnife – Settings", "MacKnife – Einstellungen") }

    /// Ohne Hauptmenü funktionieren ⌘V & Co. in den Textfeldern nicht. Sichtbar ist es, solange die Einstellungen offen sind.
    private func installEditMenu() {
        let main = NSMenu(), item = NSMenuItem(), edit = NSMenu(title: L("Edit", "Bearbeiten"))
        for (title, action, key) in [(L("Cut", "Ausschneiden"), #selector(NSText.cut(_:)), "x"), (L("Copy", "Kopieren"), #selector(NSText.copy(_:)), "c"),
                                     (L("Paste", "Einsetzen"), #selector(NSText.paste(_:)), "v"), (L("Select All", "Alles auswählen"), #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(NSMenuItem(title: title, action: action, keyEquivalent: key))
        }
        edit.addItem(NSMenuItem(title: L("Close Window", "Fenster schließen"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        // Das erste Menü trägt immer den Namen der App.
        let appItem = NSMenuItem(), app = NSMenu()
        app.addItem(NSMenuItem(title: L("Hide MacKnife", "MacKnife ausblenden"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        app.addItem(.separator())
        app.addItem(NSMenuItem(title: L("Quit MacKnife", "MacKnife beenden"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = app
        main.addItem(appItem)
        item.submenu = edit
        main.addItem(item)
        NSApp.mainMenu = main
    }

    // MARK: - Kürzel

    private func registerHotKeys() {
        let keys = HotKeys.shared
        keys.unregister(ID.text)
        keys.unregister(ID.voice)
        var ok: Bool
        if settings.textKey == settings.voiceKey {
            // Kurz drücken = Text, halten = Sprache. Aufnahme startet sofort, damit kein Wort fehlt.
            ok = keys.register(ID.text, settings.textKey, down: { [weak self] in self?.voiceDown() }, up: { [weak self] in
                guard let self else { return }
                if Date().timeIntervalSince(pressed) < 0.3 { cancelRecording(); tapped() }
                else { voiceUp() }
            })
        } else {
            ok = keys.register(ID.text, settings.textKey, down: { [weak self] in
                guard let self else { return }
                input.isOpen ? input.close() : showInput()
            })
            let toggle = settings.voiceToggle
            ok = keys.register(ID.voice, settings.voiceKey, down: { [weak self] in
                guard let self else { return }
                toggle && listening ? voiceUp() : voiceDown()
            }, up: { [weak self] in if !toggle { self?.voiceUp() } }) && ok
        }
        log.write("start", ok ? "shortcuts registered" : "shortcut taken")
        if !ok { overlay.show(L("Shortcut taken", "Kürzel belegt"), detail: L("Please choose another one in the settings.", "Bitte in den Einstellungen ein anderes wählen."), hideAfter: 6) }
    }

    /// Esc nur abfangen, während etwas läuft.
    func stopKey(_ on: Bool) {
        if on && (job != nil || listening) {
            HotKeys.shared.register(ID.stop, KeyCombo(keyCode: UInt32(kVK_Escape), modifiers: 0), down: { [weak self] in self?.stop() })
        } else {
            HotKeys.shared.unregister(ID.stop)
        }
        updateWake()
    }

    // MARK: - Aufwachwort

    /// Nicht während eines Auftrags oder einer Aufnahme: Sonst löst z. B. ein laufendes Video Befehle aus.
    private func updateWake() {
        wake.set(active: settings.wakeWord && !fakeSleep.active && job == nil && !listening
                 && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
    }

    private func woke() {
        log.write("voice", "wake word heard")
        overlay.unmute()
        rememberTarget()
        input.close()
        closeAnswer()
        overlay.show(L("🎙 Listening …", "🎙 Ich höre …"))
        HotKeys.shared.register(ID.stop, KeyCombo(keyCode: UInt32(kVK_Escape), modifiers: 0), down: { [weak self] in
            self?.wake.restart()
            self?.overlay.hide()
            HotKeys.shared.unregister(ID.stop)
        })
    }

    private func wakeCommand(_ text: String) {
        HotKeys.shared.unregister(ID.stop)
        if text.isEmpty { overlay.hide() } else { run(text, speechMs: nil) }
    }

    // MARK: - Eingabe

    private func rememberTarget() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != getpid() { target = front }
    }

    @objc private func showInput() {
        guard !fakeSleep.active else { return }
        rememberTarget()
        // Bei offener Frage erst ins Antwortfeld, beim nächsten Drücken ins normale Textfeld.
        if job == nil, questionOpen, overlay.showsQuestion, !overlay.isTyping {
            overlay.focusReply()
            return warmUp()
        }
        if job == nil { closeAnswer() }
        input.show()
        warmUp()
    }

    /// ⌥S: Bereich mit der Auswahl von macOS markieren, dann dazu fragen.
    private func snip() {
        guard !snipping else { return }
        guard CGPreflightScreenCaptureAccess() else {
            overlay.show(L("Screen Recording is off", "Bildschirmaufnahme fehlt"), detail: L("Allow it in the settings, then restart MacKnife.", "In den Einstellungen erlauben, danach MacKnife neu starten."), hideAfter: 6)
            settings.page = .permissions
            return showSettings()
        }
        rememberTarget()
        input.close()
        if job == nil { closeAnswer(); overlay.hide() }
        snipping = true
        Task {
            let image = await Snip.capture()
            snipping = false
            // nil: mit Esc abgebrochen.
            guard let image else { return }
            input.show(image: image)
            warmUp()
        }
    }

    private func closeAnswer() {
        guard overlay.model.reply != nil else { return }
        overlay.model.reply = nil
        overlay.hide()
        HotKeys.shared.unregister(ID.stop)
    }

    /// Kurz gedrückt bei gleichem Kürzel: Die Aufnahme hat eine offene Frage schon ausgeblendet, also wieder zeigen.
    private func tapped() {
        if panelWasOpen { return input.close() }
        if questionWasShown, let turn = dialog?.turns.last {
            overlay.showReply(turn.assistant, sources: [], detail: turn.user, field: L("Reply …", "Antworten …"))
            registerDismiss()
        }
        showInput()
    }

    private func registerDismiss() {
        HotKeys.shared.register(ID.stop, KeyCombo(keyCode: UInt32(kVK_Escape), modifiers: 0), down: { [weak self] in self?.dismissAnswer() })
    }

    /// Esc oder „Schließen“: Die Frage ist damit erledigt.
    private func dismissAnswer() {
        dialog = nil
        input.close()
        closeAnswer()
    }

    /// Nur LM Studio und Ollama auf diesem Mac. Ein Anbieter im Internet erfährt erst von einem Auftrag, wenn einer läuft.
    private func warmUp() {
        guard let model = LocalModel.toWarmUp(settings.provider, settings.localModel) else { return }
        Task { await LocalServer.start(for: model) }
    }

    /// Zugang zur gewählten KI. Es geht nie etwas an einen anderen Anbieter, auch nicht bei Fehlern.
    private func ai(_ command: String) async throws -> (api: ClaudeTransport, choice: ModelChoice, localModel: String?) {
        // Jetzt festhalten: Beim Warten auf den Schlüsselbund könnte die Einstellung wechseln.
        let choice = settings.model, provider = choice.provider
        if provider == .local {
            let model = settings.localModel
            if model.isBuiltIn {
                if engine.state != .ready { settings.page = .ai; showSettings() }
                else if !engine.running { overlay.show(L("Starting local AI …", "Starte lokale KI …"), detail: L("The first time takes a few seconds.", "Beim ersten Mal dauert das ein paar Sekunden.")) }
                let address = try await engine.start()
                return (ClaudeAPI(localBase: address.base, key: address.key), choice, model.id)
            }
            overlay.show(L("Starting local AI …", "Starte lokale KI …"), detail: command)
            guard await LocalServer.start(for: model) else {
                throw Failure(L("\(model.server) isn’t running. Please start it and try again.", "\(model.server) läuft nicht. Bitte starten und noch einmal versuchen."))
            }
            return (ClaudeAPI(local: model), choice, model.id)
        }
        overlay.show(L("Getting API key …", "Hole API-Key …"), detail: L("If macOS asks about the keychain: “Always Allow”.", "Fragt macOS nach dem Schlüsselbund: „Immer erlauben“."))
        guard let key = await Keychain.apiKey(provider) else {
            settings.page = .ai
            showSettings()
            throw Failure(L("This needs the AI: please save an API key for \(provider.title) in the settings or choose “Local AI”.", "Dafür braucht es die KI: bitte in den Einstellungen einen API-Key für \(provider.title) speichern oder „Lokale KI“ wählen."))
        }
        return (provider == .claude ? ClaudeAPI(key: key) : CloudAPI(provider: provider, key: key), choice, nil)
    }

    private func voiceDown() {
        guard !listening, !fakeSleep.active else { return }
        pressed = Date()
        panelWasOpen = input.isOpen
        questionWasShown = questionOpen && overlay.showsQuestion && !overlay.isTyping
        stop(silent: true)
        if job == nil { closeAnswer() }
        rememberTarget()
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            log.write("voice", "microphone not allowed"); return
        }
        log.write("voice", "key pressed")
        listening = true
        overlay.unmute()
        stopKey(true)
        warmUp()
        let previous = cleanup
        recorder = Task {
            await previous?.value
            let asked = Date()
            try await dictation.start(onReady: { [weak self] in
                // Erst jetzt nimmt das Mikrofon wirklich auf.
                guard let self, listening else { return }
                log.write("voice", "microphone recording", ms: Int(Date().timeIntervalSince(asked) * 1000))
                overlay.show(L("🎙 Listening …", "🎙 Ich höre …"))
            }, onText: { [weak self] text in
                guard let self, listening else { return }
                overlay.show(L("🎙 Listening …", "🎙 Ich höre …"), detail: text)
            })
        }
    }

    private func voiceUp() {
        guard listening else {
            if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized { settings.page = .permissions; showSettings() }
            return
        }
        listening = false
        input.close()
        stopKey(false)
        let released = Date()
        overlay.show(L("Understanding …", "Verstehe …"), detail: overlay.model.detail)
        Task {
            do {
                try await recorder?.value
                let held = Int(released.timeIntervalSince(pressed) * 1000)
                let text = try await dictation.finish()
                let s = dictation.stats
                log.write("voice", "released: \(s.buffers) buffers, level \(Int(s.peak * 100))%, \(text.isEmpty ? "nothing recognized" as LogText : "text recognized")", ms: held)
                if text.isEmpty {
                    overlay.show(L("Didn’t catch that.", "Nichts verstanden."), detail: held < 700 && !(settings.voiceToggle && settings.textKey != settings.voiceKey) ? L("Hold the key, speak once you see “Listening”, then let go.", "Taste gedrückt halten, erst bei „Ich höre“ sprechen, dann loslassen.")
                                 : s.peak < 0.01 ? L("The microphone only delivers silence. Check the input device in the sound settings.", "Das Mikrofon liefert nur Stille. Eingabegerät in den Toneinstellungen prüfen.") : "", hideAfter: 5)
                }
                else { run(text, speechMs: Int(Date().timeIntervalSince(released) * 1000), started: released) }
            } catch {
                dictation.cancel()
                log.write("voice", "error: \(error: error)")
                overlay.show(L("Speech error", "Sprachfehler"), detail: error.localizedDescription, hideAfter: 6)
            }
        }
    }

    private func cancelRecording() {
        guard listening else { return }
        listening = false
        stopKey(false)
        overlay.hide()
        let starting = recorder
        cleanup = Task { _ = try? await starting?.value; dictation.cancel() }
    }

    // MARK: - Ausführen

    /// Werkzeuge für eine freigegebene Verbindung der Claude-App.
    func remoteTools() -> Tools {
        let executor = Executor(catalog: catalog, log: log)
        executor.remote = true
        // Claude arbeitet mehrere Aufträge nacheinander ab; die Freigabe endet ohnehin nach 10 Minuten.
        let gate = Gate(log: log, limit: 200, permissions: settings.permissions, confirm: { [weak self] in
            await self?.touchID(L("Confirm with Touch ID", "Mit Touch ID bestätigen"), show: $0.summary, reason: L("perform this action", "diese Aktion ausführen")) ?? false
        }, perform: { try await executor.perform($0) })
        let tools = Tools(executor: executor, gate: gate) { [weak self] in self?.overlay.show($0, detail: "Claude") }
        tools.log = log
        // Claude kann Webseiten oder Mails gelesen haben.
        tools.sawContent = true
        return tools
    }

    func runTool(_ call: ToolCall, with tools: Tools) async -> (output: ToolOutput, isError: Bool, stopped: Bool) {
        input.close()
        closeAnswer()
        jobID += 1
        let id = jobID
        var result = (output: ToolOutput(L("Stopped.", "Gestoppt.")), isError: true, stopped: true)
        let task = Task {
            do { result = (try await tools.runShowingScreen(call), false, false) }
            catch is CancellationError {}
            catch {
                self.log.write("tool error", "\(tool: call.name, of: Tools.definitions): \(error: error)")
                result = (ToolOutput(error.localizedDescription), true, Task.isCancelled)
            }
        }
        job = task
        stopKey(true)
        await task.value
        if id == jobID {
            job = nil
            stopKey(false)
            overlay.ask(nil)
            overlay.show(result.isError ? L("Not done.", "Nicht ausgeführt.") : L("Done.", "Fertig."), detail: "Claude", hideAfter: 2)
        }
        return result
    }

    /// `done` ist nur bei Aufträgen von Claude gesetzt: (Ergebnis, Fehler, gestoppt).
    func run(_ command: String, speechMs: Int?, started: Date = Date(), image: String? = nil,
             done: ((String, Bool, Bool) -> Void)? = nil) {
        stop(silent: true)
        overlay.unmute()
        let fromClaude = done != nil
        if fromClaude { input.close(); closeAnswer() }
        jobID += 1
        let id = jobID
        log.write("request", fromClaude ? "from Claude" : "by the user")
        let executor = Executor(catalog: catalog, log: log)
        // Von Claude aus liegt meist Claude oder ein Terminal vorne: Die App muss erst geöffnet werden.
        executor.target = fromClaude ? nil : target
        executor.remote = fromClaude
        var waited = 0
        let gate = Gate(log: log, permissions: settings.permissions,
                        confirm: { [weak self] in
                            let asked = Date()
                            // Claude könnte „Ausführen“ selbst anklicken, Touch ID aber nicht.
                            let yes = fromClaude
                                ? await self?.touchID(L("Confirm with Touch ID", "Mit Touch ID bestätigen"), show: $0.summary, reason: L("perform this action", "diese Aktion ausführen")) ?? false
                                : await self?.confirm($0) ?? false
                            waited += Int(Date().timeIntervalSince(asked) * 1000)
                            return yes
                        },
                        perform: { try await executor.perform($0) })
        // Ein Ausschnitt beginnt ein neues Gespräch.
        let context = fromClaude || image != nil ? nil : dialog.flatMap { $0.isFresh() ? $0 : nil }
        let open = context?.asked ?? false
        let provider = settings.provider
        var times: [String: Int] = [:]
        if let speechMs { times["voice"] = speechMs }

        job = Task {
            var headline: String, detail = command
            var sources: [Source] = []
            var answered = false
            var failed = false, stopped = false, broken = false
            var outcome: LogText = "ok"
            var next: Dialog?
            do {
                // „Ja, auf Englisch“ kann eine Antwort sein: Bei offener Frage übersetzt die KI.
                if image == nil, !open, let t = Translation.parse(command) {
                    let ai = try await ai(command)
                    overlay.show(L("Translating …", "Übersetze …"), detail: command)
                    let reply = try await ai.api.send(ai.localModel.map { Translation.body(t.text, to: t.language, model: $0) }
                                                      ?? Translation.body(t.text, to: t.language, provider: ai.choice.provider))
                    try Task.checkCancellation()
                    guard reply.stopReason == "end_turn", !reply.text.isEmpty else { throw Failure(L("Translation incomplete.", "Übersetzung unvollständig.")) }
                    headline = reply.text
                    answered = true
                } else if image == nil, let actions = parser.parse(command), !(open && Dialog.isAnswer(command, actions: actions)) {
                    var results: [String] = []
                    for parsed in actions {
                        // Vor der Nachfrage, damit dort die echte Nummer steht.
                        let a = try await ContactLookup.resolve(parsed)
                        overlay.show(a.summary.components(separatedBy: "\n")[0], detail: command)
                        let t = Date()
                        do { results.append(try await gate.run(a, sawContent: fromClaude)) } catch {
                            guard let other = try await ContactLookup.second(for: parsed, after: error) else { throw error }
                            // Anderer Dienst als erwartet: immer fragen.
                            results.append(try await gate.run(other, sawContent: true))
                        }
                        times["action", default: 0] += Int(Date().timeIntervalSince(t) * 1000)
                    }
                    headline = results.joined(separator: " ")
                    // Die Liste bleibt zum Lesen stehen.
                    answered = actions.contains(.showTimers)
                } else {
                    let choice = settings.model
                    if fromClaude, choice.provider != .local, !Keychain.hasKey(choice.provider) {
                        throw Failure("MacKnife has no AI of its own set up. Do the steps yourself with the other MacKnife tools (open_app, read_ui, click, type_text …); they need no API key.")
                    }
                    let tools = Tools(executor: executor, gate: gate) { [weak self] in self?.overlay.show($0, detail: command) }
                    tools.log = log
                    // Ein Auftrag von Claude kann Text aus Webseiten oder Mails enthalten.
                    tools.sawContent = image != nil || fromClaude || context?.sawContent == true
                    let ai = try await ai(command)
                    try Task.checkCancellation()
                    if image == nil { tools.readAhead() }
                    let agent = Agent(transport: ai.api, choice: ai.choice, localModel: ai.localModel, tools: Tools.definitions,
                                      execute: { call in
                                          let t = Date()
                                          defer { times["action", default: 0] += Int(Date().timeIntervalSince(t) * 1000) }
                                          do { return try await tools.run(call) }
                                          catch { self.log.write("tool error", "\(tool: call.name, of: Tools.definitions): \(error: error)"); throw error }
                                      },
                                      status: { [weak self] in self?.overlay.show($0, detail: command) },
                                      timing: { [log] _, ms in times["ai", default: 0] += ms; log.write("ai", "answer", ms: ms) },
                                      observe: {
                                          let t = Date()
                                          defer { times["action", default: 0] += Int(Date().timeIntervalSince(t) * 1000) }
                                          return try? await tools.readScreen(settled: true)
                                      },
                                      onSearch: { [log] _ in
                                          tools.sawContent = true
                                          log.write("web search", "by the AI")
                                      },
                                      onSources: { sources = $0 })
                    headline = try await agent.run(command, image: image, history: context?.turns ?? [])
                    // Ohne Aktion am Mac war es eine Frage: Antwort zum Lesen stehen lassen.
                    answered = image != nil || gate.steps == 0 || !sources.isEmpty || Dialog.asks(headline)
                    // Ein erledigter Auftrag beendet das Gespräch.
                    if answered { next = Dialog(after: context, .init(user: command, assistant: headline, image: image), sawContent: tools.sawContent, acted: gate.steps > 0) }
                }
            } catch is CancellationError {
                headline = L("Stopped.", "Gestoppt.")
                failed = true; stopped = true
            } catch GateError.rejected {
                headline = L("Canceled.", "Abgebrochen.")
                failed = true; stopped = true
            } catch {
                failed = true; stopped = Task.isCancelled; broken = !stopped
                headline = stopped ? L("Stopped.", "Gestoppt.") : L("Error", "Fehler")
                detail = error.localizedDescription
                outcome = "failed: \(error: error)"
            }
            if stopped { outcome = "stopped" }
            let total = Int(Date().timeIntervalSince(started) * 1000) - waited
            if let action = times["action"] { times["action"] = max(0, action - waited) }
            let measured = [("voice", L("Voice", "Sprache")), ("ai", L("AI", "KI")), ("action", L("Action", "Aktion"))]
                .compactMap { key, name in times[key].map { "\(name) \($0) ms" } } + [L("total", "gesamt") + " \(total) ms"]
            log.write("done", "\(outcome) (voice \(times["voice"] ?? 0) ms, AI \(times["ai"] ?? 0) ms, action \(times["action"] ?? 0) ms)", ms: total)
            // Vor dem guard: auch ein verdrängter Auftrag muss Claude antworten.
            done?(broken ? detail : headline, failed, stopped)
            guard id == jobID else { return }
            job = nil
            // Nach einem Fehler bleibt das Gespräch, damit man es noch einmal versuchen kann.
            // Wurde inzwischen der Anbieter gewechselt, geht das Gespräch nicht an den neuen.
            if !fromClaude, !failed || stopped { dialog = settings.provider == provider ? next : nil }
            stopKey(false)
            overlay.ask(nil)
            if answered {
                // Jede Antwort der KI lässt sich fortsetzen, nicht nur erkannte Fragen.
                let asking = next?.asked == true && !fromClaude
                overlay.showReply(headline, sources: sources, detail: command, field: next == nil || fromClaude ? nil : asking ? L("Reply …", "Antworten …") : L("Ask a follow-up …", "Nachfragen …"))
                // Kam die Frage sofort, gleich lostippen. Nach Aktionen tippt der Benutzer vielleicht gerade woanders.
                if asking, gate.steps == 0, !input.isOpen { overlay.focusReply() }
                registerDismiss()
                // Nach Ablauf der Anzeige Esc wieder freigeben.
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(120))
                    if let self, id == jobID, job == nil, !listening { HotKeys.shared.unregister(ID.stop) }
                }
                return
            }
            overlay.show(headline, detail: detail + "\n" + measured.joined(separator: " · "), hideAfter: broken ? 8 : 4)
        }
        stopKey(true)
    }

    private func confirm(_ action: Action) async -> Bool {
        if Task.isCancelled { return false }
        overlay.show(L("May I do this?", "Darf ich das?"))
        return await withCheckedContinuation { c in
            pending = c
            overlay.model.answer = { [weak self] in self?.answer($0) }
            overlay.ask(action.summary)
            HotKeys.shared.register(ID.confirm, KeyCombo(keyCode: UInt32(kVK_Return), modifiers: UInt32(cmdKey)),
                                    down: { [weak self] in self?.answer(true) })
        }
    }

    private func answer(_ yes: Bool) {
        HotKeys.shared.unregister(ID.confirm)
        overlay.ask(nil)
        pending?.resume(returning: yes)
        pending = nil
    }

    func stop(silent: Bool = false) {
        authentication?.invalidate()
        if listening { cancelRecording() }
        guard let job else { return }
        job.cancel()
        answer(false)
        if !silent { overlay.show(L("Stopped.", "Gestoppt."), hideAfter: 2) }
        stopKey(false)
    }

    // MARK: - Menü

    @objc private func showSettings() {
        guard !fakeSleep.active else { return }
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(m: settings, updater: updater, engine: engine, log: LogControls(log: log), hub: hub)))
            w.title = Self.settingsTitle
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.glass(settings.style)
            w.collectionBehavior = .moveToActiveSpace
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        settings.refresh()
        // Das Fenster bleibt nach dem Schließen bestehen, die Seite meldet sich deshalb nicht noch einmal.
        hub.edges?.m.watching(settings.page == .edges)
        hub.lid?.m.watching(settings.page == .lid)
        if !AXIsProcessTrusted(), !UserDefaults.standard.bool(forKey: "welcomedPermissions") { UserDefaults.standard.set(true, forKey: "welcomedPermissions"); settings.page = .permissions }
        if settings.provider == .local { settings.findLocalModels() }
        refresh?.invalidate()
        refresh = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.settings.refresh(); self?.engine.refresh() }
        }
        // Mit Einstellungen wie eine normale App im Dock, sonst nur in der Menüleiste.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        if closing === window { refresh?.invalidate(); settings.stopRecording(); hub.edges?.m.watching(false); hub.lid?.m.watching(false) }
        // Solange noch eines der beiden Fenster offen ist, bleibt MacKnife im Dock.
        if ![window, converterWindow].contains(where: { $0 !== closing && $0?.isVisible == true }) { NSApp.setActivationPolicy(.accessory) }
    }
    @objc private func openLog() { NSWorkspace.shared.activateFileViewerSelecting([log.url]) }
    func applicationWillTerminate(_ notification: Notification) {
        engine.stop()
        hub.awake.stop()
        hub.cleaning.stop()
        hub.previews?.stop()
        hub.edges?.stop()
        hub.lid?.stop()
        hub.mixer.stop()
        notch.stop()
    }
    @objc private func quit() { NSApp.terminate(nil) }
}
