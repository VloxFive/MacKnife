import AppKit
import SidelightCore
import Combine
import SwiftUI

@MainActor
final class NotchModel: ObservableObject {
    enum Phase { case closed, peek, open }
    /// Echte Notch, nachgebaute Notch oder freistehende Insel.
    enum Look { case real, notch, island }
    @Published var phase = Phase.closed
    @Published var peek: Activity?
    /// Größe der echten Notch oder ihres Ersatzes auf anderen Bildschirmen.
    @Published var notch = NSSize(width: 185, height: 32)
    @Published var look = Look.real
    /// Was man gerade sieht. Nur das bewegt sich, das Fenster hat vorher schon genug Platz.
    @Published var size = NSSize(width: 185, height: 32)
    /// Breite und Höhe des Inhalts. Er hat von Anfang an seine endgültige Breite, damit beim Aufklappen nichts umbricht.
    @Published var openWidth: CGFloat = 460
    @Published var maxHeight: CGFloat = 440
    @Published var openContent: CGFloat = 260
    @Published var peekContent: CGFloat = 60
    @Published var targeted = false
    @Published var opened = 0
    var tap: () -> Void = {}, openForDrop: () -> Void = {}

    static let wing: CGFloat = 58, footer: CGFloat = 30
    /// „Bewegung reduzieren“: wächst ruhig ohne Nachfedern, der Inhalt blendet nur ein. Ganz ohne Übergang käme sie aus dem Nichts.
    static var calm: Bool {
        #if TESTLAUF
        if UserDefaults.standard.bool(forKey: "notchMotion") { return false }
        #endif
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    /// Abstand der Insel zum Rand.
    var gap: CGFloat { look == .island ? 4 : 0 }
    var peekWidth: CGFloat { max(notch.width + Self.wing * 2, 360) }
    func wanted(busy: Bool) -> NSSize {
        switch phase {
        case .closed: return NSSize(width: busy ? notch.width + Self.wing * 2 : notch.width, height: notch.height)
        case .peek: return NSSize(width: peekWidth, height: notch.height + min(peekContent, maxHeight))
        case .open: return NSSize(width: openWidth, height: notch.height + min(openContent + Self.footer, maxHeight))
        }
    }
    func shape(classic: Bool) -> NotchShape {
        let big: CGFloat = classic ? 12 : 26
        if look == .island { return NotchShape(ear: 0, top: phase == .closed ? notch.height / 2 : big, bottom: phase == .closed ? notch.height / 2 : big) }
        return NotchShape(ear: phase == .closed ? 0 : classic ? 6 : 12, top: 0, bottom: phase == .closed ? min(10, notch.height / 2) : big)
    }
}

/// Oben geht sie mit kleinen Bögen in den Bildschirmrand über, als wüchse sie aus der echten Notch. Als Insel ist sie rundum rund.
struct NotchShape: InsettableShape {
    var ear: CGFloat, top: CGFloat, bottom: CGFloat
    var inset: CGFloat = 0
    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(ear, AnimatablePair(top, bottom)) }
        set { ear = newValue.first; top = newValue.second.first; bottom = newValue.second.second }
    }
    func inset(by amount: CGFloat) -> NotchShape { var s = self; s.inset += amount; return s }
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset), left = r.minX + ear, right = r.maxX - ear
        let b = max(0, min(bottom, (right - left) / 2, r.height - max(ear, top))), t = max(0, min(top, (right - left) / 2, r.height / 2))
        var p = Path()
        if ear > 0 {
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addQuadCurve(to: CGPoint(x: left, y: r.minY + ear), control: CGPoint(x: left, y: r.minY))
        } else {
            p.move(to: CGPoint(x: left + t, y: r.minY))
            p.addArc(tangent1End: CGPoint(x: left, y: r.minY), tangent2End: CGPoint(x: left, y: r.minY + t), radius: t)
        }
        p.addLine(to: CGPoint(x: left, y: r.maxY - b))
        p.addArc(tangent1End: CGPoint(x: left, y: r.maxY), tangent2End: CGPoint(x: left + b, y: r.maxY), radius: b)
        p.addLine(to: CGPoint(x: right - b, y: r.maxY))
        p.addArc(tangent1End: CGPoint(x: right, y: r.maxY), tangent2End: CGPoint(x: right, y: r.maxY - b), radius: b)
        if ear > 0 {
            p.addLine(to: CGPoint(x: right, y: r.minY + ear))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: right, y: r.minY))
        } else {
            p.addLine(to: CGPoint(x: right, y: r.minY + t))
            p.addArc(tangent1End: CGPoint(x: right, y: r.minY), tangent2End: CGPoint(x: right - t, y: r.minY), radius: t)
        }
        p.closeSubpath()
        return p
    }
}

struct NotchView: View {
    @ObservedObject var hub: Hub
    @ObservedObject var m: NotchModel
    @ObservedObject var layout: Layout
    @ObservedObject var activities: Activities
    @ObservedObject var agents: Agents
    @ObservedObject var timers: Timers
    static let wing = NotchModel.wing

    init(hub: Hub, model: NotchModel, activities: Activities) { self.hub = hub; m = model; layout = hub.layout; self.activities = activities; agents = hub.agents; timers = hub.timers }

