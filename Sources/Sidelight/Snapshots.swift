#if TESTLAUF
import AppKit
import SidelightCore
import SwiftUI

/// `--bilder ORDNER`: zeichnet die Oberfläche ohne sichtbares Fenster in PNG-Dateien und beendet sich. Nur in Testversionen.
@MainActor
enum Snapshots {
    static func write(to folder: String, _ settings: SettingsModel, _ updater: Updater, _ engine: LocalEngine, _ hub: Hub) {
        let sensors = Sensors(), all = Set(Metric.allCases)
        sensors.measure(all) { _ in }
        // Raten brauchen zwei Messungen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            sensors.measure(all) { r in
                for metric in Metric.allCases { print(metric.rawValue, r.text(metric).joined(separator: " | ")) }
                for language in AppLanguage.allCases {
                    AppLanguage.current = language
                    for dark in [false, true] where CommandLine.arguments.contains("--alle") || dark == (language == .en) { draw(r, folder, "\(language.rawValue)-\(dark ? "dunkel" : "hell")", dark, settings, updater, engine, hub) }
                }
                exit(0)
            }
        }
    }

    /// `--stilwechsel ORDNER`: dasselbe Fenster nacheinander in allen Stilen, mit und ohne Vorschläge.
    static func switchStyles(to folder: String) {
        let input = InputPanel()
        input.apps = AppCatalog.scan().apps
        for (i, kind) in [PanelStyle.Kind.classic, .black, .classic, .gradient, .classic].enumerated() {
            input.style.kind = kind
            for text in ["", "sa", ""] {
                guard let view = input.picture(text) else { continue }
                print(i, kind.rawValue, "„\(text)“", input.layoutReport)
                guard text == "sa", let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/wechsel-\(i)-\(kind.rawValue).png"))
            }
        }
        exit(0)
    }

    static func convert(_ list: [String]) {
        Task {
            for i in stride(from: 0, to: list.count - 1, by: 2) {
                let c = Converter(), start = Date()
                c.add([URL(fileURLWithPath: list[i])])
                c.target = list[i + 1]
                c.start()
                while c.running { try? await Task.sleep(for: .milliseconds(20)) }
                print((list[i] as NSString).lastPathComponent, "→", list[i + 1], c.items.first.map { "\($0.state)" } ?? c.hint, "\(Int(Date().timeIntervalSince(start) * 1000)) ms"); fflush(stdout)
            }
            exit(0)
        }
    }

    private static func draw(_ r: Readings, _ folder: String, _ name: String, _ dark: Bool, _ settings: SettingsModel, _ updater: Updater, _ engine: LocalEngine, _ hub: Hub) {
        let look = NSAppearance(named: dark ? .darkAqua : .aqua)!
        hub.readings = r
        let model = OverviewModel()
        hub.layout.open = ["awakeOptions", "details"]
        save(AnyView(OverviewView(hub: hub, model: model).background(Color(nsColor: .windowBackgroundColor))), look, "\(folder)/uebersicht-\(name).png")
        for page in SettingsPage.allCases {
            settings.page = page
            save(AnyView(SettingsView(m: settings, updater: updater, engine: engine, log: LogControls(log: ActionLog(url: FileManager.default.temporaryDirectory.appendingPathComponent("macknife-bilder/protokoll.jsonl"))), hub: hub).background(Color(nsColor: .windowBackgroundColor))), look, "\(folder)/seite-\(page.rawValue)-\(name).png")
        }
        var values = MetricsConfig(), bars = MetricsConfig()
        values.shown = Set(Metric.allCases); bars.shown = values.shown
        bars.style = .bars; bars.compact = true
        // Alle drei Farben zeigen.
        var three = r; three.cpu = 0.3; three.gpu = 0.7
        three.memoryUsed = 0.9; three.memoryTotal = 1
        save(AnyView(VStack(alignment: .leading, spacing: 6) {
            Image(nsImage: MetricsImage.make(values.ordered, r, values)).foregroundStyle(.primary)
            Image(nsImage: MetricsImage.make(bars.ordered, three, bars)).foregroundStyle(.primary)
        }.padding(8).background(dark ? Color.black : Color.white)), look, "\(folder)/leiste-\(name).png")
        let shown: [Metric] = [.cpu, .gpu, .memory, .battery, .network]
        save(AnyView(VStack(alignment: .leading, spacing: 8) {
            ForEach([100, 125, MetricsImage.largest], id: \.self) { size in
                HStack(spacing: 24) {
                    Text("\(size) %").frame(width: 50, alignment: .leading)
                    Image(nsImage: MetricsImage.make(shown, three, values, size: size)).foregroundStyle(.primary)
                    Image(nsImage: MetricsImage.make(shown, three, bars, size: size)).foregroundStyle(.primary)
                }
                // So hoch wie die Menüleiste dieses Bildschirms.
                .frame(height: 38).padding(.horizontal, 10).background(dark ? Color.black : Color.white)
            }
        }.padding(8)), look, "\(folder)/groesse-\(name).png")
        for kind in PanelStyle.Kind.allCases {
            var style = PanelStyle(); style.kind = kind
            // Bunter Hintergrund, damit man die Durchsichtigkeit sieht.
            save(AnyView(StylePreview(style: style, large: true).padding(30)
                .background(LinearGradient(colors: [.teal, .indigo, .orange], startPoint: .topLeading, endPoint: .bottomTrailing))), look, "\(folder)/stil-\(kind.rawValue)-\(name).png")
        }
        for kind in PanelStyle.Kind.allCases {
            let input = InputPanel()
            input.apps = AppCatalog.scan().apps
            input.style.kind = kind
            guard let view = input.picture("sa"), let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.window?.appearance = input.style.appearance ?? look
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/fenster-\(kind.rawValue)-\(name).png"))
        }
        save(AnyView(Form { StyleSettings(style: .constant({ var s = PanelStyle(); s.kind = .gradient; return s }())) }.formStyle(.grouped).frame(width: 520, height: 420)), look, "\(folder)/stil-einstellungen-\(name).png")
        save(AnyView(Form { MessengerSettings(config: .constant(MessengerConfig(main: .discord, second: .messages))) }.formStyle(.grouped).frame(width: 520, height: 300)), look, "\(folder)/messenger-\(name).png")
        for provider in [Provider.claude, .openai, .local] {
            save(AnyView(Form { PrivacySettings(provider: provider, log: LogControls(log: ActionLog(url: FileManager.default.temporaryDirectory.appendingPathComponent("macknife-bilder/protokoll.jsonl")))) }
                .formStyle(.grouped).frame(width: 520, height: 900)), look, "\(folder)/datenschutz-\(provider.rawValue)-\(name).png")
        }
        settings.metrics.shown = [.cpu, .gpu, .memory, .network]
        save(AnyView(Form { MetricsSettings(config: .constant(settings.metrics)) }.formStyle(.grouped).frame(width: 520, height: 1080)), look, "\(folder)/einstellungen-\(name).png")
    }

    static func save(_ view: AnyView, _ look: NSAppearance, _ path: String) {
        let start = Date()
        defer { print((path as NSString).lastPathComponent, Int(Date().timeIntervalSince(start) * 1000), "ms") }
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = look
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date() + 0.15)
        let size = host.bounds.size
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
