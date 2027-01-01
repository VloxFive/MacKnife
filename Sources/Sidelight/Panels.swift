import SidelightCore
import AppKit
import SwiftUI

final class FloatingPanel: NSPanel {
    /// Bekommt jedes Blättern zuerst. Bei `true` ist es erledigt.
    var onScroll: ((NSEvent) -> Bool)?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, onScroll?(event) == true { return }
        super.sendEvent(event)
    }
    /// Ein zurückgehaltenes Ereignis doch noch normal weitergeben.
    func pass(_ event: NSEvent) { super.sendEvent(event) }

    var keyable = false
    override var canBecomeKey: Bool { keyable }

    init(width: CGFloat, height: CGFloat) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        backgroundColor = .clear
        isOpaque = false
        hidesOnDeactivate = false
    }
}

extension PanelStyle {
    /// Helle oder dunkle Schrift passend zum Verlauf, unabhängig vom System. nil: wie das System.
    var appearance: NSAppearance? { darkText.flatMap { NSAppearance(named: $0 ? .aqua : .darkAqua) } }
    var radius: CGFloat { kind == .classic ? 12 : 16 + 32 * roundness }
    /// Classic hat keinen Verlauf: Darunter liegt entweder zusätzlich eine deckende Fläche, oder die matte wird selbst durchsichtiger.
    var matteCover: Double { max(0, 1 - transparency * 2) }
    /// Nie ganz durchsichtig: Mit der Deckkraft verschwindet auch die Unschärfe, und die Schrift stünde auf fremdem Text.
    var matteAlpha: Double { 1 - max(0, transparency * 2 - 1) * 0.3 }
    var inputSize: NSSize { kind == .classic ? NSSize(width: 640, height: 56) : NSSize(width: 540, height: 80) }
}
extension PanelStyle.Stop {
    var nsColor: NSColor { (NSColor(hex: color) ?? .black).withAlphaComponent(opacity) }
}

private final class FadeView: NSView {
    var style = PanelStyle()
    override func draw(_ dirtyRect: NSRect) {
        guard let stops = style.stops else {
            NSColor.windowBackgroundColor.withAlphaComponent(style.matteCover).setFill()
            bounds.fill()
            return
        }
        // Winkel -90: von oben nach unten.
        if let t = style.tint { t.setFill(); bounds.fill(using: .sourceOver) }
        NSGradient(starting: stops.top.nsColor, ending: stops.bottom.nsColor)?.draw(in: bounds, angle: -90)
    }
}

/// Mikrofon in der Leiste: gedrückt halten wie das Sprachkürzel.
private final class HoldButton: NSButton {
    var onHold: (Bool) -> Void = { _ in }
    override func mouseDown(with event: NSEvent) { onHold(true) }
    override func mouseUp(with event: NSEvent) { onHold(false) }
}

