import AppKit
import AudioToolbox
import CoreAudio
import IOKit
import SidelightCore
import SwiftUI

@MainActor
final class EdgeModel: ObservableObject {
    private static let d = UserDefaults.standard
    @Published var on = d.bool(forKey: "edgesOn") { didSet { Self.d.set(on, forKey: "edgesOn"); onChange() } }
    @Published var zones = EdgeModel.load() { didSet { if let data = try? JSONEncoder().encode(zones.reduce(into: [String: EdgeZone]()) { $0[$1.key.rawValue] = $1.value }) { Self.d.set(data, forKey: "edgesZones") }; onChange() } }
    /// 1: Rund sechs Zentimeter gehen von 0 bis 100 %.
    @Published var speed = d.object(forKey: "edgesSpeed") as? Double ?? 1 { didSet { Self.d.set(speed, forKey: "edgesSpeed") } }
    @Published var haptics = d.object(forKey: "edgesHaptics") as? Bool ?? true { didSet { Self.d.set(haptics, forKey: "edgesHaptics") } }
    @Published var show = d.object(forKey: "edgesShow") as? Bool ?? true { didSet { Self.d.set(show, forKey: "edgesShow") } }
    static let speeds = 0.4...2.5
    var onChange: () -> Void = {}

    /// Für die Einstellungen: liegende Finger und der Rand, der gerade gilt.
    @Published var touches: [CGPoint] = []
    @Published var active: PadEdge?
    @Published var found = true
    @Published var pad = CGSize(width: 125, height: 77)
    var watching: (Bool) -> Void = { _ in }

    func zone(_ e: PadEdge) -> EdgeZone { zones[e] ?? EdgeZone.standard[e]! }
    func reset() { zones = EdgeZone.standard; speed = 1 }
    private static func load() -> [PadEdge: EdgeZone] {
        var all = EdgeZone.standard
        if let data = d.data(forKey: "edgesZones"), let saved = try? JSONDecoder().decode([String: EdgeZone].self, from: data) {
            for (k, v) in saved { if let e = PadEdge(rawValue: k) { all[e] = v } }
        }
        return all
    }
}

/// Liest und setzt die drei Werte. Alles von 0 bis 1.
@MainActor
final class EdgeLevels {
    struct Target { let name: String, value: Double, set: (Double) -> Void }
    private let ddc = ExternalDDC()
    private static let display = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static func f<T>(_ n: String, _ t: T.Type) -> T? { display.flatMap { dlsym($0, n) }.map { unsafeBitCast($0, to: t) } }
    private let can = f("DisplayServicesCanChangeBrightness", (@convention(c) (CGDirectDisplayID) -> Bool).self)
    private let get = f("DisplayServicesGetBrightness", (@convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32).self)
    private let put = f("DisplayServicesSetBrightness", (@convention(c) (CGDirectDisplayID, Float) -> Int32).self)
    private lazy var keys: NSObject? = {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW) != nil, let c = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return nil }
        return c.init()
    }()

    /// nil: lässt sich hier nicht einstellen.
    func target(_ a: EdgeAction, at p: CGPoint, _ done: @escaping @MainActor (Target?) -> Void) {
        switch a {
        case .off: done(nil)
        case .volume: done(volume())
        case .keyboard: done(keyboard())
        case .display:
            var id = CGMainDisplayID(), n: UInt32 = 0, v: Float = 0
            CGGetDisplaysWithPoint(p, 1, &id, &n)
            let name = NSScreen.screens.first { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID == id }?.localizedName ?? a.title
            if can?(id) == true, get?(id, &v) == 0 { return done(Target(name: name, value: Double(v)) { [put] in _ = put?(id, Float($0)) }) }
            ddc.brightness { [ddc] r in
                DispatchQueue.main.async { MainActor.assumeIsolated { done(r.map { r in Target(name: name, value: r.value) { ddc.set($0, most: r.most) } }) } }
            }
        }
    }
    private func volume() -> Target? {
        let out = AudioInfo.output
        var a = AudioInfo.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput), ok = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(out, &a, &ok) == noErr, ok.boolValue, let now = AudioInfo.value(out, a.mSelector, Float(0), a.mScope) else { return nil }
        let muted = AudioInfo.value(out, kAudioDevicePropertyMute, UInt32(0), kAudioDevicePropertyScopeOutput) == 1
        return Target(name: AudioInfo.name(out), value: muted ? 0 : Double(now)) { x in
            var v = Float(x), m = UInt32(0), mute = AudioInfo.address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
            AudioObjectSetPropertyData(out, &a, 0, nil, UInt32(MemoryLayout<Float>.size), &v)
            if muted, x > 0 { AudioObjectSetPropertyData(out, &mute, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m) }
        }
    }
    private func keyboard() -> Target? {
        let ids = NSSelectorFromString("copyKeyboardBacklightIDs"), read = NSSelectorFromString("brightnessForKeyboard:"), write = NSSelectorFromString("setBrightness:forKeyboard:")
        guard let keys, [ids, read, write].allSatisfy(keys.responds(to:)), let id = (keys.perform(ids)?.takeRetainedValue() as? [NSNumber])?.first?.uint64Value else { return nil }
        let get = unsafeBitCast(keys.method(for: read), to: (@convention(c) (NSObject, Selector, UInt64) -> Float).self)
        let put = unsafeBitCast(keys.method(for: write), to: (@convention(c) (NSObject, Selector, Float, UInt64) -> Bool).self)
        return Target(name: L("Keyboard", "Tastatur"), value: Double(min(1, max(0, get(keys, read, id))))) { _ = put(keys, write, Float($0), id) }
    }
}