    var body: some View {
        let first = activities.visible.first, shape = m.shape(classic: hub.style.at(.notch).kind == .classic)
        ZStack(alignment: .top) {
            Group {
                if m.phase == .open { modules.frame(width: m.openWidth).transition(Self.arrive) }
                else if m.phase == .peek { peeking.frame(width: m.peekWidth).transition(Self.arrive) }
            }
            .padding(.top, m.notch.height)
            strip(first).frame(height: m.notch.height).environment(\.colorScheme, .dark)
        }
        .frame(width: m.size.width, height: m.size.height, alignment: .top)
        .padding(.horizontal, shape.ear)
        .background(background(shape))
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture { m.tap() }
        .padding(.top, m.gap)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: m.targeted) { if m.targeted { m.openForDrop() } }
        .acceptsFiles($m.targeted) { hub.converter.add($0); hub.openConverter() }
        .id(m.opened)
        .glassRoot(hub.style.at(.notch).inPanel)
    }
    /// Der Inhalt taucht weich auf, während die Form wächst, statt einfach da zu sein.
    private static var arrive: AnyTransition {
        NotchModel.calm ? .asymmetric(insertion: .opacity.animation(.easeInOut(duration: 0.28).delay(0.14)), removal: .opacity.animation(.easeOut(duration: 0.18)))
            : .asymmetric(insertion: AnyTransition(.blurReplace).combined(with: .scale(scale: 0.9, anchor: .top)).animation(.smooth(duration: 0.4).delay(0.1)),
                          removal: AnyTransition(.blurReplace).combined(with: .scale(scale: 0.94, anchor: .top)).animation(.smooth(duration: 0.2)))
    }
    private func measured(_ v: some View, _ path: ReferenceWritableKeyPath<NotchModel, CGFloat>) -> some View {
        v.background(GeometryReader { g in Color.clear.onChange(of: g.size.height, initial: true) { if abs(m[keyPath: path] - g.size.height) > 0.5 { m[keyPath: path] = g.size.height } } })
    }
    @ViewBuilder private var peeking: some View {
        if let r = agents.requests.first, m.peek?.kind == .approval {
            // Lange Fragen lassen sich blättern, sonst läge „Senden“ außerhalb.
            ScrollView { measured(RequestCard(m: agents, r: r).padding(12), \.peekContent) }.scrollBounceBehavior(.basedOnSize).frame(height: min(m.peekContent, m.maxHeight))
        } else if let p = m.peek { measured(peek(p), \.peekContent) }
    }

    /// Neben der Kamera immer schwarz, damit die Notch eins bleibt. Darunter der Stil des Suchfensters.
    private func background(_ shape: NotchShape) -> some View {
        ZStack {
            if m.phase != .closed { surface(shape).transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeIn(duration: 0.25).delay(0.1)))) }
            // Erst schwarz herauswachsen, dann zum Glas werden. Gleichzeitig wäre sie mittendrin durchsichtig.
            // Nur die Deckkraft läuft verzögert, die Größe muss mit der Form mitgehen.
            Color.black.animation(m.phase == .closed ? .easeOut(duration: 0.12) : .easeInOut(duration: 0.3).delay(0.16)) { $0.opacity(m.phase == .closed ? 1 : 0) }
        }
    }
    @ViewBuilder private func surface(_ shape: NotchShape) -> some View {
        let black = m.look == .island ? 0 : m.notch.height
        if let stops = hub.style.at(.notch).stops {
            let top = Color(nsColor: stops.top.nsColor), bottom = Color(nsColor: stops.bottom.nsColor)
            VStack(spacing: 0) {
                Color.black.frame(height: black)
                LinearGradient(stops: m.look == .island ? [.init(color: top, location: 0), .init(color: bottom, location: 1)]
                               : [.init(color: .black, location: 0), .init(color: top, location: 0.12), .init(color: bottom, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .overlay(LinearGradient(colors: [m.look == .island ? hub.style.at(.notch).wash : .clear, hub.style.at(.notch).wash], startPoint: .top, endPoint: .center).padding(.top, black))
            .glassEffect(hub.style.at(.notch).glass, in: shape)
        } else {
            VStack(spacing: 0) { Color.black.frame(height: black); MatteBackground(style: hub.style.at(.notch), radius: 0) }
        }
    }

    private func strip(_ a: Activity?) -> some View {
        HStack(spacing: 0) {
            if let a {
                Group {
                    if let icon = a.icon { Image(nsImage: icon).resizable().scaledToFit().frame(width: 20, height: 20) }
                    else { Image(systemName: a.symbol).foregroundStyle(Color(nsColor: a.tint)) }
                }
                .frame(width: Self.wing)
                Spacer(minLength: 0)
                Group {
                    if let end = a.countdown { TimelineView(.periodic(from: .now, by: 1)) { c in Text(KeepAwakePlan.left(end.timeIntervalSince(c.date))) } }
                    else if let p = a.progress { Ring(share: p, color: Color(nsColor: a.tint)).frame(width: 16, height: 16) }
                    else if !a.value.isEmpty { Text(a.value) }
                    else if a.kind == .media { Image(systemName: "waveform").symbolEffect(.variableColor.iterative, options: .repeating).foregroundStyle(Color(nsColor: a.tint)) }
                    else if a.kind == .aiWorking || a.kind == .speed { ProgressView().controlSize(.mini) }
                }
                .font(.system(size: 11, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(Color(nsColor: a.tint)).frame(width: Self.wing)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore).accessibilityLabel(a.map { "\($0.title) \($0.detail)" } ?? "MacKnife Notch")
    }

    private func peek(_ a: Activity) -> some View { ActivityRow(a: a).padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading) }

    /// Was gerade etwas zu zeigen hat. Leere Bausteine sollen keine Lücke lassen.
    static func items(_ hub: Hub, _ activities: Activities) -> [NotchModule] {
        hub.layout.notch.visible(NotchModule.self).filter {
            switch $0 {
            case .media: return hub.media.song != nil
            case .activities: return !running(activities).isEmpty
            default: return true
            }
        }
    }
    private static func running(_ a: Activities) -> [Activity] { a.visible.filter { ![.media, .approval].contains($0.kind) } }

    private var modules: some View {
        let items = Self.items(hub, activities)
        return VStack(spacing: 0) {
            // Nebeneinander nur seitlich blättern. Hoch und runter geht es dann nur, solange eine Frage der KI offen ist: Lange Befehle muss man ganz lesen können.
            ScrollView(!layout.notchHorizontal ? .vertical : agents.requests.isEmpty ? .horizontal : [.horizontal, .vertical]) {
                measured(VStack(alignment: .leading, spacing: NotchPlan.gap) {
                    // Feste Breite: Beim seitlichen Blättern gäbe es sonst keine Grenze, und „Erlauben“ läge außerhalb.
                    ForEach(agents.requests) { RequestCard(m: agents, r: $0) }
                    .frame(width: min(m.openWidth - NotchPlan.padding * 2, NotchPlan.widths.upperBound), alignment: .leading)
                    if layout.notchHorizontal {
                        HStack(alignment: .top, spacing: NotchPlan.gap) {
                            ForEach(items, id: \.self) { n in NotchTile(n: n, hub: hub, layout: layout, activities: Self.running(activities)) }
                        }
                    } else {
                        ForEach(NotchPlan.rows(items, small: layout.isSmall), id: \.self) { row in
                            HStack(alignment: .top, spacing: NotchPlan.gap) { ForEach(row, id: \.self) { module($0).environment(\.narrow, row.count > 1).frame(maxWidth: .infinity, alignment: .topLeading) } }
                        }
                    }
                }
                .padding(.horizontal, NotchPlan.padding).padding(.top, NotchPlan.padding).padding(.bottom, 4)
                .frame(minWidth: m.openWidth, alignment: .topLeading), \.openContent)
            }
            .scrollBounceBehavior(.basedOnSize, axes: [.horizontal, .vertical])
            .scrollIndicators(.automatic)
            .frame(height: max(0, min(m.openContent, m.maxHeight - NotchModel.footer)))
            // Eigene Zeile, sonst läge sie beim Blättern über dem Inhalt.
            HStack {
                Button(L("Customize", "Anpassen")) { hub.settings(.notch) }.buttonStyle(.borderless)
                Spacer()
                Button { hub.settings(nil) } label: { Image(systemName: "gearshape") }.buttonStyle(.borderless).accessibilityLabel(L("Settings", "Einstellungen"))
            }
            .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16).frame(height: NotchModel.footer)
        }
    }
    @ViewBuilder private func module(_ n: NotchModule) -> some View {
        switch n {
        case .media: NotchMedia(m: hub.media)
        case .activities:
            let list = Self.running(activities)
            if !list.isEmpty { VStack(alignment: .leading, spacing: 9) { ForEach(list) { ActivityRow(a: $0) } }.frame(maxWidth: .infinity, alignment: .leading).card() }
        case .calendar: AgendaView(m: hub.agenda, layout: hub.layout).card()
        case .terminal: TerminalView(m: hub.terminal).card()
        case .ai: titled(n) { AgentsView(m: agents, requests: false, settings: { hub.settings(.ai) }) }
        case .keepAwake: KeepAwakeView(m: hub.awake, layout: layout, flat: true).card()
        case .files: DropView(m: hub.converter, open: hub.openConverter).card()
        case .clipboard: titled(n) { ClipsView(m: hub.clips, rows: 4) }
        case .mixer: titled(n) { MixerView(m: hub.mixer) }
        case .stats: GaugeGrid(r: hub.readings, config: hub.metrics)
        case .timers: titled(n) { TimersView(m: hub.timers) }
        case .tools: ToolsView(hub: hub).card()
        }
    }
    private func titled<V: View>(_ n: NotchModule, @ViewBuilder _ content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 8) { Label(n.title, systemImage: n.symbol).font(.callout.weight(.medium)); content() }.frame(maxWidth: .infinity, alignment: .leading).card()
    }
}

/// Ohne Musik bleibt der Platz frei.
private struct NotchMedia: View {
    @ObservedObject var m: NowPlaying
    var body: some View { if m.song != nil { VStack(alignment: .leading) { MediaView(m: m) }.frame(maxWidth: .infinity, alignment: .leading).card() } }
}

struct Ring: View {
    let share: Double, color: Color
    var body: some View {
        ZStack { Circle().stroke(color.opacity(0.25), lineWidth: 2.5); Circle().trim(from: 0, to: min(1, max(0.02, share))).stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90)) }
    }
}
struct ActivityRow: View {
    let a: Activity
    var body: some View {
        HStack(spacing: 10) {
            if let icon = a.icon { Image(nsImage: icon).resizable().scaledToFit().frame(width: 28, height: 28) }
            // Auf einer eigenen Fläche, sonst verschwindet z. B. Rot auf einem roten Verlauf.
            else {
                Image(systemName: a.symbol).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 28, height: 28)
                    .background(Color(nsColor: a.tint == .white ? .systemGray : a.tint).gradient, in: RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(a.title).font(.callout.weight(.semibold)).lineLimit(1)
                if !a.detail.isEmpty { Text(a.detail).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                if let p = a.progress { Meter(share: p, color: a.tint == .white ? .accentColor : Color(nsColor: a.tint)) }
            }
            Spacer(minLength: 0)
            if let end = a.countdown { TimelineView(.periodic(from: .now, by: 1)) { c in Text(KeepAwakePlan.left(end.timeIntervalSince(c.date))).font(.callout).monospacedDigit() } }
            else if !a.value.isEmpty { Text(a.value).font(.callout).monospacedDigit() }
            if let open = a.open {
                Button(L("Open", "Öffnen"), action: open).controlSize(.small)
            }
        }
    }
}

/// Die Notch auf einem Bildschirm. Zugeklappt ist das Fenster genau so groß wie das, was man sieht, damit daneben alles anklickbar bleibt.
@MainActor
private final class NotchWindow {
    let model = NotchModel()
    let panel = FloatingPanel(width: 200, height: 32)
    private let hub: Hub, activities: Activities, host: Host
    /// Mitte und Oberkante auf dem Bildschirm.
    private var anchor = NSPoint.zero, room: CGFloat = 1400
    private var leaving: Task<Void, Never>?, entering: Task<Void, Never>?, peeking: Task<Void, Never>?, settling: Task<Void, Never>?
    private var outside: Any?, pointer: Timer?
    private var inside = false
    /// Blättern: ob die laufende Bewegung seitlich geht, was sie bewegt und wohin das Mausrad unterwegs ist.
    fileprivate var sideways: Bool?, row: NSScrollView?, goal: CGFloat?, turned: TimeInterval = 0
    private var across = false, held: [NSEvent] = []
    private var watch: [Any] = []
    var onPhase: () -> Void = {}

    private final class Host: NSHostingView<NotchView> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }
    /// Das Fenster ist nur ein Ausschnitt: Der Inhalt darunter bleibt immer gleich groß und gleich zentriert.
    /// Sonst bewegte SwiftUI auch den Sprung der Fenstergröße mit, und die Notch rutschte beim Aufklappen zur Seite.
    private final class Viewport: NSView {
        var hover: () -> Void = {}
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.filter { $0.owner === self && $0.userInfo?["notch"] != nil }.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: ["notch": true]))
        }
        override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); hover() }
        override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); hover() }
    }

    init(hub: Hub, activities: Activities) {
        self.hub = hub; self.activities = activities
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.becomesKeyOnlyIfNeeded = true
        panel.keyable = true
        panel.hasShadow = false
        host = Host(rootView: NotchView(hub: hub, model: model, activities: activities))
        host.sizingOptions = []
        host.autoresizingMask = []
        let view = Viewport(frame: panel.frame)
        view.addSubview(host)
        view.hover = { [weak self] in self?.look() }
        panel.contentView = view
        panel.onScroll = { [weak self] in self?.turn($0) ?? false }
        model.tap = { [weak self] in
            guard let self else { return }
            if model.phase == .peek, let p = model.peek, let run = p.open { run(); close() } else if model.phase != .open { open() }
        }
        model.openForDrop = { [weak self] in self?.open() }
        // Mit jeder Aktivität ändert sich die Breite, mit jedem Baustein die Höhe.
        watch.append(activities.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.update() } })
        watch.append(model.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.update() } })
        watch.append(hub.media.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.update() } })
    }

    func attach(_ look: NotchModel.Look, _ notch: NSSize, anchor: NSPoint, room: NSSize) {
        if model.look != look { model.look = look }
        if model.notch != notch { model.notch = notch }
        // Nebeneinander bestimmen die Kacheln die Höhe. Platz nach oben brauchen dann nur noch Fragen der KI.
        let height = min(hub.layout.notchHorizontal ? 560 : hub.layout.notchHeight, room.height - 120)
        if model.maxHeight != height { model.maxHeight = height }
        self.room = room.width
        panel.appearance = hub.style.at(.notch).appearance
        if self.anchor != anchor { self.anchor = anchor; model.size = wanted; show(frame(model.size)) }
        update()
        panel.orderFrontRegardless()
    }
    func remove() { close(); settling?.cancel(); panel.orderOut(nil) }

    private var wanted: NSSize { model.wanted(busy: !activities.visible.isEmpty) }
    private func frame(_ size: NSSize, margin: CGFloat = 0) -> NSRect {
        let w = size.width + margin * 2, h = size.height + model.gap + margin
        return NSRect(x: (anchor.x - w / 2).rounded(), y: anchor.y - h, width: w, height: h)
    }
    /// So groß kann sie höchstens werden.
    private var canvas: NSRect {
        let l = hub.layout
        return frame(NSSize(width: max(min(l.notchHorizontal ? l.notchWide : l.notchWidth, room - 40), model.peekWidth), height: model.notch.height + model.maxHeight), margin: 40)
    }
    private func show(_ rect: NSRect) {
        let full = canvas.size
        if panel.frame != rect { panel.setFrame(rect, display: false) }
        let place = NSRect(x: (rect.width - full.width) / 2, y: rect.height - full.height, width: full.width, height: full.height)
        if host.frame != place { host.frame = place }
        panel.displayIfNeeded()
    }
    /// Was gerade sichtbar ist, mit etwas Rand gegen Zittern.
    private var zone: NSRect { frame(model.size).insetBy(dx: -2, dy: -2).union(NSRect(x: anchor.x, y: anchor.y, width: 1, height: 4)) }

    private static var spring: Animation { NotchModel.calm ? .smooth(duration: 0.45) : .spring(response: 0.5, dampingFraction: 0.8) }
    private static var back: Animation { NotchModel.calm ? .smooth(duration: 0.38) : .spring(response: 0.42, dampingFraction: 0.92) }

    /// Erst Platz schaffen, dann bewegen, und am Ende das Fenster wieder passend machen. Alles drei sieht man nicht, man sieht nur die Form wachsen.
    private func update(_ change: (() -> Void)? = nil) {
        let layout = hub.layout
        let width = layout.notchHorizontal ? NotchPlan.width(NotchView.items(hub, activities).map(layout.tileWidth), limit: min(layout.notchWide, room - 40)) : min(layout.notchWidth, room - 40)
        let was = model.phase
        if change == nil {
            guard model.openWidth != width || model.size != wanted else { return }
        }
        show(canvas)
        withAnimation(change != nil && was != .closed ? Self.back : Self.spring) {
            change?()
            if model.openWidth != width { model.openWidth = width }
            let size = wanted
            if model.size != size { model.size = size }
        }
        settling?.cancel()
        settling = Task {
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            show(frame(model.size, margin: model.phase == .closed ? 0 : 14))
        }
        if model.phase != was { phaseChanged() }
    }
    private func phaseChanged() {
        pointer?.invalidate(); pointer = nil
        // Per Klick zugeklappt: Steht der Zeiger jetzt daneben, zählt das als verlassen, sonst reagierte sie beim nächsten Mal nicht.
        if model.phase == .closed { inside = zone.contains(Self.mouse) }
        if model.phase != .closed {
            // Das Fenster ist jetzt größer als die Form. Deshalb nachsehen, ob der Zeiger wirklich auf ihr ist.
            let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
            RunLoop.main.add(t, forMode: .common)
            pointer = t
        }
        if model.phase == .open {
            // Per Klick geöffnet, ohne dass der Zeiger sie danach verlässt: Ein Klick daneben schließt.
            outside = outside ?? NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in MainActor.assumeIsolated { self?.close() } }
        } else if let outside { NSEvent.removeMonitor(outside); self.outside = nil }
        onPhase()
    }

    private static var mouse: NSPoint {
        #if TESTLAUF
        if let fake { return fake }
        #endif
        return NSEvent.mouseLocation
    }
    #if TESTLAUF
    /// Zeiger nachahmen, ohne die Maus wegzunehmen.
    static var fake: NSPoint?
    func point(_ p: NSPoint) { Self.fake = p; look() }
    #endif
    private func look() {
        let now = zone.contains(Self.mouse)
        guard now != inside else { return }
        inside = now
        entering?.cancel(); leaving?.cancel()
        if now {
            guard hub.layout.notchHover, model.phase == .closed || model.phase == .peek && ![.approval, .notification].contains(model.peek?.kind) else { return }
            // Nicht schon beim Vorbeifahren zur Menüleiste.
            entering = Task { try? await Task.sleep(for: .milliseconds(160)); if !Task.isCancelled, zone.contains(Self.mouse) { open() } }
        } else if model.phase != .closed {
            leaving = Task {
                try? await Task.sleep(for: .milliseconds(350))
                // Wer gerade im Terminal tippt oder auf eine Ausgabe wartet, behält die Notch länger.
                while !Task.isCancelled, model.phase == .open, hub.terminal.holds { try? await Task.sleep(for: .milliseconds(300)) }
                guard !Task.isCancelled, !zone.contains(Self.mouse) else { return }
                if model.phase == .open || model.peek.map({ $0.until.map { $0 <= Date() } ?? false }) == true { close() }
            }
        }
    }
    /// Nebeneinander blättern Mausrad und Trackpad immer seitlich, egal ob man hoch und runter oder nach links und rechts wischt.
    /// Liegt unter dem Zeiger eine Liste, die sich in die Richtung noch bewegen lässt, gehört es ihr. Die Wahl gilt, bis man absetzt.
    private func turn(_ e: NSEvent) -> Bool {
        guard hub.layout.notchHorizontal, model.phase == .open else { return false }
        let wheel = e.phase.isEmpty && e.momentumPhase.isEmpty
        if e.phase.contains(.began) || e.phase.contains(.mayBegin) || wheel && e.timestamp - turned > 0.4 { sideways = nil; held = [] }
        turned = e.timestamp
        let dx = e.scrollingDeltaX, dy = e.scrollingDeltaY
        if sideways == nil, dx != 0 || dy != 0 {
            let spot = host.convert(panel.convertPoint(fromScreen: Self.mouse), from: nil)
            let all = Self.scrollers(host)
            let wide = all.first { ($0.documentView?.frame.width ?? 0) > $0.contentView.bounds.width + 1 }
            let list = all.contains { v in
                guard v.convert(v.bounds, to: host).contains(spot), let doc = v.documentView else { return false }
                let seen = v.contentView.bounds
                return dy < 0 ? seen.maxY < doc.frame.height - 1 : seen.minY > 1
            }
            across = abs(dx) > abs(dy)
            sideways = wide != nil && (across || !list)
            row = wide; goal = nil
            // Der Anfang der Bewegung hatte noch keine Richtung. Ohne ihn bliebe die Liste stehen.
            if sideways == false { held.forEach(panel.pass) }
            held = []
        }
        guard sideways == true, let row, let doc = row.documentView else {
            if sideways == nil { held.append(e) }
            return sideways == nil
        }
        // Schräg gewischt: bei der Richtung bleiben, bis die andere deutlich stärker ist, sonst zittert es.
        if across ? abs(dy) > abs(dx) * 2 : abs(dx) > abs(dy) * 2 { across.toggle() }
        let d = across ? dx : dy
        let clip = row.contentView, end = max(0, doc.frame.width - clip.bounds.width)
        // Ein Mausrad zählt Zeilen, Trackpad und Magic Mouse zählen Punkte.
        let step = e.hasPreciseScrollingDeltas ? d : d * 40
        let x = min(end, max(0, (goal ?? clip.bounds.minX) - step)), to = NSPoint(x: x, y: clip.bounds.minY)
        if e.hasPreciseScrollingDeltas { clip.setBoundsOrigin(to) } else {
            goal = x
            NSAnimationContext.runAnimationGroup { $0.duration = 0.16; $0.timingFunction = CAMediaTimingFunction(name: .easeOut); clip.animator().setBoundsOrigin(to) }
        }
        row.reflectScrolledClipView(clip)
        return true
    }
    private static func scrollers(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(scrollers) }
    #if TESTLAUF
    /// Blättern an einer Stelle der offenen Notch nachahmen, ohne die Maus wegzunehmen.
    func roll(_ unit: CGScrollEventUnit, _ dy: Int32, at x: CGFloat, _ phase: Int64 = 0, dx: Int32 = 0) -> CGFloat {
        Self.fake = NSPoint(x: zone.minX + x, y: zone.minY + 90)
        let c = CGEvent(scrollWheelEvent2Source: nil, units: unit, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)!
        c.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        c.timestamp = UInt64(ProcessInfo.processInfo.systemUptime * 1e9)
        if let e = NSEvent(cgEvent: c) { panel.sendEvent(e) }
        return row?.contentView.bounds.minX ?? -1
    }
    func longList() -> (CGFloat, NSScrollView)? {
        guard let row, let list = Self.scrollers(host).first(where: { $0 !== row && ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 1 }), let doc = row.documentView else { return nil }
        let x = list.convert(list.bounds, to: doc).midX, start = min(max(0, x - 300), doc.frame.width - row.contentView.bounds.width)
        row.contentView.setBoundsOrigin(NSPoint(x: start, y: 0)); row.reflectScrolledClipView(row.contentView)
        return (x - start, list)
    }
    var at: CGFloat { row?.contentView.bounds.minX ?? -1 }
    #endif

    func open() {
        guard model.phase != .open else { return }
        peeking?.cancel()
        hub.agents.refreshUsage()
        update { [model] in model.peek = nil; model.phase = .open }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
    }
    func close() {
        peeking?.cancel()
        guard model.phase != .closed else { return }
        hub.terminal.rest()
        update { [model] in model.phase = .closed; model.peek = nil }
        if panel.isKeyWindow { panel.resignKey() }
    }
    /// Freigaben bleiben stehen, bis man etwas tut. Mitteilungen bleiben so lange bei macOS.
    static func sticky(_ a: Activity?) -> Bool { a?.kind == .approval }
    var canPeek: Bool { panel.isVisible && model.phase != .open && !Self.sticky(model.peek) }
    func peek(_ a: Activity) {
        guard canPeek || a.kind == .approval && panel.isVisible && model.phase != .open else { return }
        update { [model] in model.peek = a; model.phase = .peek }
        peeking?.cancel()
        guard !Self.sticky(a) else { return }
        peeking = Task {
            try? await Task.sleep(for: .seconds(max(2, a.until?.timeIntervalSinceNow ?? hub.layout.notchSeconds)))
            while !Task.isCancelled, inside { try? await Task.sleep(for: .milliseconds(300)) }
            if !Task.isCancelled, model.phase == .peek { close() }
        }
    }
    /// Erledigt: nächste wartende Meldung zeigen oder zuklappen.
    func settle() {
        guard let p = model.peek, Self.sticky(p) else { return }
        let waiting = activities.visible.filter(Self.sticky)
        if waiting.contains(where: { $0.id == p.id }) { return }
        if let next = waiting.first { model.peek = nil; peek(next) } else { close() }
    }
}

