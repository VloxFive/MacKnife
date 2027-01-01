import AppKit
import SidelightCore
import Combine
import SwiftUI

@MainActor
final class NotchModel: ObservableObject {
    enum Phase { case closed, peek, open }
    @Published var phase = Phase.closed
    @Published var peek: Activity?
    /// Größe der echten Notch oder der kleinen Insel auf anderen Bildschirmen.
    @Published var notch = NSSize(width: 185, height: 32)
    @Published var real = true
    @Published var content: CGFloat = 200
    @Published var targeted = false
    @Published var opened = 0
    var tap: () -> Void = {}, openForDrop: () -> Void = {}
}

/// Form der Notch: oben gerade, unten rund.
private func notchShape(_ radius: CGFloat) -> UnevenRoundedRectangle {
    UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: radius, bottomTrailingRadius: radius, topTrailingRadius: 0)
}

struct NotchView: View {
    @ObservedObject var hub: Hub
    @ObservedObject var m: NotchModel
    @ObservedObject var layout: Layout
    @ObservedObject var activities: Activities
    @ObservedObject var agents: Agents
    static let wing: CGFloat = 58, maxHeight: CGFloat = 440

    init(hub: Hub, model: NotchModel, activities: Activities) { self.hub = hub; m = model; layout = hub.layout; self.activities = activities; agents = hub.agents }

