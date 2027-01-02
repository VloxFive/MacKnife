import AppKit
import SidelightCore
import SwiftUI

extension PanelStyle {
    /// Helle Farben werden im dunklen Modus abgedunkelt und umgekehrt, sonst stünde weiße Schrift auf Gelb.
    var tint: NSColor? {
        guard tintStrength > 0 else { return nil }
        let hex = tintColor, alpha = tintStrength * 0.6
        return NSColor(name: nil) { look in
            (NSColor(hex: PanelStyle.readable(hex, dark: look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)) ?? .gray).withAlphaComponent(alpha)
        }
    }
    /// Farbe liegt immer als eigene Fläche auf dem Glas: Den eingebauten Farbton lässt macOS weg, sobald das Fenster nicht vorne ist, und die Notch ist das nie.
    var glass: Glass { clearGlass ? .clear : .regular }
    var wash: Color { tint.map { Color(nsColor: $0) } ?? .clear }
    var cardRadius: CGFloat { 4 + 16 * roundness }
    var menuRadius: CGFloat { 8 + 24 * roundness }
    var panelRadius: CGFloat { kind == .classic ? 12 : 12 + 24 * roundness }
    /// Große Fenster mit viel Text bekommen immer etwas Farbe unter die Schrift, auch ganz durchsichtig.
    var windowCover: Double { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : 1 - transparency * 0.65 }
    /// Im matten Stil „Classic“ bleibt auch der Inhalt von Notch und Antwortfenster matt.
    var inPanel: PanelStyle { var s = self; if kind == .classic { s.flat = GlassArea.allCases }; return s }
}

private struct LookKey: EnvironmentKey { static let defaultValue = PanelStyle() }
extension EnvironmentValues { var look: PanelStyle { get { self[LookKey.self] } set { self[LookKey.self] = newValue } } }