/// Spotlight-artiges Eingabefeld.
@MainActor
final class InputPanel: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    /// Wirkt ab dem nächsten Öffnen.
    var style = PanelStyle()
    private var built: PanelStyle?
    private var size: NSSize { style.inputSize }
    private let panel = FloatingPanel(width: 540, height: 80)
    /// Bei jedem Umbau neu: Das Glas stellt seinen Inhalt auf Auto Layout um. In der matten Ansicht hätte er danach die Höhe 0,
    /// und Textfeld und Mikrofon lägen außerhalb des Fensters.
    private var content = FadeView()
    private let field = NSTextField()
    private let mic = HoldButton(frame: .zero)
    private var rows: [NSButton] = []
    private var suggestions: [AppEntry] = []
    private var selected = 0
    /// Markierter Bildschirmausschnitt (JPEG, Base64), zu dem gefragt wird.
    private var image: String?
    var apps: [AppEntry] = []
    var onSubmit: (String, String?) -> Void = { _, _ in }
    var onMic: (Bool) -> Void = { _ in }

    override init() {
        super.init()
        panel.keyable = true
        panel.delegate = self
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.autoresizingMask = .minYMargin
        field.delegate = self
        mic.autoresizingMask = .minYMargin
        mic.isBordered = false
        mic.contentTintColor = .secondaryLabelColor
        mic.onHold = { [weak self] in self?.onMic($0) }
    }

    private func build() {
        guard built != style else { return }
        built = style
        let classic = style.kind == .classic, bounds = NSRect(origin: .zero, size: size)
        panel.appearance = style.appearance
        panel.setContentSize(size)
        field.removeFromSuperview(); mic.removeFromSuperview()
        rows = []
        content = FadeView(frame: bounds)
        content.autoresizingMask = [.width, .height]
        content.style = style
        content.wantsLayer = true
        content.layer?.cornerRadius = style.radius
        content.layer?.masksToBounds = true
        content.needsDisplay = true

        let left: CGFloat = classic ? 52 : 26
        field.font = .systemFont(ofSize: 22, weight: classic ? .light : .regular)
        field.frame = NSRect(x: left, y: (size.height - 30) / 2, width: size.width - left - 70, height: 30)
        content.addSubview(field)
        mic.frame = NSRect(x: size.width - (classic ? 48 : 58), y: (size.height - 32) / 2, width: 32, height: 32)
        content.addSubview(mic)

        guard classic else {
            let glass = NSGlassEffectView(frame: bounds)
            glass.style = style.clearGlass ? .clear : .regular
            glass.cornerRadius = style.radius
            glass.contentView = content
            panel.contentView = glass
            return
        }
        let lens = NSImageView(frame: NSRect(x: 16, y: (size.height - 26) / 2, width: 26, height: 26))
        lens.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 20, weight: .regular))
        lens.contentTintColor = .secondaryLabelColor
        lens.autoresizingMask = .minYMargin
        content.addSubview(lens)
        let matte = NSVisualEffectView(frame: bounds)
        matte.material = .popover
        matte.blendingMode = .behindWindow
        matte.state = .active
        matte.maskImage = .rounded(style.radius)
        matte.alphaValue = style.matteAlpha
        matte.autoresizingMask = [.width, .height]
        // Nebeneinander statt ineinander, sonst würde auch die Schrift durchsichtig.
        let both = NSView(frame: bounds)
        both.addSubview(matte); both.addSubview(content)
        panel.contentView = both
    }

    func show(image: String? = nil) {
        self.image = image
        build()
        field.stringValue = ""
        field.placeholderString = image == nil ? L("Search or ask", "Suchen oder fragen") : L("Ask about the selection", "Frage zum Ausschnitt")
        mic.isHidden = image != nil
        // Bei jedem Öffnen, damit ein Wechsel der Sprache ankommt.
        mic.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: L("Speak (press and hold)", "Sprechen (gedrückt halten)"))?
            .withSymbolConfiguration(.init(pointSize: 18, weight: .regular))
        mic.toolTip = L("Press and hold to speak", "Gedrückt halten und sprechen")
        suggest()
        if let screen = NSScreen.main?.visibleFrame {
            // Etwas oberhalb der Mitte, wie in der Vorlage.
            panel.setFrameOrigin(NSPoint(x: screen.midX - size.width / 2,
                                         y: screen.maxY - screen.height * 0.38 - size.height / 2))
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }
    #if TESTLAUF
    /// Baut das Fenster, ohne es zu zeigen.
    func picture(_ text: String) -> NSView? {
        build()
        field.placeholderString = L("Search or ask", "Suchen oder fragen")
        mic.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 18, weight: .regular))
        field.stringValue = text
        suggest()
        return panel.contentView
    }
    /// Lage der Bestandteile, um Sprünge beim Wechsel des Stils zu finden.
    var layoutReport: String {
        panel.contentView?.layoutSubtreeIfNeeded()
        let f = { (r: NSRect) in "(\(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height)))" }
        return "panel \(f(panel.frame)) hülle \(f(panel.contentView?.frame ?? .zero)) inhalt \(f(content.frame)) auto \(content.translatesAutoresizingMaskIntoConstraints) feld \(f(field.frame)) mic \(f(mic.frame)) zeilen \(rows.map { f($0.frame) })"
    }
    #endif
    func close() {
        image = nil
        panel.orderOut(nil)
    }
    var isOpen: Bool { panel.isVisible }
    func windowDidResignKey(_ notification: Notification) { close() }

    func controlTextDidChange(_ notification: Notification) { suggest() }

    private func suggest() {
        let usage = AppUsage.load()
        let found = image == nil ? AppSuggest.matches(field.stringValue, apps.map { $0.names.values + [$0.file] }, score: { usage.score(self.apps[$0].file) }) : []
        suggestions = found.map { apps[$0] }
        selected = 0
        rows.forEach { $0.removeFromSuperview() }
        let height = size.height + (suggestions.isEmpty ? 0 : CGFloat(suggestions.count) * 40 + 10)
        // Oberkante bleibt stehen, die Liste wächst nach unten.
        var frame = panel.frame
        frame.origin.y += frame.height - height
        frame.size.height = height
        panel.setFrame(frame, display: true)
        // Der Schatten gehört zur alten Größe und bliebe sonst als Kante stehen.
        panel.invalidateShadow()
        rows = suggestions.enumerated().map { index, app in
            let row = NSButton(title: "  " + app.title, target: self, action: #selector(pick(_:)))
            let icon = NSWorkspace.shared.icon(forFile: app.path)
            icon.size = NSSize(width: 26, height: 26)
            row.image = icon
            row.imagePosition = .imageLeading
            row.alignment = .left
            row.font = .systemFont(ofSize: 17)
            row.isBordered = false
            row.wantsLayer = true
            row.layer?.cornerRadius = style.kind == .classic ? 6 : 12
            row.tag = index
            row.frame = NSRect(x: 14, y: height - size.height - CGFloat(index + 1) * 40, width: size.width - 28, height: 38)
            content.addSubview(row)
            return row
        }
        highlight()
    }

    private func highlight() {
        let classic = style.kind == .classic
        for row in rows {
            let on = row.tag == selected
            // Früher markierte Spotlight mit der Akzentfarbe des Systems.
            let color: NSColor = classic ? .controlAccentColor : style.darkText == true ? .black.withAlphaComponent(0.12) : .white.withAlphaComponent(0.18)
            row.layer?.backgroundColor = on ? color.cgColor : nil
            row.contentTintColor = classic ? (on ? .white : .labelColor) : nil
        }
    }

    @objc private func pick(_ row: NSButton) { open(suggestions[row.tag]) }

    private func open(_ app: AppEntry) {
        close()
        var usage = AppUsage.load()
        usage.record(app.file)
        usage.save()
        // Über den normalen Befehlsweg, damit Protokoll und Sicherheitsregeln gelten.
        onSubmit(L("Open", "Öffne") + " \(app.file)", nil)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if suggestions.indices.contains(selected) { open(suggestions[selected]); return true }
            let text = field.stringValue, attached = image
            close()
            if !text.isEmpty { onSubmit(text, attached) }
        case #selector(NSResponder.insertTab(_:)) where suggestions.indices.contains(selected):
            open(suggestions[selected])
        case #selector(NSResponder.moveDown(_:)) where !rows.isEmpty:
            selected = (selected + 1) % rows.count
            highlight()
        case #selector(NSResponder.moveUp(_:)) where !rows.isEmpty:
            selected = (selected + rows.count - 1) % rows.count
            highlight()
        case #selector(NSResponder.cancelOperation(_:)):
            close()
        default:
            return false
        }
        return true
    }
}