    var body: some View {
        let first = activities.visible.first
        VStack(spacing: 0) {
            strip(first).frame(height: m.notch.height).environment(\.colorScheme, .dark)
            if m.phase == .open { modules }
            else if m.phase == .peek { Group { if let r = agents.requests.first, m.peek?.kind == .approval {
                // Lange Fragen lassen sich blättern, sonst läge „Senden“ außerhalb.
                ScrollView { measured(RequestCard(m: agents, r: r).padding(12)) }.scrollBounceBehavior(.basedOnSize).frame(height: min(m.content, Self.maxHeight))
            } else if let p = m.peek { measured(peek(p)) } } }
        }
        .frame(width: width(first))
        .background(background)
        .clipShape(notchShape(radius))
        .contentShape(Rectangle())
        .onTapGesture { m.tap() }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(duration: 0.3, bounce: 0.12), value: m.phase)
        .animation(.spring(duration: 0.3, bounce: 0.12), value: first?.id)
        .onChange(of: m.targeted) { if m.targeted { m.openForDrop() } }
        .acceptsFiles($m.targeted) { hub.converter.add($0); hub.openConverter() }
        .id(m.opened)
    }
    private func measured(_ v: some View) -> some View {
        v.background(GeometryReader { g in Color.clear.onChange(of: g.size.height, initial: true) { m.content = g.size.height } })
    }
    private var radius: CGFloat { m.phase == .closed ? min(10, m.notch.height / 2) : hub.style.kind == .classic ? 12 : 24 }
    func width(_ first: Activity?) -> CGFloat {
        switch m.phase {
        case .open: return layout.notchWidth
        case .peek: return max(m.notch.width + Self.wing * 2, 360)
        case .closed: return first == nil ? m.notch.width : m.notch.width + Self.wing * 2
        }
    }

    /// Neben der Kamera immer schwarz, damit die Notch eins bleibt. Darunter der Stil des Suchfensters.
    @ViewBuilder private var background: some View {
        if m.phase == .closed { Color.black.opacity(m.real || !activities.visible.isEmpty ? 1 : 0.001) }
        else if let stops = hub.style.stops {
            let top = Color(nsColor: stops.top.nsColor), bottom = Color(nsColor: stops.bottom.nsColor)
            VStack(spacing: 0) {
                Color.black.frame(height: m.notch.height)
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: top, location: 0.12), .init(color: bottom, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .glassEffect(.regular, in: notchShape(radius))
        } else {
            VStack(spacing: 0) { Color.black.frame(height: m.notch.height); MatteBackground(radius: 0) }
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
                Spacer(minLength: m.real ? m.notch.width : 0)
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

    private var modules: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(agents.requests) { RequestCard(m: agents, r: $0) }
                ForEach(layout.notch.visible(NotchModule.self), id: \.self) { module($0) }
                HStack {
                    Button(L("Customize", "Anpassen")) { hub.settings(.notch) }.buttonStyle(.borderless)
                    Spacer()
                    Button { hub.settings(nil) } label: { Image(systemName: "gearshape") }.buttonStyle(.borderless).accessibilityLabel(L("Settings", "Einstellungen"))
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            .padding(14)
            .background(GeometryReader { g in Color.clear.onChange(of: g.size.height, initial: true) { m.content = g.size.height } })
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(m.content, Self.maxHeight))
    }
    @ViewBuilder private func module(_ n: NotchModule) -> some View {
        switch n {
        case .media: NotchMedia(m: hub.media)
        case .activities:
            let list = activities.visible.filter { ![.media, .approval].contains($0.kind) }
            if !list.isEmpty { VStack(alignment: .leading, spacing: 9) { ForEach(list) { ActivityRow(a: $0) } }.frame(maxWidth: .infinity, alignment: .leading).card() }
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
                Image(systemName: a.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).frame(width: 28, height: 28)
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
            if let open = a.open { Button(L("Open", "Öffnen"), action: open).controlSize(.small) }
        }
    }
}

/// Fenster an der Notch. Zugeklappt so groß wie das, was man sieht, damit daneben alles anklickbar bleibt.
@MainActor
final class Notch: NSObject {
    private let hub: Hub
    let model = NotchModel()
    let activities: Activities
    let notices = Notices()
    private let panel = FloatingPanel(width: 200, height: 32)
    private var leaving: Task<Void, Never>?, entering: Task<Void, Never>?, peeking: Task<Void, Never>?, shrinking: Task<Void, Never>?
    private var inside = false
    private var outside: Any?
    var paused = false { didSet { if paused != oldValue { apply() } } }
    /// Aufgeklappt braucht sie frische Messwerte.
    var onOpen: (Bool) -> Void = { _ in }

    private final class Host: NSHostingView<NotchView> {
        var hover: (Bool) -> Void = { _ in }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.filter { $0.owner === self && $0.userInfo?["notch"] != nil }.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: ["notch": true]))
        }
        override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); hover(true) }
        override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); hover(false) }
    }

    init(hub: Hub, engine: LocalEngine) {
        self.hub = hub
        activities = Activities(hub: hub, engine: engine)
        super.init()
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.becomesKeyOnlyIfNeeded = true
        panel.hasShadow = false
        let host = Host(rootView: NotchView(hub: hub, model: model, activities: activities))
        host.sizingOptions = []
        host.hover = { [weak self] in self?.hover($0) }
        panel.contentView = host
        model.tap = { [weak self] in guard let self else { return }; if model.phase == .peek, let p = model.peek, let run = p.open { run(); close() } else if model.phase != .open { open() } }
        activities.onPeek = { [weak self] in self?.peek($0) }
        notices.canShow = { [weak self] in self?.canPeek == true }
        // Hinweise, die man wegklicken muss, bleiben, bis sie in macOS erledigt sind.
        notices.onNotice = { [weak self] n in
            self?.activities.put(Activity(id: n.id, kind: .notification, title: n.title, detail: n.body, symbol: "bell.badge.fill", tint: .systemRed, open: { Notices.open(n) }), peek: true, stays: n.stays)
        }
        notices.onGone = { [weak self] in self?.activities.remove($0) }
        model.openForDrop = { [weak self] in self?.open() }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }
    @objc private func screensChanged() { apply() }
    private var watch: [Any] = []

    private var screen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? (hub.layout.notchAnyScreen ? NSScreen.screens.first : nil)
    }

    /// Nach jeder Änderung der Einstellungen.
    func apply() {
        guard hub.layout.notchOn, !paused, let screen else {
            activities.stop(); notices.stop(); hub.media.stop()
            close(); panel.orderOut(nil)
            return
        }
        let real = screen.safeAreaInsets.top > 0
        model.real = real
        let width = screen.auxiliaryTopLeftArea.flatMap { l in screen.auxiliaryTopRightArea.map { $0.minX - l.maxX } } ?? 180
        model.notch = real ? NSSize(width: width, height: screen.safeAreaInsets.top) : NSSize(width: 180, height: 26)
        panel.keyable = true
        panel.appearance = hub.style.appearance
        activities.start()
        if hub.layout.notch.isVisible(NotchModule.media) || hub.layout.activities.isVisible(ActivityKind.media) { hub.media.start() } else { hub.media.stop() }
        // Sind Mitteilungen in der Notch ausgeblendet, darf ihr Banner nicht verschwinden.
        if hub.layout.takeNotifications, hub.layout.activities.isVisible(ActivityKind.notification) { notices.start() } else { notices.stop() }
        if watch.isEmpty {
            // Mit jeder Aktivität ändert sich die Breite.
            watch.append(activities.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.place() } })
            watch.append(model.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.place() } })
        }
        place()
        panel.orderFrontRegardless()
    }
    func refreshLanguage() { model.opened += 1 }

    private var wanted: NSSize {
        let n = model.notch, busy = !activities.visible.isEmpty
        switch model.phase {
        case .closed: return NSSize(width: busy ? n.width + NotchView.wing * 2 : n.width, height: model.real || busy ? n.height : 5)
        case .peek: return NSSize(width: max(n.width + NotchView.wing * 2, 360), height: n.height + max(60, min(model.content, NotchView.maxHeight)))
        case .open: return NSSize(width: hub.layout.notchWidth, height: n.height + min(model.content, NotchView.maxHeight))
        }
    }
    private func place() {
        guard let screen, hub.layout.notchOn, !paused else { return }
        let size = wanted, frame = NSRect(x: (screen.frame.midX - size.width / 2).rounded(), y: screen.frame.maxY - size.height, width: size.width, height: size.height)
        guard panel.frame != frame else { return }
        shrinking?.cancel()
        // Beim Zuklappen erst die Bewegung zeigen, dann das Fenster verkleinern.
        if frame.height < panel.frame.height || frame.width < panel.frame.width {
            shrinking = Task { try? await Task.sleep(for: .milliseconds(320)); if !Task.isCancelled { panel.setFrame(frame, display: true) } }
        } else { panel.setFrame(frame, display: true) }
    }

    private func hover(_ on: Bool) {
        inside = on
        entering?.cancel(); leaving?.cancel()
        if on {
            guard hub.layout.notchHover, model.phase == .closed || model.phase == .peek && model.peek?.kind != .approval && model.peek?.kind != .notification else { return }
            // Nicht schon beim Vorbeifahren zur Menüleiste.
            entering = Task { try? await Task.sleep(for: .milliseconds(180)); if !Task.isCancelled, inside { open() } }
        } else if model.phase != .closed {
            leaving = Task {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled, !panel.frame.contains(NSEvent.mouseLocation) else { return }
                if model.phase == .open || model.peek.map({ $0.until.map { $0 <= Date() } ?? false }) == true { close() }
            }
        }
    }
    func open() {
        guard model.phase != .open else { return }
        peeking?.cancel()
        model.peek = nil
        hub.agents.refreshUsage()
        model.phase = .open
        // Per Klick geöffnet, ohne dass der Zeiger sie danach verlässt: Ein Klick daneben schließt.
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in MainActor.assumeIsolated { self?.close() } }
        onOpen(true)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
    }
    func close() {
        let was = model.phase == .open
        if let outside { NSEvent.removeMonitor(outside) }
        outside = nil
        model.phase = .closed; model.peek = nil
        if panel.isKeyWindow { panel.resignKey() }
        if was { onOpen(false) }
    }
    /// Eine offene Freigabe nicht durch etwas anderes verdecken. Mitteilungen bleiben so lange bei macOS.
    private var canPeek: Bool { panel.isVisible && model.phase != .open && model.peek?.kind != .approval }
    private func peek(_ a: Activity) {
        guard canPeek || a.kind == .approval && panel.isVisible && model.phase != .open else { return }
        model.peek = a
        model.phase = .peek
        peeking?.cancel()
        peeking = Task {
            try? await Task.sleep(for: .seconds(a.kind == .approval ? 3600 : max(2, a.until?.timeIntervalSinceNow ?? hub.layout.notchSeconds)))
            while !Task.isCancelled, inside { try? await Task.sleep(for: .milliseconds(300)) }
            if !Task.isCancelled, model.phase == .peek { close() }
        }
    }
    /// Neue Rückfrage einer KI: bleibt aufgeklappt, bis sie beantwortet ist.
    func requestsChanged() {
        activities.refresh()
        if let a = activities.visible.first(where: { $0.kind == .approval }) { if model.peek?.kind != .approval { peek(a) } }
        else if model.peek?.kind == .approval { close() }
    }
    func stop() { hub.media.stop(); notices.stop(); activities.stop(); panel.orderOut(nil) }
    #if TESTLAUF
    var view: NSView? { panel.contentView }
    #endif
}

