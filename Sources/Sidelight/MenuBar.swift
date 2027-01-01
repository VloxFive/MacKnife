import AppKit
import SidelightCore

extension NSColor {
    /// „#RRGGBB“
    convenience init?(hex: String) {
        guard hex.count == 7, hex.hasPrefix("#"), let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(srgbRed: CGFloat(v >> 16) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    var hex: String? {
        guard let c = usingColorSpace(.sRGB) else { return nil }
        let part = { (x: CGFloat) in Int((min(1, max(0, x)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", part(c.redComponent), part(c.greenComponent), part(c.blueComponent))
    }
}

/// Zeichnet die Werte für die Menüleiste.
enum MetricsImage {
    /// Höhe bei 100 %.
    static let height: CGFloat = 22

    /// So groß darf es höchstens sein. Einträge stehen auf jedem Bildschirm, also zählt die niedrigste Menüleiste.
    @MainActor static var largest: Int {
        let bars = NSScreen.screens.map { screen in
            // Bei ausgeblendeter Menüleiste bleibt nur der Bereich neben der Kamera oder die übliche Höhe.
            max(screen.safeAreaInsets.top, min(40, screen.frame.maxY - screen.visibleFrame.maxY - 1), NSStatusBar.system.thickness + 2)
        }
        return MetricsConfig.fitting(barHeight: bars.min() ?? NSStatusBar.system.thickness, imageHeight: height)
    }

    /// `text`: Farbe der Schrift. Als Schablone (ohne Balken) färbt macOS selbst.
    static func make(_ metrics: [Metric], _ r: Readings, _ config: MetricsConfig, size percent: Int = 100) -> NSImage {
        let bars = config.style == .bars && metrics.contains(where: \.hasBar)
        let gap: CGFloat = config.compact ? 5 : 10
        let widths = metrics.map { width($0, config) }
        let size = NSSize(width: widths.reduce(0, +) + gap * CGFloat(max(0, metrics.count - 1)), height: height)
        let scale = CGFloat(percent) / 100
        let image = NSImage(size: NSSize(width: ceil(size.width * scale), height: (height * scale).rounded()), flipped: false) { _ in
            NSGraphicsContext.current?.cgContext.scaleBy(x: scale, y: scale)
            var x: CGFloat = 0
            for (metric, width) in zip(metrics, widths) {
                let box = NSRect(x: x, y: 0, width: width, height: height)
                let ink = bars ? NSColor.labelColor : .black
                if config.style == .bars, metric.hasBar { bar(metric, r.share(metric), config, box, ink) }
                else { value(metric, r.text(metric, config), box, ink) }
                x += width + gap
            }
            return true
        }
        image.isTemplate = !bars
        return image
    }

    /// Ändert sich nur, wenn das Bild neu gezeichnet werden muss.
    static func signature(_ metrics: [Metric], _ r: Readings, _ config: MetricsConfig) -> String {
        metrics.map { m in config.style == .bars && m.hasBar ? r.share(m).map(Show.percent) ?? "-" : r.text(m, config).joined(separator: " ") }.joined(separator: "|")
    }

    private static let labelFont = NSFont.systemFont(ofSize: 7.5, weight: .semibold)
    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
    private static let lineFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
    private static let letterFont = NSFont.systemFont(ofSize: 6.5, weight: .bold)
    private static let barWidth: CGFloat = 9

    private static func text(_ s: String, _ font: NSFont, _ ink: NSColor = .black) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: ink])
    }
    private static func twoLines(_ metric: Metric, _ config: MetricsConfig) -> Bool {
        metric == .diskActivity || metric == .network && config.network == .both
    }
    private static func width(_ metric: Metric, _ config: MetricsConfig) -> CGFloat {
        if config.style == .bars, metric.hasBar { return 7 + barWidth }
        let wide = text(Readings.widest(metric, config), twoLines(metric, config) ? lineFont : valueFont).size().width
        return ceil(max(wide, text(metric.short, labelFont).size().width))
    }

    private static func value(_ metric: Metric, _ lines: [String], _ box: NSRect, _ ink: NSColor) {
        if lines.count == 2 {
            for (line, y) in zip(lines, [10.5, 0.5]) { text(line, lineFont, ink).draw(at: NSPoint(x: box.minX, y: y)) }
            return
        }
        for (s, y) in [(text(metric.short, labelFont, ink), 12.5), (text(lines[0], valueFont, ink), 0.0)] {
            s.draw(at: NSPoint(x: box.midX - s.size().width / 2, y: y))
        }
    }

    private static func bar(_ metric: Metric, _ share: Double?, _ config: MetricsConfig, _ box: NSRect, _ ink: NSColor) {
        let letters = Array(metric.short)
        for (i, c) in letters.enumerated() {
            let s = text(String(c), letterFont, ink)
            s.draw(at: NSPoint(x: box.minX + (5.5 - s.size().width) / 2, y: 13 - CGFloat(i) * 6))
        }
        let frame = NSRect(x: box.maxX - barWidth + 0.5, y: 2.5, width: barWidth - 1, height: height - 5)
        ink.setStroke()
        let outline = NSBezierPath(roundedRect: frame, xRadius: 3, yRadius: 3)
        outline.lineWidth = 1
        outline.stroke()
        // Ohne Messwert bleibt der Balken leer.
        guard let share, let color = NSColor(hex: config.color(share)) else { return }
        let inside = frame.insetBy(dx: 1.5, dy: 1.5)
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: inside.minX, y: inside.minY, width: inside.width, height: max(1, inside.height * share)), xRadius: 1.5, yRadius: 1.5).fill()
    }
}

/// Alle Einträge von MacKnife in der Menüleiste: das App-Symbol und die Messwerte.
@MainActor
final class MenuBar: NSObject {
    private let icon = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var items: [(metrics: [Metric], item: NSStatusItem, drawn: String)] = []
    private let sensors = Sensors()
    private var timer: Timer?
    private var screenAsleep = false
    private(set) var readings = Readings() { didSet { onReadings(readings) } }
    var onReadings: (Readings) -> Void = { _ in }
    /// Links- und Rechtsklick auf irgendeinen Eintrag.
    var onClick: (NSStatusBarButton) -> Void = { _ in }
    var menu = NSMenu()
    /// Einfarbig: macOS färbt es passend zur Leiste.
    static var symbol: NSImage? {
        let image = Bundle.main.url(forResource: "MenuBar", withExtension: "svg").flatMap(NSImage.init(contentsOf:)) ?? NSImage(systemSymbolName: "paperplane.circle", accessibilityDescription: nil)
        image?.isTemplate = true
        image?.accessibilityDescription = "MacKnife"
        return image
    }