@MainActor
final class OverlayModel: ObservableObject {
    @Published var style = PanelStyle()
    @Published var step = ""
    @Published var detail = ""
    @Published var question: String?
    /// Frage wird mit Touch ID beantwortet, nicht per Knopf.
    @Published var touchID = false
    /// Antwort auf eine Frage, bleibt zum Lesen stehen.
    @Published var reply: String?
    @Published var sources: [Source] = []
    /// Platzhalter des Antwortfelds, nil ohne Feld.
    @Published var field: String?
    @Published var draft = ""
    /// Hochzählen setzt den Cursor ins Antwortfeld.
    @Published var focusRequest = 0
    var send: (String) -> Void = { _ in }
    func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { send(text) }
    }
    /// Abgelaufener Timer: nur ein Stopp-Knopf.
    @Published var alarm = false
    var close: () -> Void = {}
    var answer: (Bool) -> Void = { _ in }
}

private struct OverlayView: View {
    @ObservedObject var model: OverlayModel
    @FocusState private var typing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Rechts oben liegt der X-Knopf.
            Text(model.step).font(.headline).lineLimit(3).padding(.trailing, 26)
            if !model.detail.isEmpty { Text(model.detail).font(.callout).foregroundStyle(.secondary).lineLimit(6) }
            if let reply = model.reply {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(reply).textSelection(.enabled)
                        ForEach(model.sources, id: \.url) { s in
                            if let url = URL(string: s.url), url.scheme == "https" || url.scheme == "http" {
                                Link("\(url.host() ?? L("Source", "Quelle")): \(s.title)", destination: url).font(.caption).lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(320, CGFloat(70 + reply.count / 2 + model.sources.count * 20)))
                if let field = model.field {
                    HStack {
                        TextField(field, text: $model.draft)
                            .textFieldStyle(.roundedBorder)
                            .focused($typing)
                            .onSubmit { model.submit() }
                            .onExitCommand { model.close() }
                            .onAppear { typing = model.focusRequest > 0 }
                            .onChange(of: model.focusRequest) { typing = true }
                        Button(L("Send", "Senden")) { model.submit() }.modifier(StyledButton(style: model.style, prominent: true))
                    }
                }
                HStack {
                    Button(L("Close (Esc)", "Schließen (Esc)")) { model.close() }.modifier(StyledButton(style: model.style))
                    Spacer()
                    Button(L("Copy", "Kopieren")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(reply, forType: .string)
                    }.modifier(StyledButton(style: model.style))
                }
            }
            if model.alarm { Button(L("Stop", "Stopp")) { model.close() }.modifier(StyledButton(style: model.style, prominent: true)) }
            if let q = model.question {
                Divider()
                ScrollView { Text(q).font(.system(.callout, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 220)
                HStack {
                    Button(L("Cancel (Esc)", "Abbrechen (Esc)")) { model.answer(false) }.modifier(StyledButton(style: model.style))
                    Spacer()
                    if model.touchID { Label("Touch ID", systemImage: "touchid") }
                    else { Button(L("Run (⌘↩)", "Ausführen (⌘↩)")) { model.answer(true) }.modifier(StyledButton(style: model.style, prominent: true)) }
                }
            }
        }
        .padding(14)
        .frame(width: 380, alignment: .leading)
        .glassRoot(model.style.inPanel)
        .modifier(PanelBackground(style: model.style))
    }
}

/// Matte Fläche wie im Suchfenster. `.regularMaterial` mischt nur innerhalb des Fensters, und das ist hier durchsichtig.
struct MatteBackground: View {
    var style = PanelStyle()
    let radius: CGFloat
    var body: some View {
        MatteView(radius: radius).opacity(style.matteAlpha)
            .overlay(RoundedRectangle(cornerRadius: radius).fill(Color(nsColor: .windowBackgroundColor).opacity(style.matteCover)))
    }
}
private struct MatteView: NSViewRepresentable {
    let radius: CGFloat
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        v.maskImage = .rounded(radius)
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.maskImage = .rounded(radius) }
}