/// Entscheidet erst im Knopf. Eine Verzweigung an der Wurzel würde beim Umschalten das ganze Fenster neu aufbauen.
private struct RootButtons: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(c: configuration) }
    private struct Face: View {
        let c: PrimitiveButtonStyleConfiguration
        @Environment(\.look) private var look
        var body: some View { if look.has(.buttons) { Button(c).buttonStyle(GlassButton()) } else { Button(c).buttonStyle(.automatic) } }
    }
}
private struct GlassRoot: ViewModifier {
    let style: PanelStyle
    func body(content: Content) -> some View {
        content.buttonStyle(RootButtons()).environment(\.look, style)
    }
}
/// Eigener Knopf statt `.glass`: Der graut die Schrift aus, sobald das Fenster nicht vorne ist, und sah in Notch und Antwortfenster gesperrt aus.
struct GlassButton: ButtonStyle {
    var strong = false
    func makeBody(configuration: Configuration) -> some View { Face(c: configuration, strong: strong) }
    private struct Face: View {
        let c: Configuration, strong: Bool
        @Environment(\.look) private var look
        @Environment(\.isEnabled) private var enabled
        @Environment(\.controlSize) private var size
        var body: some View {
            let (x, y, font): (CGFloat, CGFloat, CGFloat) = switch size { case .mini: (7, 2, 9); case .small: (9, 3, 11); case .regular: (12, 4, 13); default: (16, 7, 13) }
            c.label.font(.system(size: font, weight: strong ? .semibold : .regular)).lineLimit(1)
                .foregroundStyle(strong ? AnyShapeStyle(.white) : c.role == .destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                .padding(.horizontal, x).padding(.vertical, y)
                .modifier(Back(strong: strong, pressed: c.isPressed, glass: look.glass.interactive(enabled)))
                .brightness(strong && c.isPressed ? -0.12 : 0).opacity(enabled ? 1 : 0.45).contentShape(Capsule())
        }
    }
}
/// Wichtige Knöpfe behalten ihre volle Farbe: Glas hellt Orange so auf, dass weiße Schrift darauf verschwindet.
private struct Back: ViewModifier {
    let strong: Bool, pressed: Bool, glass: Glass
    func body(content: Content) -> some View {
        if strong {
            content.background { Capsule().fill(.tint).overlay(Capsule().fill(.black.opacity(0.16))) }
                .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8).allowsHitTesting(false))
        } else { content.background(.primary.opacity(pressed ? 0.2 : 0.07), in: Capsule()).glassEffect(glass, in: Capsule()) }
    }
}
private struct Prominent: ViewModifier {
    @Environment(\.look) private var look
    func body(content: Content) -> some View {
        if look.has(.buttons) { content.buttonStyle(GlassButton(strong: true)) } else { content.buttonStyle(.borderedProminent) }
    }
}
/// Glas hinter kleinen Flächen. Ohne Glas die bisherige Farbe.
private struct GlassFill<S: Shape>: ViewModifier {
    let area: GlassArea, shape: S, tint: Color?, plain: AnyShapeStyle
    @Environment(\.look) private var look
    func body(content: Content) -> some View {
        if look.has(area) { content.glassBehind(look.glass, shape, tint ?? look.wash.opacity(0.4)) } else { content.background(plain, in: shape) }
    }
}
private struct Card: ViewModifier {
    var tint: Color?
    @Environment(\.look) private var look
    func body(content: Content) -> some View {
        content.padding(10).modifier(GlassFill(area: .cards, shape: RoundedRectangle(cornerRadius: look.cardRadius), tint: tint, plain: AnyShapeStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.quaternary.opacity(0.5)))))
    }
}
/// Hintergrund von Einstellungen und Konverter.
private struct WindowGlass: ViewModifier {
    let style: PanelStyle
    func body(content: Content) -> some View {
        content.background {
            ZStack {
                if style.has(.windows) { Color.clear.glassEffect(style.glass, in: Rectangle()) }
                Color(nsColor: .windowBackgroundColor).opacity(style.has(.windows) ? style.windowCover : 1)
                if style.has(.windows) { style.wash.opacity(0.5) }
            }
            .ignoresSafeArea()
        }
    }
}
extension View {
    /// Glas als Hintergrund statt um den Inhalt herum: Sonst hellt macOS auch die Farben darin auf, und „Erlauben“ war kaum noch zu lesen.
    func glassBehind<S: Shape>(_ glass: Glass, _ shape: S, _ wash: some ShapeStyle) -> some View {
        background { ZStack { Color.clear.glassEffect(glass, in: shape); shape.fill(wash) } }
    }
    /// Einmal an der Wurzel jedes Fensters, sonst gilt dort das Aussehen ab Werk.
    func glassRoot(_ style: PanelStyle) -> some View { modifier(GlassRoot(style: style)) }
    func windowGlass(_ style: PanelStyle) -> some View { modifier(WindowGlass(style: style)) }
    func prominent() -> some View { modifier(Prominent()) }
    /// Kasten um einen Baustein.
    func card(_ tint: Color? = nil) -> some View { modifier(Card(tint: tint)) }
    func glassFill<S: Shape>(_ area: GlassArea, _ shape: S, tint: Color? = nil, plain: some ShapeStyle) -> some View {
        modifier(GlassFill(area: area, shape: shape, tint: tint, plain: AnyShapeStyle(plain)))
    }
}
extension NSWindow {
    /// Nur ein durchsichtiges Fenster zeigt echtes Glas.
    func glass(_ all: PanelStyle) {
        let style = all.at(.windows)
        let on = style.has(.windows)
        isOpaque = !on
        backgroundColor = on ? .clear : .windowBackgroundColor
        titlebarAppearsTransparent = on
        invalidateShadow()
    }
}

extension GlassPlace {
    var title: String {
        switch self {
        case .notch: return "Dynamic Notch"
        case .menu: return L("Menu", "Menü")
        case .windows: return L("Settings and converter", "Einstellungen und Konverter")
        }
    }
}
extension GlassArea {
    var title: String {
        switch self {
        case .menu: return L("Menu", "Menü")
        case .windows: return L("Settings and converter", "Einstellungen und Konverter")
        case .cards: return L("Cards", "Karten")
        case .buttons: return L("Buttons", "Knöpfe")
        case .displays: return L("Window previews and volume display", "Fenster-Vorschau und Anzeigen am Trackpadrand")
        }
    }
}