/// Wischen am Rand des Trackpads stellt Lautstärke und Helligkeit ein.
@MainActor
final class Edges: NSObject {
    let m = EdgeModel()
    var onEvent: (LogText) -> Void = { _ in }
    var paused = false { didSet { if paused != oldValue { apply() } } }
    private let pad = Trackpad.shared, levels = EdgeLevels(), meter: EdgeMeter
    private var locked = false, watching = false, running = false
    private var port: IONotificationPortRef?, again: Task<Void, Never>?, health: Timer?
    /// Was gerade eingestellt wird. `way` sammelt, bis der alte Wert gelesen ist.
    private var target: EdgeLevels.Target?, value = 0.0, way = 0.0, round = 0, edge: PadEdge?, heard = 0.0

    init(hub: Hub) {
        meter = EdgeMeter(hub: hub)
        super.init()
        m.onChange = { [weak self] in self?.apply() }
        m.watching = { [weak self] in self?.watching = $0; self?.apply() }
        pad.onEdge = { [weak self] e, p in self?.take(e, p) }
        pad.onTouches = { [weak self] in self?.m.touches = $0 }
        locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
        let all = DistributedNotificationCenter.default(), work = NSWorkspace.shared.notificationCenter
        all.addObserver(self, selector: #selector(lock), name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        all.addObserver(self, selector: #selector(unlock), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        for n in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] { work.addObserver(self, selector: #selector(woke), name: n, object: nil) }
        work.addObserver(self, selector: #selector(slept), name: NSWorkspace.willSleepNotification, object: nil)
    }
    @objc private func lock() { locked = true; apply() }
    @objc private func unlock() { locked = false; apply(); woke() }
    @objc private func slept() { finish(); pad.cancel() }
    /// Nach dem Aufwachen meldet sich das alte Trackpad manchmal nie wieder. Dann neu suchen und nachsehen, ob wirklich etwas ankommt.
    @objc private func woke() {
        guard running else { return }
        again?.cancel()
        again = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            restart()
            for s in [3.0, 6, 12] {
                let frames = pad.count, moves = CGEventSource.counterForEventType(.combinedSessionState, eventType: .mouseMoved)
                try? await Task.sleep(for: .seconds(s))
                guard !Task.isCancelled, running else { return }
                // Der Zeiger bewegt sich, aber kein Finger kommt an: Entweder eine Maus oder ein totes Gerät. Neu suchen schadet in beiden Fällen nicht.
                if !pad.healthy || pad.count == frames && CGEventSource.counterForEventType(.combinedSessionState, eventType: .mouseMoved) &- moves > 20 { restart() }
            }
        }
    }
    private func restart() {
        finish()
        m.found = pad.start(); m.pad = pad.pad
        onEvent(m.found ? "trackpad found" : "no trackpad")
    }

    func apply() {
        let edges = m.on && !paused && !locked, want = edges || watching
        pad.set(zones: m.zones, edges: edges, live: watching)
        if !edges { finish() }
        guard want != running else { return }
        running = want
        if want {
            restart(); watchDevices()
            health = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        } else {
            again?.cancel(); health?.invalidate(); health = nil; pad.stop(); m.touches = []
            if let port { IONotificationPortDestroy(port); self.port = nil }
        }
    }
    func stop() { finish(); pad.stop() }
    private var beat = 0
    private func check() {
        // Bleibt das Abheben aus, darf der Zeiger nicht hängen bleiben.
        if edge != nil, ProcessInfo.processInfo.systemUptime - pad.last > 2 { pad.cancel(); finish() }
        beat += 1
        if beat % 10 == 0, edge == nil, !pad.healthy { restart() }
    }
    /// Ein Magic Trackpad kommt dazu oder geht weg.
    private func watchDevices() {
        guard port == nil, let p = IONotificationPortCreate(kIOMainPortDefault) else { return }
        port = p
        IONotificationPortSetDispatchQueue(p, .main)
        let me = Unmanaged.passUnretained(self).toOpaque()
        for n in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var i: io_iterator_t = 0
            let call: IOServiceMatchingCallback = { ref, i in
                while case let o = IOIteratorNext(i), o != 0 { IOObjectRelease(o) }
                MainActor.assumeIsolated { Unmanaged<Edges>.fromOpaque(ref!).takeUnretainedValue().woke() }
            }
            if IOServiceAddMatchingNotification(p, n, IOServiceMatching("AppleMultitouchDevice"), call, me, &i) == KERN_SUCCESS { while case let o = IOIteratorNext(i), o != 0 { IOObjectRelease(o) } }
        }
    }

