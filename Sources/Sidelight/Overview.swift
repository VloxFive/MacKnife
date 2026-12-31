import AppKit
import SidelightCore
import SwiftUI

@MainActor
final class OverviewModel: ObservableObject {
    @Published var readings = Readings()
    @Published var config = MetricsConfig()
    @Published var update: String?
    let speed = SpeedTest()
    var command: () -> Void = {}, fakeSleep: () -> Void = {}, settings: () -> Void = {}
    var checkUpdate: () -> Void = {}, log: () -> Void = {}, quit: () -> Void = {}
    /// Bei jedem Öffnen erhöht, damit ein Wechsel der Sprache ankommt.
    @Published var opened = 0
}

/// Das eigene Menü: Überblick über alle Werte, Speedtest und die wichtigsten Befehle. Die Einstellungen sind ein eigenes Fenster.
struct OverviewView: View {
    @ObservedObject var m: OverviewModel
    @ObservedObject var speed: SpeedTest
    static let width: CGFloat = 360

    init(m: OverviewModel) { self.m = m; speed = m.speed }

    private var r: Readings { m.readings }
    private func text(_ metric: Metric) -> String { r.text(metric).joined(separator: "  ") }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Sidelight").font(.headline)
                Spacer()
                Button(action: m.settings) { Image(systemName: "gearshape") }
                    .buttonStyle(.borderless).help(L("Settings", "Einstellungen")).accessibilityLabel(L("Settings", "Einstellungen"))
            }
            if let version = m.update {
                Button(L("Install Update \(version) …", "Update auf \(version) installieren …"), action: m.checkUpdate).buttonStyle(.borderedProminent)
            }
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    gauge(.cpu, r.cpu, r.cpuTemperature.map(Show.degrees))
                    gauge(.gpu, r.gpu, r.gpuTemperature.map(Show.degrees))
                }
                GridRow {
                    gauge(.memory, r.memory, pair(r.memoryUsed, r.memoryTotal, Show.memory))
                    gauge(.disk, r.disk, r.diskFree.map { L("\(Show.size($0)) free", "\(Show.size($0)) frei") })
                }
            }
            VStack(spacing: 6) {
                if let b = r.battery { row(.battery, Show.percent(b.level) + batteryNote(b)) }
                if r.batteryTemperature != nil { row(.batteryTemperature, text(.batteryTemperature)) }
                ForEach(r.accessories, id: \.name) { a in line("battery.75percent", a.name, Show.percent(a.level)) }
                row(.power, text(.power))
                row(.fan, r.fans.isEmpty ? L("no fan", "kein Lüfter") : r.fans.map { $0 < 1 ? L("off", "steht") : Show.rpm($0) + L(" rpm", " U/min") }.joined(separator: " · "))
                row(.network, text(.network))
                row(.diskActivity, text(.diskActivity))
                row(.devices, r.devices.map { $0.isEmpty ? L("none", "keine") : $0.joined(separator: ", ") } ?? Readings.missing)
            }
            .padding(10).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
            speedTest
            Divider()
            HStack(spacing: 8) {
                action("text.cursor", L("Command", "Befehl"), m.command)
                action("moon.zzz", "Fake Sleep", m.fakeSleep)
                action("list.bullet.rectangle", L("Log", "Protokoll"), m.log)
                action("power", L("Quit", "Beenden"), m.quit)
            }
        }
        .padding(14)
        .frame(width: Self.width)
        .id(m.opened)
    }

    private func pair(_ a: Double?, _ b: Double?, _ show: (Double) -> String) -> String? {
        a.flatMap { a in b.map { L("\(show(a)) of \(show($0))", "\(show(a)) von \(show($0))") } }
    }
    private func batteryNote(_ b: Readings.Battery) -> String {
        if b.charging { return b.minutes.map { L(", full in \(Show.minutes($0)) h", ", voll in \(Show.minutes($0)) Std.") } ?? L(", charging", ", lädt") }
        if b.plugged { return L(", plugged in", ", am Netz") }
        return b.minutes.map { L(", \(Show.minutes($0)) h left", ", noch \(Show.minutes($0)) Std.") } ?? L(", calculating …", ", wird berechnet …")
    }

    private func gauge(_ metric: Metric, _ share: Double?, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: metric.symbol).frame(width: 16)
                // „Arbeitsspeicher“ passt nicht in die halbe Breite.
                Text(metric.short).lineLimit(1).accessibilityLabel(metric.title)
                Spacer()
                Text(share.map(Show.percent) ?? Readings.missing).monospacedDigit().fontWeight(.semibold)
            }
            .font(.callout)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    if let share { Capsule().fill(Color(nsColor: NSColor(hex: m.config.color(share)) ?? .controlAccentColor)).frame(width: max(5, g.size.width * share)) }
                }
            }
            .frame(height: 5)
            Text(note ?? " ").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(10).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    private func row(_ metric: Metric, _ value: String) -> some View { line(metric.symbol, metric.title, value) }
    private func line(_ symbol: String, _ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            Text(title).lineLimit(1)
            Spacer(minLength: 8)
            Text(value).monospacedDigit().foregroundStyle(.secondary).multilineTextAlignment(.trailing).lineLimit(2)
        }
        .font(.callout)
    }

    private var speedTest: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(L("Internet speed", "Internet-Geschwindigkeit"), systemImage: "gauge.with.needle").font(.callout.weight(.medium))
                Spacer()
                if speed.state == .running { ProgressView().controlSize(.small); Button(L("Cancel", "Abbrechen")) { speed.cancel() } }
                else { Button(L("Test", "Testen")) { speed.start() } }
            }
            switch speed.state {
            case .idle, .running:
                note(L("Takes about \(SpeedTest.seconds) seconds and measures against Apple’s servers. A fast connection can use several hundred MB, so be careful on a hotspot.",
                       "Dauert etwa \(SpeedTest.seconds) Sekunden und misst gegen Server von Apple. Bei schnellem Internet können das mehrere hundert MB sein, also Vorsicht im Hotspot."))
            case .failed:
                note(L("No result. Is the Mac online?", "Kein Ergebnis. Ist der Mac online?"))
            case .done(let result):
                HStack(spacing: 16) {
                    speedValue("↓", result.down); speedValue("↑", result.up)
                    if let ping = result.ping { Text("\(Int(ping.rounded())) ms").monospacedDigit().foregroundStyle(.secondary) }
                }
                note(L("Used \(Show.number(result.bytes / 1e6, 0)) MB. Upload and download are measured at the same time.",
                       "Verbraucht: \(Show.number(result.bytes / 1e6, 0)) MB. Upload und Download werden gleichzeitig gemessen."))
            }
        }
        .padding(10).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }
    private func speedValue(_ arrow: String, _ value: Double) -> some View {
        Text("\(arrow) \(Show.number(value, value < 10 ? 1 : 0)) Mbit/s").font(.title3.weight(.semibold)).monospacedDigit()
    }
    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func action(_ symbol: String, _ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 3) { Image(systemName: symbol).font(.title3).frame(height: 20); Text(title).font(.caption).lineLimit(1) }
                .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }
}