/// Alle Notches: an der echten und, je nach Einstellung, auf den übrigen Bildschirmen.
@MainActor
final class Notch: NSObject {
    private let hub: Hub
    let activities: Activities
    let notices = Notices()
    private var windows: [String: NotchWindow] = [:]
    private var watch: Any?
    var paused = false { didSet { if paused != oldValue { apply() } } }
    /// Aufgeklappt braucht sie frische Messwerte.
    var onOpen: (Bool) -> Void = { _ in }

    init(hub: Hub, engine: LocalEngine) {
        self.hub = hub
        activities = Activities(hub: hub, engine: engine)
        super.init()
        activities.onPeek = { [weak self] a in self?.windows.values.forEach { $0.peek(a) } }
        notices.canShow = { [weak self] in self?.windows.values.contains(where: \.canPeek) == true }
        // Hinweise, die man wegklicken muss, bleiben, bis sie in macOS erledigt sind.
        notices.onNotice = { [weak self] n in
            self?.activities.put(Activity(id: n.id, kind: .notification, title: n.title, detail: n.body, symbol: "bell.badge.fill", tint: .systemRed, open: { Notices.open(n) }), peek: true, stays: n.stays)
        }
        notices.onGone = { [weak self] in self?.activities.remove($0) }
        watch = activities.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.windows.values.forEach { $0.settle() } } }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }
    @objc private func screensChanged() { apply() }

    private struct Place { let key: String, screen: NSScreen, look: NotchModel.Look; var shift: CGFloat = 0 }
    private var places: [Place] {
        let other: NotchModel.Look? = hub.layout.notchElsewhere == .off ? nil : hub.layout.notchElsewhere == .island ? .island : .notch
        var list = NSScreen.screens.compactMap { s -> Place? in
            let key = "\((s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0)"
            if s.safeAreaInsets.top > 0 { return Place(key: key, screen: s, look: .real) }
            return other.map { Place(key: key, screen: s, look: $0) }
        }
        #if TESTLAUF
        // Ohne externen Bildschirm ausprobieren: dieselbe Ansicht neben der echten Notch.
        if UserDefaults.standard.bool(forKey: "notchProbe"), let other, let s = NSScreen.screens.first { list.append(Place(key: "probe", screen: s, look: other, shift: -500)) }
        #endif
        return list
    }

    /// Nach jeder Änderung der Einstellungen.
    func apply() {
        let places = hub.layout.notchOn && !paused ? places : []
        for (key, w) in windows where !places.contains(where: { $0.key == key }) { w.remove(); windows[key] = nil }
        guard !places.isEmpty else {
            activities.stop(); notices.stop(); hub.media.stop()
            return
        }
        for p in places {
            let w = windows[p.key] ?? {
                let w = NotchWindow(hub: hub, activities: activities)
                w.onPhase = { [weak self] in self.map { $0.onOpen($0.isOpen) } }
                windows[p.key] = w
                return w
            }()
            let s = p.screen, bar = s.frame.maxY - s.visibleFrame.maxY, height = bar > 20 && bar < 50 ? bar : 26
            let size: NSSize
            switch p.look {
            case .real: size = NSSize(width: s.auxiliaryTopLeftArea.flatMap { l in s.auxiliaryTopRightArea.map { $0.minX - l.maxX } } ?? 180, height: s.safeAreaInsets.top)
            case .notch: size = NSSize(width: 180, height: height)
            case .island: size = NSSize(width: 120, height: max(20, height - 8))
            }
            w.attach(p.look, size, anchor: NSPoint(x: s.frame.midX + p.shift, y: s.frame.maxY), room: s.frame.size)
        }
        activities.start()
        if hub.layout.notch.isVisible(NotchModule.media) || hub.layout.activities.isVisible(ActivityKind.media) { hub.media.start() } else { hub.media.stop() }
        // Sind Mitteilungen in der Notch ausgeblendet, darf ihr Banner nicht verschwinden.
        if hub.layout.takeNotifications, hub.layout.activities.isVisible(ActivityKind.notification) { notices.start() } else { notices.stop() }
    }
    func refreshLanguage() { windows.values.forEach { $0.model.opened += 1 } }

    /// Die an der echten Notch, sonst irgendeine.
    private var main: NotchWindow? { windows.values.first { $0.model.look == .real } ?? windows.values.first }
    #if TESTLAUF
    func rollTest(_ wait: (Double) async -> Void) async {
        guard let w = main else { return }
        open(); await wait(1.2)
        for x in stride(from: CGFloat(40), to: 900, by: 120) {
            await wait(0.5); let a = w.at; _ = w.roll(.line, -2, at: x); await wait(0.4); let b = w.at; _ = w.roll(.line, 2, at: x); await wait(0.9)
            print("Rad bei \(Int(x)): runter \(a) → \(b), hoch → \(w.at), Liste \(w.sideways == false)")
        }
        _ = w.roll(.pixel, -5, at: 300, 1); for _ in 0..<10 { _ = w.roll(.pixel, -20, at: 300, 2) }; print("Trackpad", w.at); _ = w.roll(.pixel, 0, at: 300, 4)
        _ = w.roll(.pixel, -5, at: 300, 1); _ = w.roll(.pixel, -9000, at: 300, 2); print("Ende", w.at); _ = w.roll(.pixel, 9900, at: 300, 2); print("Anfang", w.at)
        // Seitlich wischen, mit einem Anfang ohne Richtung wie am echten Trackpad. Danach ohne Absetzen nach unten.
        _ = w.roll(.pixel, 0, at: 300, 128); _ = w.roll(.pixel, 0, at: 300, 1); for _ in 0..<10 { _ = w.roll(.pixel, -3, at: 300, 2, dx: -20) }; print("seitlich gewischt", w.at)
        for _ in 0..<5 { _ = w.roll(.pixel, -20, at: 300, 2) }; print("dann runter", w.at); _ = w.roll(.pixel, 0, at: 300, 4)
        _ = w.roll(.pixel, 0, at: 300, 1); for _ in 0..<10 { _ = w.roll(.pixel, 0, at: 300, 2, dx: 20) }; print("zurück", w.at); _ = w.roll(.pixel, 0, at: 300, 4)
        // Zu einer überlangen Liste hin und dort mit dem Rad drehen: Erst die Liste, am Ende nach einer Pause seitlich.
        if let (x, list) = w.longList() {
            for n in 1...5 { await wait(0.6); _ = w.roll(.line, -2, at: x); await wait(0.5); print("Liste", n, "Liste bei", list.contentView.bounds.minY, "seitlich", w.at, "gehört der Liste", w.sideways == false) }
            await wait(0.6); let a = w.at; _ = w.roll(.pixel, 0, at: x, 1); _ = w.roll(.pixel, 0, at: x, 2, dx: -50); print("über der Liste seitlich", w.at - a)
        } else { print("keine überlange Liste") }
        NotchWindow.fake = nil
    }
    #endif
    var isOpen: Bool { windows.values.contains { $0.model.phase == .open } }
    func open() { main?.open() }
    func close() { windows.values.forEach { $0.close() } }
    /// Neue Rückfrage einer KI: bleibt aufgeklappt, bis sie beantwortet ist.
    func requestsChanged() {
        activities.refresh()
        guard let a = activities.visible.first(where: { $0.kind == .approval }) else { return windows.values.forEach { $0.settle() } }
        for w in windows.values where w.model.peek?.kind != .approval { w.peek(a) }
    }
    func stop() { hub.media.stop(); notices.stop(); activities.stop(); windows.values.forEach { $0.remove() } }
    #if TESTLAUF
    var view: NSView? { main?.panel.contentView }
    var phase: NotchModel.Phase { main?.model.phase ?? .closed }
    func view(_ key: String) -> NSView? { windows[key]?.panel.contentView }
    func open(_ key: String) { windows[key]?.open() }
    func point(_ p: NSPoint) { main?.point(p) }
    #endif
}