    private func take(_ e: EdgeTracker.Event, _ spot: CGPoint) {
        switch e {
        case .near: break
        case .begin(let side):
            guard m.on, !paused, !locked else { return }
            finish()
            let z = m.zone(side)
            edge = side; m.active = side; round += 1; way = 0; target = nil
            PointerHold.hold(spot)
            tick()
            let mine = round
            levels.target(z.action, at: spot) { [weak self] t in
                guard let self, round == mine, edge != nil else { return }
                guard let t else { onEvent("not adjustable"); return meter.show(z.action, nil, side, spot, L("Not adjustable here", "Hier nicht einstellbar")) }
                target = t; value = t.value; heard = value
                meter.name = t.name
                move(side, 0, spot)
            }
        case .move(let side, let mm):
            guard edge == side else { return }
            PointerHold.keep()
            move(side, mm, spot)
        case .end: finish()
        }
    }
    private func move(_ side: PadEdge, _ mm: Double, _ spot: CGPoint) {
        let z = m.zone(side)
        way += (z.flipped ? -mm : mm) / 60 * m.speed
        guard let target else { return }
        let old = value
        value = min(1, max(0, value + way)); way = 0
        if value != old {
            target.set(value)
            // Ein Klick an den Enden, sonst alle zehn Prozent.
            if value == 0 || value == 1 || abs(value - heard) >= 0.1 { heard = value; tick() }
        }
        if m.show { meter.show(z.action, value, side, spot, target.name) }
    }
    private func tick() { if m.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) } }
    private func finish() {
        guard edge != nil else { return }
        edge = nil; target = nil; m.active = nil; round += 1
        PointerHold.release()
        meter.fade()
        onEvent("edge used")
    }
    #if TESTLAUF
    func read(_ a: EdgeAction, at p: CGPoint) async -> EdgeLevels.Target? { await withCheckedContinuation { c in levels.target(a, at: p) { c.resume(returning: $0) } } }
    var meterOn: Bool { meter.visible }
    func sampleMeter() -> [AnyView] { [AnyView(EdgeMeterView(hub: meter.hub, m: meter.sample(.volume, 0.62, true))), AnyView(EdgeMeterView(hub: meter.hub, m: meter.sample(.keyboard, 0.3, false)))] }
    #endif
}