struct NotchSettings: View {
    let hub: Hub
    @ObservedObject var layout: Layout
    let accessibility: Bool
    init(hub: Hub, accessibility: Bool) { self.hub = hub; layout = hub.layout; self.accessibility = accessibility }

    var body: some View {
        Section {
            Toggle(L("Show the Dynamic Notch", "Dynamic Notch zeigen"), isOn: $layout.notchOn)
            Group {
                Toggle(L("Open when the pointer is over it", "Öffnen, wenn der Zeiger darüber ist"), isOn: $layout.notchHover)
                Toggle(L("Also on screens without a notch", "Auch auf Bildschirmen ohne Notch"), isOn: $layout.notchAnyScreen)
                LabeledContent(L("Width", "Breite")) { Slider(value: $layout.notchWidth, in: 380...640, step: 20).frame(width: 200).labelsHidden() }
                LabeledContent(L("Messages stay for", "Meldungen bleiben")) { HStack { Slider(value: $layout.notchSeconds, in: 2...12, step: 1).frame(width: 160).labelsHidden(); Text("\(Int(layout.notchSeconds)) s").monospacedDigit() } }
            }
            .disabled(!layout.notchOn)
            Text(L("It uses the same style as the search window.", "Sie hat denselben Stil wie das Suchfenster.")).small()
        }
        Section(L("Notifications", "Mitteilungen")) {
            Toggle(L("Show notifications only in the notch", "Mitteilungen nur in der Notch zeigen"), isOn: $layout.takeNotifications).disabled(!layout.notchOn || !accessibility)
            if !accessibility { Text(L("Needs Accessibility: see Permissions.", "Braucht die Bedienungshilfen: siehe Berechtigungen.")).font(.caption).foregroundStyle(.orange) }
            Text(L("macOS offers no official way for this. MacKnife reads the banner through Accessibility, moves it off the screen and shows it in the notch. It can flash up for a moment, and it stays in Notification Center. Banners MacKnife cannot read remain visible. The text is neither stored nor sent anywhere.",
                   "Dafür bietet macOS keinen offiziellen Weg. MacKnife liest das Banner über die Bedienungshilfen, schiebt es aus dem Bild und zeigt es in der Notch. Es kann kurz aufblitzen und bleibt in der Mitteilungszentrale. Banner, die MacKnife nicht lesen kann, bleiben sichtbar. Der Text wird weder gespeichert noch verschickt.")).small()
        }
        Section {
            ModuleEditor(list: $layout.notch, type: NotchModule.self, title: \.title, symbol: \.symbol)
        } header: { Text(L("What the open notch shows", "Was in der offenen Notch steht")) }
        Section {
            ModuleEditor(list: $layout.activities, type: ActivityKind.self, title: \.title)
        } header: { Text(L("Live Activities", "Live-Aktivitäten")) } footer: {
            HStack { Text(L("The one further up wins the space next to the notch.", "Was weiter oben steht, bekommt den Platz neben der Notch.")).small(); Spacer(); Button(L("Reset", "Zurücksetzen"), action: layout.resetNotch) }
        }
    }
}