/// Fenster der Übersicht, direkt unter dem angeklickten Eintrag. Schließt beim Klick daneben und mit Esc.
@MainActor
final class Overview: NSObject, NSWindowDelegate {
    let model = OverviewModel()
    var onToggle: (Bool) -> Void = { _ in }
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { close() }
    }
    private lazy var host = NSHostingView(rootView: OverviewView(m: model))
    private lazy var panel: Panel = {
        let p = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.delegate = self
        let glass = NSGlassEffectView()
        glass.cornerRadius = 20
        glass.contentView = host
        p.contentView = glass
        return p
    }()
    private var closed = Date.distantPast
    private var top = NSPoint.zero

    func toggle(below button: NSStatusBarButton) {
        // Der Klick auf den Eintrag schließt das Fenster schon selbst; nicht gleich wieder öffnen.
        if panel.isVisible { return close() }
        guard Date().timeIntervalSince(closed) > 0.25, let window = button.window else { return }
        model.opened += 1
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        top = NSPoint(x: frame.midX, y: frame.minY - 6)
        layout()
        panel.makeKeyAndOrderFront(nil)
        onToggle(true)
    }
    /// Neue Werte können Zeilen hinzufügen. Die Oberkante bleibt stehen.
    func layout() {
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
        model.speed.cancel()
        onToggle(false)
    }
}
