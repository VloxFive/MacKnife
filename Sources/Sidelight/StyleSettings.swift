import SidelightCore
import SwiftUI

/// Kleines Abbild des Suchfensters.
struct StylePreview: View {
    let style: PanelStyle
    var large = false
    @Environment(\.colorScheme) private var system

    var body: some View {
        let scale: CGFloat = large ? 1 : 0.24
        let size = style.inputSize, shape = RoundedRectangle(cornerRadius: style.radius * scale)
        HStack(spacing: 12 * scale) {
            if style.kind == .classic { Image(systemName: "magnifyingglass").foregroundStyle(.secondary) }
            Text(style.kind == .classic ? L("Search", "Suchen") : L("Search or ask", "Suchen oder fragen")).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Image(systemName: "mic.fill").foregroundStyle(.secondary)
        }
        .font(.system(size: max(8, 22 * scale), weight: style.kind == .classic ? .light : .regular))
        .lineLimit(1)
        .padding(.horizontal, (style.kind == .classic ? 16 : 26) * scale)
        .frame(width: size.width * scale, height: size.height * scale)
        .background { background(shape) }
        .overlay(shape.strokeBorder(.white.opacity(style.kind == .classic ? 0.15 : 0.25), lineWidth: large ? 1 : 0.5))
        .environment(\.colorScheme, style.darkText.map { $0 ? .light : .dark } ?? system)
    }
    @ViewBuilder private func background(_ shape: RoundedRectangle) -> some View {
        if let stops = style.stops {
            shape.fill(LinearGradient(colors: [Color(nsColor: stops.top.nsColor), Color(nsColor: stops.bottom.nsColor)], startPoint: .top, endPoint: .bottom))
        } else {
            shape.fill(system == .dark ? Color(white: 0.17) : Color(white: 0.95))
        }
    }
}

struct StyleSettings: View {
    @Binding var style: PanelStyle

    var body: some View {
        Section(L("Search window style", "Aussehen des Suchfensters")) {
            HStack(spacing: 10) {
                choice(.black, L("Black gradient", "Schwarzer Verlauf"))
                choice(.gradient, L("Own gradient", "Eigener Verlauf"))
                choice(.classic, "Classic")
            }
            if style.kind == .gradient {
                stop(L("Top", "Oben"), $style.top, $style.topOpacity)
                stop(L("Bottom", "Unten"), $style.bottom, $style.bottomOpacity)
                HStack {
                    ForEach(Self.presets, id: \.self) { hex in
                        Button { style.top = hex; style.bottom = hex } label: {
                            Circle().fill(LinearGradient(colors: [Color(nsColor: NSColor(hex: hex) ?? .gray), Color(nsColor: NSColor(hex: hex) ?? .gray).opacity(0.25)], startPoint: .top, endPoint: .bottom))
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain).accessibilityLabel(hex)
                    }
                    Spacer()
                    Text(L("Quick colors", "Schnellfarben")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(style.kind == .classic
                 ? L("Matte and flat like Spotlight before the glass design. Follows the light or dark mode of your Mac.", "Matt und flach wie Spotlight vor dem Glas-Design. Richtet sich nach dem hellen oder dunklen Modus deines Macs.")
                 : L("Also applies to the answer window. Text switches between white and black so it stays readable.", "Gilt auch für das Antwortfenster. Die Schrift wechselt zwischen Weiß und Schwarz, damit sie lesbar bleibt."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private static let presets = ["#D70015", "#FF7A00", "#FFD60A", "#1FA74A", "#0A6CFF", "#7A2BF0", "#FF2D8A"]

    private func choice(_ kind: PanelStyle.Kind, _ title: String) -> some View {
        let on = style.kind == kind
        var preview = style
        preview.kind = kind
        return Button { style.kind = kind } label: {
            VStack(spacing: 8) {
                StylePreview(style: preview).frame(maxWidth: .infinity).frame(height: 34)
                Text(title).font(.callout).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(on ? Color.accentColor : .primary)
            }
            .padding(.vertical, 8).padding(.horizontal, 2)
            .background(on ? AnyShapeStyle(Color.accentColor.opacity(0.15)) : AnyShapeStyle(.quaternary.opacity(0.5)), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(on ? Color.accentColor : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func stop(_ title: String, _ hex: Binding<String>, _ opacity: Binding<Double>) -> some View {
        HStack {
            ColorPicker(title, selection: Binding(get: { Color(nsColor: NSColor(hex: hex.wrappedValue) ?? .gray) },
                                                  set: { if let new = NSColor($0).hex { hex.wrappedValue = new } }), supportsOpacity: false)
            Slider(value: opacity, in: 0...1).frame(width: 150).accessibilityLabel(L("Opacity", "Deckkraft"))
            Text(Show.percent(opacity.wrappedValue)).monospacedDigit().frame(width: 44, alignment: .trailing)
        }
    }
}

/// Gilt für Suchfenster, Antwortfenster und Notch, damit alle gleich aussehen.
struct GlassSettings: View {
    @Binding var style: PanelStyle
    var body: some View {
        Section(L("Transparency", "Durchsichtigkeit")) {
            HStack(spacing: 10) {
                Text(L("Solid", "Deckend")).font(.callout).foregroundStyle(.secondary)
                Slider(value: $style.transparency, in: 0...1).labelsHidden().accessibilityLabel(L("Transparency", "Durchsichtigkeit"))
                Text(L("See-through", "Durchsichtig")).font(.callout).foregroundStyle(.secondary)
                Button { style.transparency = 0.5 } label: { Image(systemName: "arrow.counterclockwise") }.buttonStyle(.borderless).disabled(style.transparency == 0.5)
                    .help(L("Back to normal", "Zurück auf normal")).accessibilityLabel(L("Back to normal", "Zurück auf normal"))
            }
            if style.kind != .classic {
                Picker("Liquid Glass", selection: $style.clearGlass) { Text(L("Frosted", "Matt")).tag(false); Text(L("Clear", "Klar")).tag(true) }.pickerStyle(.segmented)
            }
            Text(style.transparency > 0.8 ? L("Very see-through: on a bright background the text can be hard to read.", "Sehr durchsichtig: Vor hellem Hintergrund ist die Schrift dann schwer zu lesen.")
                 : L("Applies to the search window, the answer window and the notch.", "Gilt für Suchfenster, Antwortfenster und Notch.")).small()
        }
    }
}