/// Kleine Anzeige am passenden Rand des Bildschirms.
@MainActor
final class EdgeMeter {
    final class Model: ObservableObject { 
        @Published var action = EdgeAction.volume
        @Published var value: Double? = 0.0
        @Published var vertical = true
        @Published var name = ""
        @Published var on = false
    }
    let hub: Hub, m = Model()
    var name = ""
    private let panel = FloatingPanel(width: 64, height: 240)
    private var hiding: Task<Void, Never>?
    init(hub: Hub) {
        self.hub = hub
        panel.ignoresMouseEvents = true; panel.hasShadow = false
        panel.contentView = NSHostingView(rootView: EdgeMeterView(hub: hub, m: m))
    }
    var visible: Bool { panel.isVisible }
    func show(_ a: EdgeAction, _ v: Double?, _ side: PadEdge, _ spot: CGPoint, _ name: String) {
        hiding?.cancel()
        m.action = a; m.value = v; m.name = name; m.vertical = side.vertical
        if !panel.isVisible || !m.on {
            let top = NSScreen.screens.first?.frame.maxY ?? 0, p = NSPoint(x: spot.x, y: top - spot.y)
            guard let s = (NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? .main)?.visibleFrame else { return }
            let size = side.vertical ? NSSize(width: 84, height: 260) : NSSize(width: 300, height: 76)
            let x = side == .left ? s.minX + 10 : side == .right ? s.maxX - size.width - 10 : s.midX - size.width / 2
            let y = side == .top ? s.maxY - size.height - 10 : side == .bottom ? s.minY + 10 : s.midY - size.height / 2
            panel.appearance = hub.style.appearance
            panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
            panel.orderFrontRegardless()
            withAnimation(.easeOut(duration: 0.15)) { m.on = true }
        }
    }
    func fade() {
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: .milliseconds(m.value == nil ? 1400 : 700))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) { m.on = false }
            try? await Task.sleep(for: .milliseconds(220))
            if !Task.isCancelled { panel.orderOut(nil) }
        }
    }
    func sample(_ a: EdgeAction, _ v: Double, _ vertical: Bool) -> Model { let s = Model(); s.action = a; s.value = v; s.vertical = vertical; s.on = true; return s }
}

struct EdgeMeterView: View {
    let hub: Hub
    @ObservedObject var m: EdgeMeter.Model
    private var text: String { m.value.map { "\(Int(($0 * 100).rounded())) %" } ?? "–" }
    private var symbol: String { m.action == .volume && m.value == 0 ? "speaker.slash.fill" : m.action.symbol }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10 + 24 * hub.style.roundness, style: .continuous)
        Group {
            if m.value == nil {
                VStack(spacing: 6) { Image(systemName: symbol); Text(m.name).font(.caption).multilineTextAlignment(.center) }.padding(10)
            } else if m.vertical {
                VStack(spacing: 10) { Text(text).font(.callout.weight(.semibold)).monospacedDigit(); bar; Image(systemName: symbol).font(.title3).frame(height: 22) }.padding(.vertical, 14)
            } else {
                HStack(spacing: 12) { Image(systemName: symbol).font(.title3).frame(width: 26); bar; Text(text).font(.callout.weight(.semibold)).monospacedDigit().frame(width: 50, alignment: .trailing) }.padding(.horizontal, 16)
            }
        }
        .frame(width: m.vertical ? 64 : 280, height: m.vertical ? 240 : 56)
        .glassFill(.displays, shape, plain: Color(nsColor: .windowBackgroundColor))
        .glassRoot(hub.style)
        .padding(10)
        .opacity(m.on ? 1 : 0)
        .accessibilityElement().accessibilityLabel(m.action.title).accessibilityValue(text)
    }
    private var bar: some View {
        GeometryReader { g in
            let v = m.value ?? 0
            ZStack(alignment: m.vertical ? .bottom : .leading) {
                Capsule().fill(.primary.opacity(0.15))
                Capsule().fill(.primary).frame(width: m.vertical ? nil : max(g.size.height, g.size.width * v), height: m.vertical ? max(g.size.width, g.size.height * v) : nil).opacity(v == 0 ? 0 : 1)
            }
        }
        .frame(width: m.vertical ? 12 : nil, height: m.vertical ? nil : 12)
    }
}