struct NotchSettings: View {
    let hub: Hub
    @ObservedObject var layout: Layout
    @Binding var style: PanelStyle
    let accessibility: Bool
    init(hub: Hub, style: Binding<PanelStyle>, accessibility: Bool) { self.hub = hub; layout = hub.layout; _style = style; self.accessibility = accessibility }

    var body: some View {
        Section {
            Toggle(L("Show the Dynamic Notch", "Dynamic Notch zeigen"), isOn: $layout.notchOn)
            Group {
                Toggle(L("Open when the pointer is over it", "Öffnen, wenn der Zeiger darüber ist"), isOn: $layout.notchHover)
                Picker(L("On screens without a notch", "Auf Bildschirmen ohne Notch"), selection: $layout.notchElsewhere) { ForEach(NotchElsewhere.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                LabeledContent(L("Messages stay for", "Meldungen bleiben")) { HStack { Slider(value: $layout.notchSeconds, in: 2...12, step: 1).frame(width: 160).labelsHidden(); Text("\(Int(layout.notchSeconds)) s").monospacedDigit() } }
            }
            .disabled(!layout.notchOn)
        }
        if layout.notch.isVisible(NotchModule.terminal) { TerminalSettings(m: hub.terminal) }
        Section {
            Picker(L("Arrangement", "Anordnung"), selection: $layout.notchHorizontal) {
                Label(L("Stacked", "Übereinander"), systemImage: "rectangle.grid.1x2").tag(false)
                Label(L("Side by side", "Nebeneinander"), systemImage: "rectangle.split.3x1").tag(true)
            }
            .pickerStyle(.segmented)
            NotchEditor(layout: layout, style: style.at(.notch))
            LabeledContent(L("Width", "Breite")) {
                if layout.notchHorizontal { Slider(value: $layout.notchWide, in: NotchPlan.wide).frame(width: 220).labelsHidden() }
                else { Slider(value: $layout.notchWidth, in: NotchPlan.widths).frame(width: 220).labelsHidden() }
            }
            LabeledContent(layout.notchHorizontal ? L("Height", "Höhe") : L("Maximum height", "Höchste Höhe")) {
                if layout.notchHorizontal { Slider(value: $layout.notchTile, in: NotchPlan.tiles).frame(width: 220).labelsHidden() }
                else { Slider(value: $layout.notchHeight, in: NotchPlan.heights).frame(width: 220).labelsHidden() }
            }
            HStack {
                Button(L("Show It", "In der Notch ansehen"), action: hub.showNotch).disabled(!layout.notchOn)
                Spacer()
                Button(L("Reset", "Zurücksetzen"), action: layout.resetNotch)
            }
        } header: { Text(L("What the open notch shows", "Was in der offenen Notch steht")) }
        PlaceGlass(style: $style, place: .notch)
        Section(L("Notifications", "Mitteilungen")) {
            Toggle(L("Show notifications only in the notch", "Mitteilungen nur in der Notch zeigen"), isOn: $layout.takeNotifications).disabled(!layout.notchOn || !accessibility)
            if !accessibility { Text(L("Needs Accessibility: see Permissions.", "Braucht die Bedienungshilfen: siehe Berechtigungen.")).font(.caption).foregroundStyle(.orange) }
            Text(L("macOS offers no official way for this. MacKnife reads the banner through Accessibility, moves it off the screen and shows it in the notch. It can flash up for a moment, and it stays in Notification Center. Banners MacKnife cannot read remain visible. The text is neither stored nor sent anywhere.",
                   "Dafür bietet macOS keinen offiziellen Weg. MacKnife liest das Banner über die Bedienungshilfen, schiebt es aus dem Bild und zeigt es in der Notch. Es kann kurz aufblitzen und bleibt in der Mitteilungszentrale. Banner, die MacKnife nicht lesen kann, bleiben sichtbar. Der Text wird weder gespeichert noch verschickt.")).small()
        }
        Section {
            ModuleEditor(list: $layout.activities, type: ActivityKind.self, title: \.title)
        } header: { Text(L("Live Activities", "Live-Aktivitäten")) } footer: {
            Text(L("The one further up wins the space next to the notch.", "Was weiter oben steht, bekommt den Platz neben der Notch.")).small()
        }
    }
}
