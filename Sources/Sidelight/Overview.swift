import AppKit
import SidelightCore
import SwiftUI

/// Das eigene Menü. Was darin steht und in welcher Reihenfolge, bestimmt der Benutzer.
struct OverviewView: View {
    @ObservedObject var hub: Hub
    @ObservedObject var model: OverviewModel
    @ObservedObject var layout: Layout
    @ObservedObject var agents: Agents
    @ObservedObject var clips: ClipStore
    @ObservedObject var mixer: Mixer
    @ObservedObject var timers: Timers
    static let width: CGFloat = 360

    init(hub: Hub, model: OverviewModel) {
        self.hub = hub; self.model = model; layout = hub.layout; agents = hub.agents; clips = hub.clips; mixer = hub.mixer; timers = hub.timers
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("MacKnife").font(.headline)
                Spacer()
                icon("slider.horizontal.3", L("Customize menu", "Menü anpassen")) { hub.settings(.menu) }
                icon("gearshape", L("Settings", "Einstellungen")) { hub.settings(nil) }
                icon("power", L("Quit", "Beenden"), hub.quit)
            }
            if let version = model.update {
                Button(L("Install Update \(version) …", "Update auf \(version) installieren …"), action: model.checkUpdate).prominent()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    // Eine offene Frage steht immer oben, auch wenn der Baustein ausgeblendet oder zu ist.
                    ForEach(agents.requests) { RequestCard(m: agents, r: $0) }
                    ForEach(layout.menu.visible(MenuModule.self), id: \.self) { module($0) }
                }
                .background(GeometryReader { g in Color.clear.onChange(of: g.size.height, initial: true) { model.content = g.size.height } })
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(model.content, model.room))
        }
        .padding(14)
        .frame(width: Self.width)
        .background(hub.style.at(.menu).has(.menu) ? hub.style.at(.menu).wash : .clear)
        .background(Color(nsColor: .windowBackgroundColor).opacity(hub.style.at(.menu).has(.menu) ? hub.style.at(.menu).matteCover : 1))
        .id(model.opened)
        .glassRoot(hub.style.at(.menu))
    }

    @ViewBuilder private func module(_ m: MenuModule) -> some View {
        switch m {
        case .stats: GaugeGrid(r: hub.readings, config: hub.metrics)
        case .details: fold(m, hub.readings.battery.map { L("Battery", "Akku") + " " + Show.percent($0.level) } ?? "") { DetailRows(r: hub.readings) }
        case .speed: SpeedView(speed: hub.speed).card()
        case .keepAwake: KeepAwakeView(m: hub.awake, layout: layout).card()
        case .ai: fold(m, agents.usage.first { !$0.limits.isEmpty }.flatMap { u in u.limits.first.map { "\($0.name): \(Show.percent($0.used))" } } ?? "") {
            AgentsView(m: agents, requests: false, settings: { hub.settings(.ai) })
        }
        case .clipboard: fold(m, clips.on ? "\(clips.history.clips.count)" : L("off", "aus")) { ClipsView(m: clips) }
        case .mixer: fold(m, mixer.volumes.isEmpty ? "" : L("\(mixer.volumes.count) changed", "\(mixer.volumes.count) geändert")) { MixerView(m: mixer) }
        case .converter: fold(m, "") { DropView(m: hub.converter, open: hub.openConverter, drops: false) }
        case .timers: fold(m, timers.entries.isEmpty ? "" : "\(timers.entries.count)") { TimersView(m: timers) }
        case .tools: ToolsView(hub: hub).card()
        }
    }
    private func fold<V: View>(_ m: MenuModule, _ summary: String, @ViewBuilder _ content: @escaping () -> V) -> some View {
        Foldable(layout: layout, key: m.rawValue, title: m.title, symbol: m.symbol, summary: summary, content: content)
    }
    private func icon(_ symbol: String, _ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: symbol) }.buttonStyle(.borderless).help(title).accessibilityLabel(title)
    }
}

@MainActor
final class OverviewModel: ObservableObject {
    @Published var update: String?
    var checkUpdate: () -> Void = {}
    /// Bei jedem Öffnen erhöht, damit ein Wechsel der Sprache ankommt.
    @Published var opened = 0
    /// Höhe der Bausteine und wie viel davon auf den Bildschirm passt.
    @Published var content: CGFloat = 400 { didSet { if abs(content - oldValue) > 0.5 { onResize() } } }
    @Published var room: CGFloat = 700
    var onResize: () -> Void = {}
}

/// Fenster der Übersicht, direkt unter dem angeklickten Eintrag. Schließt beim Klick daneben und mit Esc.
@MainActor
final class Overview: NSObject, NSWindowDelegate {
    let hub: Hub
    let model = OverviewModel()
    init(hub: Hub) {
        self.hub = hub
        super.init()
        // Nach dem laufenden Zeichnen, sonst ändert sich die Größe mitten darin.
        model.onResize = { [weak self] in DispatchQueue.main.async { self?.layout() } }
    }
    var onToggle: (Bool) -> Void = { _ in }
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { close() }
    }
    private lazy var host = NSHostingView(rootView: OverviewView(hub: hub, model: model))
    private lazy var panel: Panel = {
        let p = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.delegate = self
        glass.contentView = host
        p.contentView = glass
        return p
    }()
    private let glass = NSGlassEffectView()
    /// Bei jedem Öffnen und bei jeder Änderung in den Einstellungen.
    func restyle() {
        glass.cornerRadius = hub.style.at(.menu).menuRadius
        glass.style = hub.style.at(.menu).clearGlass ? .clear : .regular
    }
    private var closed = Date.distantPast
    private var top = NSPoint.zero

    func toggle(below button: NSStatusBarButton) {
        // Der Klick auf den Eintrag schließt das Fenster schon selbst; nicht gleich wieder öffnen.
        if panel.isVisible { return close() }
        guard Date().timeIntervalSince(closed) > 0.25, let window = button.window else { return }
        model.opened += 1
        hub.agents.refreshUsage()
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        top = NSPoint(x: frame.midX, y: frame.minY - 6)
        // Platz für Kopfzeile, Update-Knopf und offene Fragen freihalten.
        model.room = max(200, top.y - (window.screen?.visibleFrame.minY ?? 0) - 90)
        restyle()
        layout()
        panel.makeKeyAndOrderFront(nil)
        onToggle(true)
    }
    #if TESTLAUF
    func show(at p: NSPoint) { model.opened += 1; top = p; model.room = 700; restyle(); layout(); panel.orderFrontRegardless() }
    #endif
    /// Neue Werte können Zeilen hinzufügen. Die Oberkante bleibt stehen.
    func layout() {
        guard panel.isVisible || model.opened > 0 else { return }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let screen = NSScreen.screens.first { $0.frame.contains(top) }?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        let x = min(max(top.x - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
        let frame = NSRect(x: x, y: top.y - size.height, width: size.width, height: size.height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }
    var isOpen: Bool { panel.isVisible }
    func close() { panel.close() }
    func windowDidResignKey(_ notification: Notification) { close() }
    func windowWillClose(_ notification: Notification) {
        closed = Date()
        hub.speed.cancel()
        onToggle(false)
    }
}