/// Die Regler selbst, einmal für alles und einmal je Ort.
private struct GlassControls: View {
    @Binding var g: GlassSet
    var body: some View {
        Picker(L("Glass", "Glas"), selection: $g.clear) { Text(L("Frosted", "Matt")).tag(false); Text(L("Clear", "Klar")).tag(true) }.pickerStyle(.segmented)
        slider(L("Transparency", "Durchsichtigkeit"), $g.transparency)
        slider(L("Corners", "Rundung"), $g.roundness)
        slider(L("Tint", "Farbton"), $g.tintStrength)
        if g.tintStrength > 0 {
            ColorPicker(L("Tint color", "Farbe"), selection: Binding(get: { Color(nsColor: NSColor(hex: g.tintColor) ?? .gray) }, set: { if let new = NSColor($0).hex { g.tintColor = new } }), supportsOpacity: false)
        }
        if g.transparency > 0.8 { Text(L("Very see-through: on a bright background the text can be hard to read.", "Sehr durchsichtig: Vor hellem Hintergrund ist die Schrift dann schwer zu lesen.")).small() }
    }
    private func slider(_ title: String, _ v: Binding<Double>) -> some View {
        LabeledContent(title) {
            HStack { Slider(value: v, in: 0...1).frame(width: 220).labelsHidden().accessibilityLabel(title); Text(Show.percent(v.wrappedValue)).monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing) }
        }
    }
}
private struct AreaToggles: View {
    @Binding var flat: [GlassArea]
    let areas: [GlassArea]
    /// Auf der Seite eines Orts heißt der Schalter für den Ort selbst einfach „Liquid Glass“.
    var place: GlassArea?
    /// Orte mit eigenem Aussehen: Dort gilt der allgemeine Schalter nicht.
    var own: [String: GlassSet] = [:]
    var body: some View {
        ForEach(areas, id: \.self) { a in
            let own = own[a.rawValue] != nil
            Toggle(a == place ? "Liquid Glass" : own ? a.title + L(" (own look, see below)", " (eigenes Aussehen, siehe unten)") : a.title, isOn: Binding(get: { !flat.contains(a) }, set: { on in flat.removeAll { $0 == a }; if !on { flat.append(a) } })).disabled(own)
        }
    }
}

/// Glas für Notch, Menü oder Fenster. Aus: wie überall.
struct PlaceGlass: View {
    @Binding var style: PanelStyle
    let place: GlassPlace
    var body: some View {
        Section(L("Liquid Glass: \(place.title)", "Liquid Glass: \(place.title)")) {
            Toggle(L("Own look here", "Hier eigenes Aussehen"), isOn: Binding(get: { style[place] != nil }, set: { style[place] = $0 ? style.shared : nil }))
            if let now = style[place] {
                let g = Binding(get: { style[place] ?? now }, set: { style[place] = $0 })
                GlassControls(g: g)
                AreaToggles(flat: g.flat, areas: place.areas, place: place == .menu ? .menu : place == .windows ? .windows : nil)
            } else { Text(L("Follows the general settings under “Style and glass”.", "Folgt den allgemeinen Einstellungen unter „Stil und Glas“.")).small() }
            if place == .notch, style.kind == .classic { Text(L("The Classic style keeps the notch matte.", "Im Stil Classic bleibt die Notch matt.")).small() }
        }
    }
}

/// Allgemeines Glas, dazu eigenes je Ort.
struct GlassSettings: View {
    @Binding var style: PanelStyle
    var body: some View {
        Section(L("Liquid Glass: general", "Liquid Glass: allgemein")) {
            GlassControls(g: $style.shared)
            Text(L("Applies everywhere, except where you set an own look below.", "Gilt überall, außer dort, wo du unten ein eigenes Aussehen einstellst.")).small()
        }
        Section(L("Where", "Wo")) {
            AreaToggles(flat: $style.flat, areas: GlassArea.allCases, own: style.own)
            if style.kind == .classic { Text(L("The Classic style keeps the search window, answer window and notch matte.", "Im Stil Classic bleiben Suchfenster, Antwortfenster und Notch matt.")).small() }
            Button(L("Reset Everything", "Alles zurücksetzen")) { style.shared = PanelStyle().shared; style.own = [:] }
        }
        ForEach(GlassPlace.allCases, id: \.self) { PlaceGlass(style: $style, place: $0) }
    }
}
