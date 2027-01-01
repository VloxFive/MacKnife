import SidelightCore
import SwiftUI

/// Einstellungen für die Werte in der Menüleiste.
struct MetricsSettings: View {
    @Binding var config: MetricsConfig

    /// Beispielwerte nur für die Vorschau.
    private static let sample: Readings = {
        var r = Readings()
        r.cpu = 0.42; r.memoryUsed = 0.61; r.memoryTotal = 1
        return r
    }()

    var body: some View {
        Section(L("Menu bar values", "Werte in der Menüleiste")) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(Metric.allCases, id: \.self) { cell($0) }
            }
            if config.shown.contains(.memory) {
                Picker(L("Memory shows", "Arbeitsspeicher zeigt"), selection: $config.memory) {
                    Text(L("Used, in percent", "Belegt, in Prozent")).tag(MetricsConfig.Memory.percent)
                    Text(L("Used, in GB", "Belegt, in GB")).tag(MetricsConfig.Memory.used)
                    Text(L("Available, in GB", "Verfügbar, in GB")).tag(MetricsConfig.Memory.available)
                }
                .disabled(config.style == .bars)
            }
            if config.shown.contains(.disk) {
                Picker(L("Disk shows", "Speicherplatz zeigt"), selection: $config.disk) {
                    Text(L("Used, in percent", "Belegt, in Prozent")).tag(MetricsConfig.Disk.percent)
                    Text(L("Free space", "Freier Platz")).tag(MetricsConfig.Disk.free)
                }
                .disabled(config.style == .bars)
            }
            if config.shown.contains(.network) {
                Picker(L("Network shows", "Netzwerk zeigt"), selection: $config.network) {
                    Text(L("Download and upload", "Download und Upload")).tag(MetricsConfig.Network.both)
                    Text("Download").tag(MetricsConfig.Network.down)
                    Text("Upload").tag(MetricsConfig.Network.up)
                }
            }
            hint(L("A dash (–) means your Mac does not report this value. The menu bar has limited room: if there are too many values, macOS hides some of them.",
                   "Ein Strich (–) heißt: Dein Mac meldet diesen Wert nicht. In der Menüleiste ist wenig Platz: Bei zu vielen Werten blendet macOS welche aus."))
        }
        Section(L("Usage display", "Darstellung")) {
            HStack(spacing: 12) {
                style(.values, L("Values", "Werte"))
                style(.bars, L("Bars", "Balken"))
            }
            hint(L("Bars apply to CPU, GPU, memory and disk usage. Other readings stay numeric.",
                   "Balken gibt es für CPU, GPU, Arbeitsspeicher und Speicherplatz. Alles andere bleibt eine Zahl."))
            let largest = MetricsImage.largest
            LabeledContent(L("Size", "Größe")) {
                HStack {
                    if largest > 100 {
                        Slider(value: Binding(get: { Double(min(config.size, largest)) }, set: { config.size = Int($0) }), in: 100...Double(largest), step: 5).labelsHidden()
                    }
                    Text("\(min(config.size, largest))%").monospacedDigit().frame(width: 46, alignment: .trailing)
                }
            }
            hint(L("Your menu bar has room for up to \(largest)%. The lowest menu bar of all connected screens decides.",
                   "In deine Menüleiste passen höchstens \(largest) %. Bei mehreren Bildschirmen zählt die niedrigste Menüleiste."))
            color(L("Normal color", "Farbe normal"), \.normal)
            color(L("Medium color", "Farbe mittel"), \.medium)
            color(L("High color", "Farbe hoch"), \.high)
            Stepper(value: Binding(get: { config.mediumFrom }, set: { config.setMedium($0) }), in: 5...95, step: 5) {
                LabeledContent(L("Medium from", "Mittel ab"), value: "\(config.mediumFrom)%")
            }
            Stepper(value: Binding(get: { config.highFrom }, set: { config.setHigh($0) }), in: 10...100, step: 5) {
                LabeledContent(L("High from", "Hoch ab"), value: "\(config.highFrom)%")
            }
            Picker(L("Menu bar spacing", "Abstand in der Menüleiste"), selection: $config.compact) {
                Text("Standard").tag(false)
                Text(L("Compact", "Kompakt")).tag(true)
            }
            .pickerStyle(.segmented)
            Toggle(isOn: $config.hideIcon) {
                Text(L("Hide the app icon while values are shown", "App-Symbol ausblenden, solange Werte angezeigt werden"))
                Text(L("It returns when no values are shown or an update is ready. Click any value to open the overview.",
                       "Es kommt zurück, wenn keine Werte mehr da sind oder ein Update bereitsteht. Ein Klick auf einen Wert öffnet die Übersicht."))
            }
            Toggle(L("Separate values into their own items", "Werte als getrennte Einträge"), isOn: $config.separate)
        }
    }

    private func cell(_ metric: Metric) -> some View {
        let on = config.shown.contains(metric)
        return Button {
            if on { config.shown.remove(metric) } else { config.shown.insert(metric) }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Color.accentColor : .secondary)
                Image(systemName: metric.symbol).frame(width: 18)
                Text(metric.title).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? .primary : .secondary)
            .padding(.horizontal, 9).padding(.vertical, 7)
            .glassFill(.buttons, RoundedRectangle(cornerRadius: 9), tint: on ? .accentColor.opacity(0.3) : nil, plain: on ? AnyShapeStyle(Color.accentColor.opacity(0.18)) : AnyShapeStyle(.quaternary.opacity(0.5)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func style(_ value: MetricsConfig.Style, _ title: String) -> some View {
        let on = config.style == value
        var preview = config
        preview.style = value
        preview.memory = .percent
        return Button { config.style = value } label: {
            VStack(spacing: 8) {
                Image(nsImage: MetricsImage.make([.cpu, .memory], Self.sample, preview, size: min(config.size, MetricsImage.largest, 150)))
                    .frame(maxWidth: .infinity).frame(height: 38)
                    .foregroundStyle(.white)
                    .background(.black, in: RoundedRectangle(cornerRadius: 8))
                    .environment(\.colorScheme, .dark)
                Text(title).fontWeight(on ? .semibold : .regular)
            }
            .padding(8)
            .glassFill(.cards, RoundedRectangle(cornerRadius: 12), tint: on ? .accentColor.opacity(0.25) : nil, plain: on ? AnyShapeStyle(Color.accentColor.opacity(0.15)) : AnyShapeStyle(.quaternary.opacity(0.5)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(on ? Color.accentColor : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func color(_ title: String, _ key: WritableKeyPath<MetricsConfig, String>) -> some View {
        ColorPicker(title, selection: Binding(get: { Color(nsColor: NSColor(hex: config[keyPath: key]) ?? .gray) },
                                              set: { if let hex = NSColor($0).hex { config[keyPath: key] = hex } }), supportsOpacity: false)
    }
    private func hint(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
