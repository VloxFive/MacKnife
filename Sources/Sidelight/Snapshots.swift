#if TESTLAUF
import AppKit
import UserNotifications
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

    /// `--notch-bilder ORDNER`: Notch in allen Zuständen und Stilen mit Beispieldaten, ohne sie auf den Bildschirm zu legen.
    static func notch(to folder: String, _ hub: Hub, _ engine: LocalEngine) {
        AppLanguage.current = CommandLine.arguments.contains("--de") ? .de : .en
        // Die Bilder stellen die Notch um. Danach gilt wieder, was eingestellt war.
        let keys = ["language", "notchModules", "notchHorizontal", "notchSmall", "notchTile", "previewPlace"], saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer { for (k, v) in zip(keys, saved) { UserDefaults.standard.set(v, forKey: k) }; exit(0) }
        hub.layout.notchHorizontal = false
        let list = Activities(hub: hub, engine: engine), look = NSAppearance(named: .darkAqua)!
        let event: [String: Any] = ["hook_event_name": "PermissionRequest", "tool_name": "Bash", "session_id": "1", "cwd": "/tmp/Webseite", "tool_input": ["command": "npm run build && npm test", "description": "Build and test"]]
        hub.agents.sample([], [Agents.Usage(id: "claude", title: "Claude Code", limits: [UsageLimit(name: L("Current session", "Aktuelle Sitzung"), used: 0.49, reset: L("at 4:20 am", "um 4:20")), UsageLimit(name: L("Current week", "Aktuelle Woche"), used: 0.73, reset: L("Jan 4", "4. Januar"))], at: Date(), note: "")])
        hub.readings = { var r = Readings(); r.cpu = 0.42; r.gpu = 0.2; r.memoryUsed = 12e9; r.memoryTotal = 16e9; return r }()
        list.put(Activity(id: "keepAwake", kind: .keepAwake, title: "Keep Awake", symbol: "cup.and.saucer.fill", tint: .systemOrange, countdown: Date().addingTimeInterval(3540)))
        list.put(Activity(id: "convert", kind: .convert, title: L("Converting files", "Wandle Dateien um"), value: "64%", symbol: "arrow.triangle.2.circlepath", tint: .systemIndigo, progress: 0.64))
        // Erfundene Termine, keine echten.
        let day = Calendar.current.startOfDay(for: Date())
        func date(_ t: String, _ h: Double, _ length: Double, _ c: Color, _ all: Bool = false) -> Agenda.Event { .init(id: t, title: t, start: day.addingTimeInterval(h * 3600), end: day.addingTimeInterval((h + length) * 3600), allDay: all, color: c) }
        let dates = [date(L("Dentist", "Zahnarzt"), 23, 0.9, .blue), date(L("Math test", "Mathe-Schularbeit"), 33, 1, .orange), date(L("Anna’s birthday", "Geburtstag von Anna"), 72, 24, .green, true), date(L("School trip", "Schikurs"), 82, 102, .teal), date(L("Football training", "Fußballtraining"), 161, 1.5, .purple)]
        hub.agenda.sample(dates, .allowed)
        for kind in PanelStyle.Kind.allCases {
            hub.style.kind = kind
            func shot(_ name: String, _ size: NSSize, _ change: (NotchModel) -> Void) {
                let model = NotchModel(); change(model); if model.phase != .open { model.peekContent = size.height - 32; model.size = model.wanted(busy: true) }
                let style = hub.style.appearance ?? look
                save(AnyView(NotchView(hub: hub, model: model, activities: list).frame(width: size.width, height: size.height).padding([.horizontal, .bottom], 30)
                    .background(LinearGradient(colors: [.teal, .indigo, .orange], startPoint: .topLeading, endPoint: .bottomTrailing))), style, "\(folder)/notch-\(kind.rawValue)-\(name).png")
            }
            shot("zu", NSSize(width: 400, height: 50)) { _ in }
            shot("meldung", NSSize(width: 400, height: 130)) { $0.phase = .peek; $0.peek = Activity(id: "n", kind: .notification, title: "Anna", detail: L("Are we still on for tonight?", "Bleibt es bei heute Abend?"), symbol: "bell.badge.fill", tint: .systemRed) }
            shot("offen", NSSize(width: 460, height: 480)) { $0.phase = .open; $0.openContent = 440; $0.size = $0.wanted(busy: true) }
            // Andere Anordnung, schmale Bausteine, Island und klingelnder Timer.
            let before = (hub.layout.notchHorizontal, hub.layout.notchSmall)
            hub.layout.notchSmall = ["media", "keepAwake", "timers", "mixer", "stats"]
            shot("schmal", NSSize(width: 520, height: 560)) { $0.phase = .open; $0.openWidth = 460; $0.maxHeight = 500; $0.openContent = 500; $0.size = $0.wanted(busy: true) }
            hub.layout.notchHorizontal = true
            shot("nebeneinander", NSSize(width: 1140, height: 250)) { $0.phase = .open; $0.openWidth = 1080; $0.openContent = 188; $0.size = $0.wanted(busy: true) }
            hub.layout.notchSmall = []
            let order = hub.layout.notch
            hub.layout.notchHorizontal = false
            for n in NotchModule.allCases { hub.layout.notch.show(n, n == .calendar) }
            shot("kalender", NSSize(width: 460, height: 260)) { $0.phase = .open; $0.size = $0.wanted(busy: true) }
            for (name, access) in [("frage", Agenda.Access.unknown), ("aus", .denied)] {
                hub.agenda.sample([], access)
                shot("kalender-" + name, NSSize(width: 460, height: 260)) { $0.phase = .open; $0.size = $0.wanted(busy: true) }
            }
            hub.agenda.sample(dates, .allowed)
            for n in NotchModule.allCases { hub.layout.notch.show(n, n == .terminal) }
            hub.terminal.sample()
            shot("terminal", NSSize(width: 460, height: 240)) { $0.phase = .open; $0.size = $0.wanted(busy: true) }
            if let p = hub.previews { p.sample(); save(AnyView(PreviewView(hub: hub, m: p.m).padding(30).background(LinearGradient(colors: [.teal, .indigo, .orange], startPoint: .topLeading, endPoint: .bottomTrailing))), hub.style.appearance ?? look, "\(folder)/vorschau-\(kind.rawValue).png") }
            hub.layout.notchHorizontal = true
            for n in NotchModule.allCases { hub.layout.notch.show(n, true) }
            shot("alle-breit", NSSize(width: 2460, height: 250)) { $0.phase = .open; $0.openWidth = 2430; $0.openContent = 188; $0.size = $0.wanted(busy: true) }
            hub.layout.notchSmall = Set(NotchModule.allCases.map(\.rawValue))
            shot("alle-schmal", NSSize(width: 1780, height: 250)) { $0.phase = .open; $0.openWidth = 1730; $0.openContent = 188; $0.size = $0.wanted(busy: true) }
            // Kleinste und größte Kachel, dazu ein Monat mit sechs Wochen.
            let height = hub.layout.notchTile
            for tile in [NotchPlan.tiles.lowerBound, NotchPlan.tiles.upperBound] {
                hub.layout.notchTile = tile
                hub.agenda.sampleMonth(Calendar.current.date(from: DateComponents(year: 2027, month: 5, day: 5))!)
                for small in [false, true] {
                    hub.layout.notchSmall = small ? Set(NotchModule.allCases.map(\.rawValue)) : []
                    shot("kacheln-\(Int(tile))-\(small ? "schmal" : "breit")", NSSize(width: small ? 1960 : 2860, height: tile + 80)) { $0.phase = .open; $0.openWidth = small ? 1930 : 2830; $0.openContent = tile + 18; $0.size = $0.wanted(busy: true) }
                }
            }
            hub.layout.notchTile = height
            hub.agenda.sample(dates, .allowed)
            hub.layout.notch = order
            var wide = event; wide["tool_input"] = ["command": String(repeating: "npm run build -- --flag=value && ", count: 12) + "npm test", "description": "Build"]
            if let r = AgentRequest(service: .claude, wide) {
                hub.agents.sample([r], hub.agents.usage)
                shot("frage-nebeneinander", NSSize(width: 1140, height: 500)) { $0.phase = .open; $0.openWidth = 1080; $0.openContent = 440; $0.size = $0.wanted(busy: true) }
                hub.agents.sample([], hub.agents.usage)
            }
            (hub.layout.notchHorizontal, hub.layout.notchSmall) = before
            shot("island-zu", NSSize(width: 400, height: 50)) { $0.look = .island; $0.notch = NSSize(width: 120, height: 24) }
            shot("island", NSSize(width: 460, height: 480)) { $0.look = .island; $0.notch = NSSize(width: 120, height: 24); $0.phase = .open; $0.openContent = 440; $0.size = $0.wanted(busy: true) }
            if let r = AgentRequest(service: .claude, event) {
                hub.agents.sample([r], hub.agents.usage)
                shot("frage", NSSize(width: 400, height: 220)) { $0.phase = .peek; $0.peek = Activity(id: "a", kind: .approval, title: "", symbol: "hand.raised.fill") }
                let long: [String: Any] = ["hook_event_name": "PermissionRequest", "tool_name": "AskUserQuestion", "session_id": "1", "cwd": "/tmp/Webseite", "tool_input": ["questions": (1...4).map { n in
                    ["question": "Frage \(n): Welche Variante soll ich nehmen?", "header": "Q\(n)", "multiSelect": n == 2, "options": (1...4).map { ["label": "Option \($0)", "description": "Was das bedeutet"] }] as [String: Any] }]]
                if let q = AgentRequest(service: .claude, long) {
                    hub.agents.sample([q], hub.agents.usage)
                    shot("fragen", NSSize(width: 400, height: 500)) { $0.phase = .peek; $0.peek = Activity(id: "a", kind: .approval, title: "", symbol: "hand.raised.fill") }
                }
                hub.agents.sample([], hub.agents.usage)
            }
        }
        if let l = hub.lid {
            l.m.angle = 108
            save(AnyView(Form { LidSettings(m: l.m, screen: true) }.formStyle(.grouped).frame(width: 600, height: 980)), look, "\(folder)/klappen-einstellungen.png")
            // Erfundener Schreibtisch.
            let desk = NSImage(size: NSSize(width: 1512, height: 982), flipped: false) { r in
                NSGradient(colors: [.systemTeal, .systemIndigo, .systemOrange])?.draw(in: r, angle: 50)
                NSColor.black.withAlphaComponent(0.35).setFill(); NSRect(x: 0, y: 950, width: 1512, height: 32).fill()
                for (x, y, w, h, c) in [(140.0, 250.0, 700.0, 520.0, NSColor.white), (720, 130, 620, 460, NSColor(white: 0.16, alpha: 1))] {
                    c.setFill(); NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: 16, yRadius: 16).fill()
                    for (i, d) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() { d.setFill(); NSBezierPath(ovalIn: NSRect(x: x + 18 + Double(i) * 22, y: y + h - 32, width: 14, height: 14)).fill() }
                    NSColor.gray.withAlphaComponent(0.5).setFill(); for i in 0..<8 { NSRect(x: x + 30, y: y + h - 80 - Double(i) * 44, width: w - 80 - Double(i % 3) * 90, height: 16).fill() }
                }
                NSColor.white.withAlphaComponent(0.4).setFill(); NSBezierPath(roundedRect: NSRect(x: 456, y: 14, width: 600, height: 70), xRadius: 22, yRadius: 22).fill()
                return true
            }
            if let image = desk.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                for style in LidStyle.allCases { for a in [75.0, 60, 45, 30] {
                    let plan = LidPlan(start: 75)
                    if let out = LidStage.still(image, .init(style: style, angle: a, start: 75, amount: plan.amount(a), depth: 1, blur: 0.6, dark: 0.5, color: .black)) {
                        try? NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/klappen-\(style.rawValue)-\(Int(a)).png"))
                    }
                } }
            }
        }
        if let r = AgentRequest(service: .claude, ["hook_event_name": "PermissionRequest", "tool_name": "Bash", "session_id": "1", "cwd": "/tmp/Beispiel", "tool_input": ["command": "echo Hallo"]]) {
            var style = hub.style; style.kind = .black
            save(AnyView(VStack(alignment: .leading, spacing: 10) {
                Text("Antwort").font(.headline); Text("Eine erfundene Antwort zum Lesen.")
                RequestCard(m: hub.agents, r: r)
                HStack { Button("Normal") {}; Button("Gesperrt") {}.disabled(true); Button("Wichtig") {}.prominent(); Button("Löschen", role: .destructive) {} }
            }.padding(14).frame(width: 380).glassRoot(style.inPanel).modifier(PanelBackground(style: style)).padding(40)), style.appearance ?? look, "\(folder)/antwort-black-.png")
        }
        if let e = hub.edges {
            e.m.touches = [CGPoint(x: 0.965, y: 0.55)]; e.m.active = .right
            save(AnyView(Form { EdgeSettings(m: e.m) }.formStyle(.grouped).frame(width: 600, height: 1000)), look, "\(folder)/raender-einstellungen.png")
            save(AnyView(HStack(spacing: 30) { ForEach(0..<2) { e.sampleMeter()[$0] } }.padding(30).background(LinearGradient(colors: [.teal, .indigo, .orange], startPoint: .topLeading, endPoint: .bottomTrailing))), look, "\(folder)/raender-anzeige-black-.png")
        }
        if let p = hub.previews { p.m.place = .both; save(AnyView(Form { PreviewSettings(m: p.m, accessibility: true, screen: true) }.formStyle(.grouped).frame(width: 600, height: 760)), look, "\(folder)/vorschau-einstellungen.png"); p.m.place = .off }
        hub.style.kind = .black
        for (name, horizontal) in [("uebereinander", false), ("nebeneinander", true)] {
            hub.layout.notchHorizontal = horizontal
            save(AnyView(Form { NotchSettings(hub: hub, style: .constant(hub.style), accessibility: true) }.formStyle(.grouped).frame(width: 600, height: horizontal ? 1500 : 1750)), look, "\(folder)/editor-\(name).png")
        }
    }

    static func notice() {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first?.processIdentifier else { print("keine Mitteilungszentrale"); exit(1) }
        let root = UI.app(pid), start = Date()
        func say(_ t: String) { print(String(format: "%.2f", Date().timeIntervalSince(start)), t); fflush(stdout) }
        var observer: AXObserver?
        AXObserverCreate(pid, { _, e, n, _ in print("  Ereignis", n as String, UI.string(e, kAXRoleAttribute), UI.string(e, kAXSubroleAttribute)); fflush(stdout) }, &observer)
        if let observer {
            for n in [kAXWindowCreatedNotification, kAXCreatedNotification, kAXLayoutChangedNotification, kAXUIElementDestroyedNotification, kAXMovedNotification, kAXFocusedWindowChangedNotification] {
                say("anmelden \(n) \(AXObserverAddNotification(observer, root, n as CFString, nil).rawValue)")
            }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        func tree() -> String {
            var out: [String] = []
            func walk(_ e: AXUIElement, _ d: Int) {
                guard out.count < 120, d < 25 else { return }
                var f = CGRect.zero
                if let v = UI.attr(e, "AXFrame") { AXValueGetValue(v as! AXValue, .cgRect, &f) }
                out.append(String(repeating: " ", count: d) + "\(UI.string(e, kAXRoleAttribute)) /\(UI.string(e, kAXSubroleAttribute)) #\(UI.string(e, kAXIdentifierAttribute)) Text \(UI.string(e, kAXValueAttribute).count) \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))")
                for c in UI.children(e) { walk(c, d + 1) }
            }
            for w in UI.attr(root, kAXWindowsAttribute) as? [AXUIElement] ?? [] { walk(w, 0) }
            return out.joined(separator: "\n")
        }
        var last = ""
        Task {
            let center = UNUserNotificationCenter.current()
            Task {
                let ok = (try? await center.requestAuthorization(options: [.alert])) ?? false
                say("erlaubt \(ok)")
                guard ok else { return }
                for i in 1...2 {
                    let c = UNMutableNotificationContent()
                    c.title = "MacKnife Test \(i)"; c.body = "Das ist eine Testmitteilung."
                    try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
                    say("geschickt \(i)")
                    try? await Task.sleep(for: .seconds(1.5))
                }
                try? await Task.sleep(for: .seconds(7))
                // Mitteilungszentrale über die Uhr öffnen und wieder schließen.
                var found: [(String, AXUIElement)] = []
                for app in NSWorkspace.shared.runningApplications where app.bundleIdentifier?.hasPrefix("com.apple.") == true {
                    guard let bar = UI.element(UI.app(app.processIdentifier), "AXExtrasMenuBar") else { continue }
                    for e in UI.children(bar) { found.append(((app.bundleIdentifier ?? "") + " " + UI.string(e, kAXIdentifierAttribute), e)) }
                }
                guard let clock = found.first(where: { $0.0.lowercased().contains("clock") })?.1 else { return say("keine Uhr: \(found.map(\.0))") }
                for i in 1...2 { say("Uhr \(i) \(AXUIElementPerformAction(clock, kAXPressAction as CFString).rawValue)"); try? await Task.sleep(for: .seconds(2)) }
            }
            while Date().timeIntervalSince(start) < 16 {
                let t = tree()
                if t != last { last = t; say("Aufbau:\n" + t) }
                try? await Task.sleep(for: .milliseconds(150))
            }
            exit(0)
        }
    }
    static func convert(_ list: [String]) {
        Task {
            for i in stride(from: 0, to: list.count - 1, by: 2) {
                let c = Converter(), start = Date()
                c.add([URL(fileURLWithPath: list[i])])
                c.target = list[i + 1]
                // Fehlende Werkzeuge über den echten Weg der App laden.
                for t in c.missingTools {
                    t.install()
                    while t.progress != nil { try? await Task.sleep(for: .milliseconds(100)) }
                    print(t.title, t.ready ? "geladen" : "FEHLER \(t.error)")
                }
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
        save(AnyView(OverviewView(hub: hub, model: model).background(CommandLine.arguments.contains("--echt") ? Color.clear : Color(nsColor: .windowBackgroundColor))), look, "\(folder)/uebersicht-\(name).png")
        if CommandLine.arguments.contains("--echt") {
            hub.layout.open = []
            save(AnyView(OverviewView(hub: hub, model: OverviewModel()).background(CommandLine.arguments.contains("--echt") ? Color.clear : Color(nsColor: .windowBackgroundColor))), look, "\(folder)/uebersicht-zu-\(name).png")
        }
        let only = CommandLine.arguments.firstIndex(of: "--nur").map { CommandLine.arguments[$0 + 1].components(separatedBy: ",") }
        for page in SettingsPage.allCases where only?.contains(page.rawValue) != false {
            settings.page = page
            save(AnyView(SettingsView(m: settings, updater: updater, engine: engine, log: LogControls(log: ActionLog(url: FileManager.default.temporaryDirectory.appendingPathComponent("macknife-bilder/protokoll.jsonl"))), hub: hub).background(CommandLine.arguments.contains("--echt") ? Color.clear : Color(nsColor: .windowBackgroundColor))), look, "\(folder)/seite-\(page.rawValue)-\(name).png")
        }
        if only?.contains("style") == true { save(AnyView(Form { GlassSettings(style: .constant(settings.style)) }.formStyle(.grouped).frame(width: 600, height: 1700)), look, "\(folder)/glas-orte-\(name).png") }
        if CommandLine.arguments.contains("--echt") { return }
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

    /// Wie auf dem Bildschirm, mit Glas und Auswahlfarbe: echtes Fenster, aber neben allen Bildschirmen und ohne den Fokus zu nehmen.
    private static func real(_ view: AnyView, _ look: NSAppearance, _ path: String) {
        let host = NSHostingView(rootView: view)
        let w = FloatingPanel(width: host.fittingSize.width, height: host.fittingSize.height)
        w.appearance = look
        w.contentView = host
        w.setFrame(NSRect(origin: NSPoint(x: -host.fittingSize.width + 2, y: 200), size: host.fittingSize), display: true)
        w.orderFrontRegardless()
        RunLoop.main.run(until: Date() + 1)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l\(w.windowNumber)", path]
        try? p.run(); p.waitUntilExit()
        w.orderOut(nil)
    }

    static func save(_ view: AnyView, _ look: NSAppearance, _ path: String) {
        if let n = CommandLine.arguments.firstIndex(of: "--bild"), !path.contains(CommandLine.arguments[n + 1]) { return }
        if CommandLine.arguments.contains("--echt") { return real(AnyView(view.background(LinearGradient(colors: [.cyan, .indigo, .orange], startPoint: .topLeading, endPoint: .bottomTrailing))), look, path) }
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