    var config = MetricsConfig.load() { didSet { if config != oldValue { config.save(); rebuild() } } }
    /// Die Übersicht zeigt alles, dann auch alles messen.
    var overviewOpen = false { didSet { if overviewOpen != oldValue { schedule() } } }
    var paused = false { didSet { if paused != oldValue { schedule() } } }
    /// Es gibt etwas zu melden: Das Symbol kommt zurück, auch wenn es ausgeblendet ist.
    var alert = false { didSet { showIcon() } }

    /// Keep Awake ist an: orange Kaffeetasse, auch wenn das Symbol sonst ausgeblendet ist.
    var awake = false { didSet { if awake != oldValue { drawIcon() } } }
    /// Eine KI wartet auf eine Antwort.
    var question = false { didSet { if question != oldValue { drawIcon() } } }
    static var cup: NSImage? {
        let image = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: L("MacKnife, Keep Awake is on", "MacKnife, Keep Awake ist an"))?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .medium).applying(.init(paletteColors: [.systemOrange])))
        // Keine Schablone, sonst färbt macOS die Tasse weiß.
        image?.isTemplate = false
        return image
    }
    private func drawIcon() {
        icon.button?.image = awake ? Self.cup : Self.symbol
        icon.button?.title = question ? " ?" : ""
        icon.button?.imagePosition = question ? .imageLeading : .imageOnly
        icon.length = question ? NSStatusItem.variableLength : NSStatusItem.squareLength
        showIcon()
    }

    override init() {
        super.init()
        icon.button?.image = Self.symbol
        prepare(icon)
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(slept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(woke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        rebuild()
    }
    @objc private func screensChanged() { rebuild() }
    @objc private func slept() { screenAsleep = true; schedule() }
    @objc private func woke() { screenAsleep = false; schedule() }

    private func prepare(_ item: NSStatusItem) {
        item.button?.target = self
        item.button?.action = #selector(clicked(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }
    @objc private func clicked(_ button: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 5), in: button)
        } else {
            onClick(button)
        }
    }

    /// Auch nach einem Wechsel der Sprache nötig.
    func rebuild() {
        let groups = config.separate ? config.ordered.map { [$0] } : config.ordered.isEmpty ? [] : [config.ordered]
        if groups != items.map(\.metrics) {
            for old in items { NSStatusBar.system.removeStatusItem(old.item) }
            // Neue Einträge landen links von den vorigen: rückwärts anlegen, dann stimmt die Reihenfolge.
            items = groups.reversed().map { group in
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item.autosaveName = config.separate ? "metric-\(group[0].rawValue)" : "metrics"
                prepare(item)
                return (group, item, "")
            }.reversed()
        }
        for i in items.indices { items[i].drawn = "" }
        showIcon()
        draw()
        schedule()
    }

    #if TESTLAUF
    #if TESTLAUF
    var iconForTest: NSImage? { icon.button?.image }
    #endif
    var anyButton: NSStatusBarButton? { items.first?.item.button ?? icon.button }
    #endif

    private func showIcon() { icon.isVisible = !config.hideIcon || items.isEmpty || alert || awake || question }

    private func draw() {
        for i in items.indices {
            let metrics = items[i].metrics, new = MetricsImage.signature(metrics, readings, config)
            guard new != items[i].drawn, let button = items[i].item.button else { continue }
            items[i].drawn = new
            button.image = MetricsImage.make(metrics, readings, config, size: min(config.size, MetricsImage.largest))
            items[i].item.length = (button.image?.size.width ?? 0) + (config.compact ? 6 : 14)
            button.setAccessibilityLabel(metrics.map { "\($0.title): \(readings.text($0, config).joined(separator: " "))" }.joined(separator: ", "))
        }
    }

    private var wanted: Set<Metric> { overviewOpen ? Set(Metric.allCases) : config.shown }

    /// Ein gemeinsamer Takt für alles. Ohne gezeigte Werte läuft gar nichts.
    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard !paused, !screenAsleep, !wanted.isEmpty else { return }
        measure()
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.measure() } }
        // macOS darf mit anderen Aufgaben zusammenlegen, das spart Strom.
        t.tolerance = 0.4
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    private func measure() {
        sensors.measure(wanted) { [weak self] in
            self?.readings = $0
            self?.draw()
        }
    }
}