struct EdgeSettings: View {
    @ObservedObject var m: EdgeModel
    @StateObject private var pick = Pick()
    private final class Pick: ObservableObject { @Published var edge = PadEdge.right }
    private func zone<T>(_ key: WritableKeyPath<EdgeZone, T>) -> Binding<T> {
        Binding(get: { m.zone(pick.edge)[keyPath: key] }, set: { var z = m.zone(pick.edge); z[keyPath: key] = $0; m.zones[pick.edge] = z })
    }
    var body: some View {
        Section {
            Toggle(L("Slide along the trackpad edges", "Am Rand des Trackpads wischen"), isOn: $m.on)
            Text(L("Put one finger on an edge and slide along it: up and down at the sides, left and right at the top and bottom. The pointer stays still meanwhile.",
                   "Setz einen Finger am Rand auf und gleite daran entlang: an den Seiten hoch und runter, oben und unten nach links und rechts. Der Zeiger bleibt dabei stehen.")).small()
            if !m.found { Text(L("No trackpad found.", "Kein Trackpad gefunden.")).font(.caption).foregroundStyle(.orange) }
        }
        Section {
            drawing.frame(maxWidth: .infinity).padding(.vertical, 6)
            Picker(L("Edge", "Rand"), selection: $pick.edge) { ForEach(PadEdge.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            Picker(L("Controls", "Stellt ein"), selection: zone(\.action)) { ForEach(EdgeAction.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) } }
            if m.zone(pick.edge).action != .off {
                slider(L("Width", "Breite"), zone(\.width), EdgeZone.widths, String(format: "%.0f mm", m.zone(pick.edge).width))
                slider(pick.edge.vertical ? L("From (bottom)", "Anfang (unten)") : L("From (left)", "Anfang (links)"), Binding(get: { m.zone(pick.edge).from }, set: { let to = m.zone(pick.edge).to; zone(\.from).wrappedValue = min($0, to - EdgeZone.shortest) }), 0...1, percent(m.zone(pick.edge).from))
                slider(pick.edge.vertical ? L("To (top)", "Ende (oben)") : L("To (right)", "Ende (rechts)"), Binding(get: { m.zone(pick.edge).to }, set: { let from = m.zone(pick.edge).from; zone(\.to).wrappedValue = max($0, from + EdgeZone.shortest) }), 0...1, percent(m.zone(pick.edge).to))
                Toggle(L("Reverse direction", "Richtung umkehren"), isOn: zone(\.flipped))
            }
        } header: { Text(L("Areas", "Flächen")) } footer: {
            Text(L("Your fingers appear in the picture while you touch the trackpad. Click an edge to change it.", "Deine Finger erscheinen im Bild, solange du das Trackpad berührst. Klick auf einen Rand, um ihn zu ändern.")).small()
        }
        Section {
            slider(L("Speed", "Tempo"), $m.speed, EdgeModel.speeds, String(format: "%.1f×", m.speed))
            Toggle(L("Show the level on the screen", "Wert auf dem Bildschirm zeigen"), isOn: $m.show)
            Toggle(L("Feel small clicks", "Kleine Klicks spüren"), isOn: $m.haptics)
            Button(L("Reset areas", "Flächen zurücksetzen")) { m.reset() }
            Text(L("Screen brightness changes the display the pointer is on. An external monitor must allow it (DDC), and only one can be connected. Finger positions are only evaluated at that moment, never stored or sent. Turn off similar features in other apps, otherwise both react.",
                   "Die Bildschirmhelligkeit gilt für den Bildschirm, auf dem der Zeiger steht. Ein externer Monitor muss das zulassen (DDC), und es darf nur einer angeschlossen sein. Wo deine Finger liegen, wird nur im Moment ausgewertet und nie gespeichert oder verschickt. Schalte ähnliche Funktionen in anderen Apps aus, sonst reagieren beide.")).small()
        }
        .onAppear { m.watching(true) }.onDisappear { m.watching(false) }
    }
    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }
    private func slider(_ t: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ text: String) -> some View {
        LabeledContent(t) { HStack { Slider(value: v, in: r).frame(width: 220).labelsHidden().accessibilityLabel(t); Text(text).monospacedDigit().frame(width: 52, alignment: .trailing) } }
    }
    private static let colors: [EdgeAction: Color] = [.volume: .blue, .display: .orange, .keyboard: .purple, .off: .gray]
    private var drawing: some View {
        let scale = 330 / m.pad.width, size = CGSize(width: 330, height: m.pad.height * scale)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 14).fill(.primary.opacity(0.06))
            ForEach(PadEdge.allCases) { e in
                let z = m.zone(e), r = z.rect(e, m.pad), color = Self.colors[z.action] ?? .gray, hot = m.active == e
                RoundedRectangle(cornerRadius: 5).fill(color.opacity(hot ? 0.9 : z.action == .off ? 0.12 : 0.4))
                    .overlay { if z.action != .off { Image(systemName: z.action.symbol).font(.caption).foregroundStyle(hot ? .white : .primary) } }
                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(color, lineWidth: pick.edge == e ? 2 : 0) }
                    .frame(width: r.width * scale, height: r.height * scale)
                    .contentShape(Rectangle()).onTapGesture { pick.edge = e }
                    .offset(x: r.minX * scale, y: size.height - r.maxY * scale)
                    .accessibilityLabel("\(e.title): \(z.action.title)").accessibilityAddTraits(.isButton)
            }
            ForEach(Array(m.touches.enumerated()), id: \.offset) { _, p in
                Circle().fill(.primary.opacity(0.75)).frame(width: 18, height: 18).offset(x: p.x * size.width - 9, y: (1 - p.y) * size.height - 9).allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height).clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.2)))
    }
}