/// Glasknöpfe passen nur auf Glas.
struct StyledButton: ViewModifier {
    let style: PanelStyle
    var prominent = false
    func body(content: Content) -> some View {
        if style.kind == .classic || !style.has(.buttons) {
            if prominent { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) }
        } else if prominent { content.buttonStyle(GlassButton(strong: true)) } else { content.buttonStyle(GlassButton()) }
    }
}

/// Derselbe Stil wie das Suchfenster.
struct PanelBackground: ViewModifier {
    let style: PanelStyle
    func body(content: Content) -> some View {
        if let stops = style.stops {
            content
                .glassBehind(style.glass, RoundedRectangle(cornerRadius: style.panelRadius), LinearGradient(colors: [Color(nsColor: stops.top.nsColor), Color(nsColor: stops.bottom.nsColor)], startPoint: .top, endPoint: .bottom))
                .background(style.wash, in: RoundedRectangle(cornerRadius: style.panelRadius))
        } else {
            content
                .background(MatteBackground(style: style, radius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
        }
    }
}

extension NSImage {
    /// Dehnbare Maske mit runden Ecken.
    static func rounded(_ radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) {
            NSColor.black.setFill()
            NSBezierPath(roundedRect: $0, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

private final class ClickThroughHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct CloseButton: View {
    let run: () -> Void
    var body: some View {
        Button(action: run) {
            Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 24, height: 24)
                .background(.quaternary, in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain).help(L("Close", "Schließen")).accessibilityLabel(L("Close", "Schließen"))
    }
}

/// Kleines Fenster oben rechts mit dem aktuellen Schritt. Nimmt den Fokus nur zum Antworten auf eine Rückfrage.
@MainActor
final class Overlay {
    let model = OverlayModel()
    private let panel = FloatingPanel(width: 380, height: 60)
    private lazy var host = ClickThroughHost(rootView: OverlayView(model: model))
    private var hideTask: Task<Void, Never>?
    /// Der X-Knopf ist ein eigenes kleines Fenster: Durch das große gehen Klicks hindurch, solange MacKnife andere Apps bedient.
    private let closer = FloatingPanel(width: 24, height: 24)
    /// Per X weggeklickt: Zwischenstände bleiben weg, bis der Auftrag fertig ist. Antworten und Rückfragen kommen trotzdem.
    private var muted = false, finished = false
    /// Unten rechts, damit nichts die Nachfrage oben verdeckt.
    var atBottom = false
    var style: PanelStyle {
        get { model.style }
        set { model.style = newValue; panel.appearance = newValue.appearance; closer.appearance = newValue.appearance }
    }

    func show(_ step: String, detail: String = "", hideAfter: Double? = nil) {
        hideTask?.cancel()
        // Tastatur zurückgeben, sonst landet getippter Text hier statt in der Ziel-App.
        if panel.isKeyWindow { panel.orderOut(nil) }
        panel.keyable = false
        model.field = nil
        model.draft = ""
        model.focusRequest = 0
        model.reply = nil
        model.step = step
        model.detail = detail
        finished = hideAfter != nil
        if muted {
            if hideAfter != nil { muted = false }
            return
        }
        layout()
        if let hideAfter {
            hideTask = Task {
                try? await Task.sleep(for: .seconds(hideAfter))
                // Nicht mitten im Antworten verschwinden.
                while !Task.isCancelled, model.field != nil, panel.isKeyWindow { try? await Task.sleep(for: .seconds(5)) }
                if !Task.isCancelled { hide() }
            }
        }
    }

    func showReply(_ text: String, sources: [Source], detail: String, field: String? = nil) {
        muted = false
        show(L("Answer", "Antwort"), detail: detail, hideAfter: 120)
        model.sources = sources
        model.reply = text
        model.field = field
        panel.keyable = field != nil
        layout()
    }

    /// Cursor ins Antwortfeld. Die App davor bleibt aktiv.
    func focusReply() {
        guard model.field != nil else { return }
        panel.makeKeyAndOrderFront(nil)
        model.focusRequest += 1
    }
    var isTyping: Bool { model.field != nil && panel.isKeyWindow }

    func ask(_ question: String?) {
        model.question = question
        if question != nil { muted = false }
        if !muted { layout() }
    }

    func hide() { panel.orderOut(nil); closer.orderOut(nil) }
    /// Neuer Auftrag: wieder alles zeigen.
    func unmute() { muted = false }
    private func dismiss() {
        if model.question != nil { model.answer(false) }
        else if model.reply != nil || model.alarm { model.close() }
        // Nach einer fertigen Meldung kommt nichts mehr, das man unterdrücken müsste.
        else { muted = !finished; hide() }
    }
    var showsQuestion: Bool { model.field != nil && panel.isVisible }

    private func layout() {
        if panel.contentView !== host { panel.contentView = host }
        // Ohne Frage gehen Klicks durch das Fenster hindurch.
        panel.ignoresMouseEvents = model.question == nil && model.reply == nil && !model.alarm
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        guard let screen = NSScreen.main?.visibleFrame else { return }
        panel.setFrame(NSRect(x: screen.maxX - size.width - 12, y: atBottom ? screen.minY + 12 : screen.maxY - size.height - 12,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        if closer.contentView is ClickThroughHost<CloseButton> == false {
            closer.hasShadow = false
            closer.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
            closer.contentView = ClickThroughHost(rootView: CloseButton { [weak self] in self?.dismiss() })
        }
        closer.setFrame(NSRect(x: panel.frame.maxX - 34, y: panel.frame.maxY - 34, width: 24, height: 24), display: true)
        closer.orderFrontRegardless()
    }
    #if TESTLAUF
    var frames: [NSRect] { [panel, closer].filter(\.isVisible).map(\.frame) }
    func pressClose() { dismiss() }
    #endif
}
