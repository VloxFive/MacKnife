import SidelightCore
import AppKit
import SwiftUI

final class FloatingPanel: NSPanel {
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
        // Weiße Schrift auf dunklem Verlauf, unabhängig vom System-Erscheinungsbild.
        appearance = NSAppearance(named: .darkAqua)
    }
}

/// Stärke des schwarzen Verlaufs: oben dunkler, nach unten immer weniger.
private enum Fade {
    static let top = 0.92
    static let bottom = 0.3
}

private final class FadeView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        // Winkel -90: von oben nach unten.
        NSGradient(starting: .black.withAlphaComponent(Fade.top), ending: .black.withAlphaComponent(Fade.bottom))?
            .draw(in: bounds, angle: -90)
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
    private static let size = NSSize(width: 540, height: 80)
    private let panel = FloatingPanel(width: size.width, height: size.height)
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
        let size = Self.size
        let radius: CGFloat = 32

        let content = FadeView(frame: NSRect(origin: .zero, size: size))
        content.wantsLayer = true
        content.layer?.cornerRadius = radius
        content.layer?.masksToBounds = true

        field.frame = NSRect(x: 26, y: 25, width: size.width - 96, height: 30)
        field.font = .systemFont(ofSize: 22)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.autoresizingMask = .minYMargin
        field.delegate = self
        content.addSubview(field)

        mic.frame = NSRect(x: size.width - 58, y: 24, width: 32, height: 32)
        mic.autoresizingMask = .minYMargin
        mic.isBordered = false
        mic.contentTintColor = .secondaryLabelColor
        mic.onHold = { [weak self] in self?.onMic($0) }
        content.addSubview(mic)

        let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
        glass.style = .regular
        glass.cornerRadius = radius
        content.autoresizingMask = [.width, .height]
        glass.contentView = content
        panel.contentView = glass
    }

    func show(image: String? = nil) {
        self.image = image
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
            panel.setFrameOrigin(NSPoint(x: screen.midX - Self.size.width / 2,
                                         y: screen.maxY - screen.height * 0.38 - Self.size.height / 2))
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }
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
        let height = Self.size.height + (suggestions.isEmpty ? 0 : CGFloat(suggestions.count) * 40 + 10)
        // Oberkante bleibt stehen, die Liste wächst nach unten.
        var frame = panel.frame
        frame.origin.y += frame.height - height
        frame.size.height = height
        panel.setFrame(frame, display: true)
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
            row.layer?.cornerRadius = 12
            row.tag = index
            row.frame = NSRect(x: 14, y: height - Self.size.height - CGFloat(index + 1) * 40, width: Self.size.width - 28, height: 38)
            panel.contentView.flatMap { ($0 as? NSGlassEffectView)?.contentView }?.addSubview(row)
            return row
        }
        highlight()
    }

    private func highlight() {
        for row in rows {
            row.layer?.backgroundColor = row.tag == selected ? NSColor.white.withAlphaComponent(0.18).cgColor : nil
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
            Text(model.step).font(.headline).lineLimit(3)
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
                        Button(L("Send", "Senden")) { model.submit() }.buttonStyle(.glassProminent)
                    }
                }
                HStack {
                    Button(L("Close (Esc)", "Schließen (Esc)")) { model.close() }.buttonStyle(.glass)
                    Spacer()
                    Button(L("Copy", "Kopieren")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(reply, forType: .string)
                    }.buttonStyle(.glass)
                }
            }
            if model.alarm { Button(L("Stop", "Stopp")) { model.close() }.buttonStyle(.glassProminent) }
            if let q = model.question {
                Divider()
                ScrollView { Text(q).font(.system(.callout, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 220)
                HStack {
                    Button(L("Cancel (Esc)", "Abbrechen (Esc)")) { model.answer(false) }.buttonStyle(.glass)
                    Spacer()
                    if model.touchID { Label("Touch ID", systemImage: "touchid") }
                    else { Button(L("Run (⌘↩)", "Ausführen (⌘↩)")) { model.answer(true) }.buttonStyle(.glassProminent) }
                }
            }
        }
        .padding(14)
        .frame(width: 380, alignment: .leading)
        .background(LinearGradient(colors: [.black.opacity(Fade.top), .black.opacity(Fade.bottom)], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 24))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
    }
}

private final class ClickThroughHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Kleines Fenster oben rechts mit dem aktuellen Schritt. Nimmt den Fokus nur zum Antworten auf eine Rückfrage.
@MainActor
final class Overlay {
    let model = OverlayModel()
    private let panel = FloatingPanel(width: 380, height: 60)
    private lazy var host = ClickThroughHost(rootView: OverlayView(model: model))
    private var hideTask: Task<Void, Never>?
    /// Unten rechts, damit nichts die Nachfrage oben verdeckt.
    var atBottom = false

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
        layout()
        if let hideAfter {
            hideTask = Task {
                try? await Task.sleep(for: .seconds(hideAfter))
                // Nicht mitten im Antworten verschwinden.
                while !Task.isCancelled, model.field != nil, panel.isKeyWindow { try? await Task.sleep(for: .seconds(5)) }
                if !Task.isCancelled { panel.orderOut(nil) }
            }
        }
    }

    func showReply(_ text: String, sources: [Source], detail: String, field: String? = nil) {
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
        layout()
    }

    func hide() { panel.orderOut(nil) }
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
    }
}
