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
    }
}

/// Spotlight-artiges Eingabefeld.
@MainActor
final class InputPanel: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    private let panel = FloatingPanel(width: 620, height: 56)
    private let field = NSTextField()
    var onSubmit: (String) -> Void = { _ in }

    override init() {
        super.init()
        panel.keyable = true
        panel.delegate = self
        let background = NSVisualEffectView(frame: panel.contentLayoutRect)
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 14
        field.frame = NSRect(x: 18, y: 13, width: 584, height: 30)
        field.font = .systemFont(ofSize: 22)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.placeholderString = "Was soll ich tun?"
        field.delegate = self
        background.addSubview(field)
        panel.contentView = background
    }

    func show() {
        field.stringValue = ""
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.midX - 310, y: screen.minY + screen.height * 0.72))
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }
    func close() { panel.orderOut(nil) }
    var isOpen: Bool { panel.isVisible }
    func windowDidResignKey(_ notification: Notification) { close() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            let text = field.stringValue
            close()
            if !text.isEmpty { onSubmit(text) }
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) { close(); return true }
        return false
    }
}

@MainActor
final class OverlayModel: ObservableObject {
    @Published var step = ""
    @Published var detail = ""
    @Published var question: String?
    var answer: (Bool) -> Void = { _ in }
}

private struct OverlayView: View {
    @ObservedObject var model: OverlayModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.step).font(.headline).lineLimit(3)
            if !model.detail.isEmpty { Text(model.detail).font(.callout).foregroundStyle(.secondary).lineLimit(6) }
            if let q = model.question {
                Divider()
                ScrollView { Text(q).font(.system(.callout, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 220)
                HStack {
                    Button("Abbrechen (Esc)") { model.answer(false) }
                    Spacer()
                    Button("Ausführen (⌘↩)") { model.answer(true) }.buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(14)
        .frame(width: 380, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

private final class ClickThroughHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Kleines Fenster oben rechts mit dem aktuellen Schritt. Nimmt nie den Fokus.
@MainActor
final class Overlay {
    let model = OverlayModel()
    private let panel = FloatingPanel(width: 380, height: 60)
    private lazy var host = ClickThroughHost(rootView: OverlayView(model: model))
    private var hideTask: Task<Void, Never>?

    func show(_ step: String, detail: String = "", hideAfter: Double? = nil) {
        hideTask?.cancel()
        model.step = step
        model.detail = detail
        layout()
        if let hideAfter {
            hideTask = Task {
                try? await Task.sleep(for: .seconds(hideAfter))
                if !Task.isCancelled { panel.orderOut(nil) }
            }
        }
    }

    func ask(_ question: String?) {
        model.question = question
        layout()
    }

    func hide() { panel.orderOut(nil) }

    private func layout() {
        if panel.contentView !== host { panel.contentView = host }
        // Ohne Frage gehen Klicks durch das Fenster hindurch.
        panel.ignoresMouseEvents = model.question == nil
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        guard let screen = NSScreen.main?.visibleFrame else { return }
        panel.setFrame(NSRect(x: screen.maxX - size.width - 12, y: screen.maxY - size.height - 12,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }
}
