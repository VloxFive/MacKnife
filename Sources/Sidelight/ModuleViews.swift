import AppKit
import SidelightCore
import SwiftUI
import UniformTypeIdentifiers

extension View {
    /// Grauer Kasten um einen Baustein.
    func card() -> some View { padding(10).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12)) }
    func small() -> some View { font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

/// Zeile, die einen Baustein auf- und zuklappt.
struct Foldable<Content: View, Extra: View>: View {
    @ObservedObject var layout: Layout
    let key: String, title: String, symbol: String
    var tint: Color = .secondary
    /// Kurzfassung rechts, solange es zugeklappt ist.
    var summary = ""
    @ViewBuilder var extra: () -> Extra
    @ViewBuilder var content: () -> Content

    var body: some View {
        let open = layout.open.contains(key)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button { layout.toggle(key) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: symbol).frame(width: 18).foregroundStyle(tint)
                        Text(title).font(.callout.weight(.medium)).lineLimit(1)
                        Spacer(minLength: 6)
                        if !open, !summary.isEmpty { Text(summary).font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(1) }
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(open ? L("open", "aufgeklappt") : L("closed", "zugeklappt"))
                extra()
            }
            if open { content() }
        }
        .card()
    }
}
extension Foldable where Extra == EmptyView {
    init(layout: Layout, key: String, title: String, symbol: String, tint: Color = .secondary, summary: String = "", @ViewBuilder content: @escaping () -> Content) {
        self.init(layout: layout, key: key, title: title, symbol: symbol, tint: tint, summary: summary, extra: { EmptyView() }, content: content)
    }
}

// MARK: - Werte

struct GaugeGrid: View {
    let r: Readings, config: MetricsConfig
    var body: some View {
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
    }
    private func pair(_ a: Double?, _ b: Double?, _ show: (Double) -> String) -> String? {
        a.flatMap { a in b.map { L("\(show(a)) of \(show($0))", "\(show(a)) von \(show($0))") } }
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
            Meter(share: share, color: Color(nsColor: share.flatMap { NSColor(hex: config.color($0)) } ?? .controlAccentColor))
            Text(note ?? " ").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}
struct Meter: View {
    let share: Double?, color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                if let share { Capsule().fill(color).frame(width: max(5, g.size.width * min(1, share))) }
            }
        }
        .frame(height: 5)
    }
}

/// Alle Werte ohne Balken: Akku, Strom, Lüfter, Netzwerk, Geräte.
struct DetailRows: View {
    let r: Readings
    private func text(_ metric: Metric) -> String { r.text(metric).joined(separator: "  ") }
    var body: some View {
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
    }
    private func batteryNote(_ b: Readings.Battery) -> String {
        if b.charging { return b.minutes.map { L(", full in \(Show.minutes($0)) h", ", voll in \(Show.minutes($0)) Std.") } ?? L(", charging", ", lädt") }
        if b.plugged { return L(", plugged in", ", am Netz") }
        return b.minutes.map { L(", \(Show.minutes($0)) h left", ", noch \(Show.minutes($0)) Std.") } ?? L(", calculating …", ", wird berechnet …")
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
}

struct SpeedView: View {
    @ObservedObject var speed: SpeedTest
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(L("Internet speed", "Internet-Geschwindigkeit"), systemImage: "gauge.with.needle").font(.callout.weight(.medium))
                Spacer()
                if speed.state == .running { ProgressView().controlSize(.small); Button(L("Cancel", "Abbrechen")) { speed.cancel() } }
                else { Button(L("Test", "Testen")) { speed.start() }.help(Self.about) }
            }
            switch speed.state {
            case .idle: EmptyView()
            case .running: Text(Self.about).small()
            case .failed: Text(L("No result. Is the Mac online?", "Kein Ergebnis. Ist der Mac online?")).small()
            case .done(let result):
                HStack(spacing: 16) {
                    value("↓", result.down); value("↑", result.up)
                    if let ping = result.ping { Text("\(Int(ping.rounded())) ms").monospacedDigit().foregroundStyle(.secondary) }
                }
                Text(L("Used \(Show.number(result.bytes / 1e6, 0)) MB. Upload and download are measured at the same time.",
                       "Verbraucht: \(Show.number(result.bytes / 1e6, 0)) MB. Upload und Download werden gleichzeitig gemessen.")).small()
            }
        }
    }
    static var about: String {
        L("Takes about \(SpeedTest.seconds) seconds and measures against Apple’s servers. A fast connection can use several hundred MB, so be careful on a hotspot.",
          "Dauert etwa \(SpeedTest.seconds) Sekunden und misst gegen Server von Apple. Bei schnellem Internet können das mehrere hundert MB sein, also Vorsicht im Hotspot.")
    }
    private func value(_ arrow: String, _ value: Double) -> some View {
        Text("\(arrow) \(Show.number(value, value < 10 ? 1 : 0)) Mbit/s").font(.title3.weight(.semibold)).monospacedDigit()
    }
}

// MARK: - Keep Awake

struct KeepAwakeView: View {
    @ObservedObject var m: KeepAwake
    @ObservedObject var layout: Layout
    /// In der Notch ohne Untermenü.
    var flat = false
    @Environment(\.tile) private var tile

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: m.active ? "cup.and.saucer.fill" : "cup.and.saucer").frame(width: 18).foregroundStyle(m.active ? .orange : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Keep Awake").font(.callout.weight(.medium))
                    TimelineView(.periodic(from: .now, by: 1)) { c in Text(status(c.date)).font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 6)
                Toggle("Keep Awake", isOn: Binding(get: { m.active }, set: { $0 ? m.start(.forever) : m.stop() })).toggleStyle(.switch).controlSize(.small).labelsHidden()
            }
            if flat { chips } else {
                Button { layout.toggle("awakeOptions") } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).rotationEffect(.degrees(layout.open.contains("awakeOptions") ? 90 : 0)).frame(width: 18)
                        Text(L("Options", "Optionen")).font(.callout)
                        Spacer()
                    }
                    .foregroundStyle(.secondary).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if layout.open.contains("awakeOptions") {
                    chips
                    HStack {
                        Text(L("Keep the screen on too", "Auch den Bildschirm anlassen")).font(.callout)
                        Spacer()
                        Toggle(L("Keep the screen on too", "Auch den Bildschirm anlassen"), isOn: $m.display).toggleStyle(.switch).controlSize(.small).labelsHidden()
                    }
                }
            }
            if LidSleep.hasLid, !flat {
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("Keep going with the lid closed", "Auch zugeklappt weiterlaufen")).font(.callout)
                        Text(L("Applied whenever “Keep Awake” is active", "Gilt, solange „Keep Awake“ an ist")).small()
                    }
                    Spacer()
                    Toggle(L("Keep going with the lid closed", "Auch zugeklappt weiterlaufen"), isOn: $m.lid).toggleStyle(.switch).controlSize(.small).labelsHidden()
                }
            }
            if !m.note.isEmpty { Text(m.note).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        }
    }
    private func status(_ now: Date) -> String {
        guard m.active else { return L("The Mac follows its normal energy rules", "Der Mac schläft wie gewohnt") }
        guard let end = m.end else { return L("On until you turn it off", "An, bis du es ausschaltest") }
        return L("\(KeepAwakePlan.left(end.timeIntervalSince(now))) left, until \(AppLanguage.time(end))", "Noch \(KeepAwakePlan.left(end.timeIntervalSince(now))), bis \(AppLanguage.time(end))")
    }
    private var chips: some View {
        VStack(alignment: .leading, spacing: 6) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(AwakeDuration.choices, id: \.self) { d in
                    let on = m.active && m.chosen == d
                    chip(on: on) { on ? m.stop() : m.start(d) } label: { Text(d.title) }
                        .accessibilityLabel(d == .forever ? L("No end", "Ohne Ende") : d.title)
                }
                let on = m.active && m.end != nil && m.chosen == nil
                chip(on: on) { if on { m.stop() } else { m.pickingTime.toggle() } } label: { Label(L("Until…", "Bis …"), systemImage: "clock").labelStyle(.titleAndIcon) }
            }
            if m.pickingTime {
                HStack {
                    DatePicker(L("Until", "Bis"), selection: $m.until, displayedComponents: .hourAndMinute).datePickerStyle(.field).font(.callout)
                    Spacer()
                    Button(L("Start", "Starten"), action: m.startUntilTime)
                }
            }
            if !tile { Text(L("Click a chip to start. Click it again to stop.", "Klick auf eine Dauer startet, noch ein Klick beendet.")).small() }
        }
    }
    private func chip<V: View>(on: Bool, _ run: @escaping () -> Void, @ViewBuilder label: () -> V) -> some View {
        Button(action: run) {
            label().font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity).frame(height: tile ? max(26, (layout.notchTile - 74) / 2) : 26)
                .foregroundStyle(on ? .white : .primary)
                .background(on ? AnyShapeStyle(.orange) : AnyShapeStyle(.quaternary), in: RoundedRectangle(cornerRadius: tile ? 9 : 13)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Kopierverlauf

struct ClipsView: View {
    @ObservedObject var m: ClipStore
    var rows = 6
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !m.on, m.history.clips.isEmpty {
                Text(L("Remembers what you copy, only on this Mac. Passwords that are marked as confidential are skipped.",
                       "Merkt sich, was du kopierst, nur auf diesem Mac. Als vertraulich markierte Passwörter werden ausgelassen.")).small()
                Button(L("Turn On", "Einschalten")) { m.on = true }.buttonStyle(.borderedProminent).controlSize(.small)
            } else {
                HStack(spacing: 6) {
                    TextField(L("Search", "Suchen"), text: $m.query).textFieldStyle(.roundedBorder).controlSize(.small)
                    Button { m.askClear.toggle() } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help(L("Clear history", "Verlauf löschen")).accessibilityLabel(L("Clear history", "Verlauf löschen"))
                        .disabled(m.history.clips.isEmpty)
                }
                if m.askClear {
                    HStack {
                        Text(L("Delete everything?", "Alles löschen?")).font(.callout)
                        Spacer()
                        Button(L("Keep Pinned", "Angeheftete behalten")) { m.clear(keepPinned: true); m.askClear = false }.controlSize(.small)
                        Button(L("All", "Alles"), role: .destructive) { m.clear(keepPinned: false); m.askClear = false }.controlSize(.small)
                    }
                }
                let found = m.history.search(m.query)
                if found.isEmpty { Text(m.query.isEmpty ? L("Nothing copied yet.", "Noch nichts kopiert.") : L("Nothing found.", "Nichts gefunden.")).small() }
                // Feste Höhe, damit das Fenster beim Blättern nicht springt.
                ScrollView {
                    LazyVStack(spacing: 2) { ForEach(found) { ClipRow(m: m, clip: $0) } }
                }
                .frame(height: min(CGFloat(rows) * 32, CGFloat(found.count) * 32 + CGFloat(found.filter { $0.kind == .image }.count) * 18))
                if !m.on { HStack { Text(L("Paused", "Angehalten")).small(); Spacer(); Button(L("Turn On", "Einschalten")) { m.on = true }.controlSize(.small) } }
            }
            if !m.problem.isEmpty { Text(m.problem).small() }
        }
    }
}
private struct ClipRow: View {
    @ObservedObject var m: ClipStore
    let clip: Clip
    var body: some View {
        HStack(spacing: 6) {
            Button { m.copy(clip) } label: {
                HStack(spacing: 7) {
                    Image(systemName: m.copied == clip.id ? "checkmark.circle.fill" : clip.kind == .image ? "photo" : clip.kind == .files ? "doc" : "text.alignleft")
                        .foregroundStyle(m.copied == clip.id ? .green : .secondary).frame(width: 16)
                    if clip.kind == .image, let image = m.thumbnail(clip) { Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: 120, maxHeight: 40).clipShape(RoundedRectangle(cornerRadius: 4)) }
                    else { Text(clip.preview).font(.callout).lineLimit(1).truncationMode(.tail) }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(clip.kind == .text ? String(clip.text.prefix(600)) : clip.app ?? "")
            Button { m.pin(clip) } label: { Image(systemName: clip.pinned ? "pin.fill" : "pin") }.buttonStyle(.borderless).foregroundStyle(clip.pinned ? .orange : .secondary)
                .accessibilityLabel(L("Pin", "Anheften"))
            Button { m.remove(clip) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).foregroundStyle(.secondary).accessibilityLabel(L("Delete", "Löschen"))
        }
        .font(.caption).padding(.horizontal, 6).padding(.vertical, 2).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
    }
}

// MARK: - Mixer

/// Schmale Bausteine in der Notch stellen untereinander, was sonst nebeneinander steht.
private struct NarrowKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var narrow: Bool { get { self[NarrowKey.self] } set { self[NarrowKey.self] = newValue } } }

/// Kachel in der Notch, wenn alles nebeneinander steht: füllt die Höhe und lässt Erklärungen weg.
private struct TileKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var tile: Bool { get { self[TileKey.self] } set { self[TileKey.self] = newValue } } }

struct MixerView: View {
    @ObservedObject var m: Mixer
    @Environment(\.narrow) private var narrow
    @Environment(\.tile) private var tile
    private var allow: some View { Button(L("Allow …", "Erlauben …"), action: m.ask).buttonStyle(.borderedProminent).controlSize(.small) }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let master = m.master {
                slider(Image(systemName: "speaker.wave.2.fill"), m.device.isEmpty ? L("Output", "Ausgabe") : m.device, Binding(get: { master }, set: { m.setMaster($0) }), 1)
                Divider()
            }
            if m.permission != .allowed {
                // In der niedrigen Kachel steht der Knopf oben, sonst sieht man ihn nicht.
                if tile { allow }
                Text(L("To change single apps, macOS has to let MacKnife route their sound. Nothing is recorded or stored.", "Für einzelne Apps muss macOS erlauben, dass MacKnife deren Ton umleitet. Aufgenommen oder gespeichert wird nichts.")).small()
                if !tile { allow }
            }
            if m.apps.isEmpty { Text(L("No app is playing sound right now.", "Gerade spielt keine App Ton ab.")).small() }
            ForEach(m.apps) { app in
                slider(app.icon.map { Image(nsImage: $0) } ?? Image(systemName: "app"), app.name, Binding(get: { m.volume(app) }, set: { m.set(app, $0) }), Mixer.most)
                    .disabled(m.permission != .allowed).opacity(m.permission == .allowed ? 1 : 0.5)
            }
            if !m.note.isEmpty { Text(m.note).small() }
        }
        .onAppear { m.appear() }.onDisappear { m.disappear() }
    }
    private func slider(_ icon: Image, _ name: String, _ value: Binding<Float>, _ most: Float) -> some View {
        HStack(spacing: 7) {
            icon.resizable().scaledToFit().frame(width: 18, height: 18)
            if narrow {
                VStack(alignment: .leading, spacing: 1) { Text(name).font(.caption).lineLimit(1); Slider(value: value, in: 0...most).controlSize(.small).accessibilityLabel(name) }
            } else {
                Text(name).font(.callout).lineLimit(1).frame(width: 96, alignment: .leading)
                Slider(value: value, in: 0...most).controlSize(.small).accessibilityLabel(name)
            }
            Text("\(Int((value.wrappedValue * 100).rounded()))%").font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
        }
    }
}

// MARK: - KI

struct AgentsView: View {
    @ObservedObject var m: Agents
    var limits = true, requests = true
    var settings: () -> Void = {}
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if requests { ForEach(m.requests) { RequestCard(m: m, r: $0) } }
            ForEach(m.sessions.filter(\.working).prefix(3)) { s in
                HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(L("\(s.service.title) is working in \(s.project)", "\(s.service.title) arbeitet in \(s.project)")).font(.callout).lineLimit(1) }
            }
            if limits {
                ForEach(m.usage) { u in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(u.title).font(.callout.weight(.medium))
                            Spacer()
                            if let at = u.at { Text(L("as of \(AppLanguage.time(at))", "Stand \(AppLanguage.time(at))")).small() }
                        }
                        ForEach(u.limits) { l in
                            HStack { Text(l.name); Spacer(); Text(L("\(Show.percent(l.used)) used", "\(Show.percent(l.used)) verbraucht")).monospacedDigit() }.font(.caption)
                            Meter(share: l.used, color: l.used >= 0.9 ? .red : l.used >= 0.7 ? .orange : .green)
                            if let reset = l.reset { Text(L("Starts again \(reset)", "Beginnt neu: \(reset)")).small() }
                        }
                        if !u.note.isEmpty { Text(u.note).small() }
                    }
                }
                if m.usage.isEmpty { Text(m.loading ? L("Loading limits …", "Lade Limits …") : L("No AI service found. MacKnife shows Claude Code, Codex and your API providers.", "Kein KI-Dienst gefunden. MacKnife zeigt Claude Code, Codex und deine API-Anbieter.")).small() }
                HStack {
                    if m.connected.isEmpty { Button(L("Answer AI questions here …", "KI-Fragen hier beantworten …"), action: settings).controlSize(.small) }
                    Spacer()
                    Button { m.refreshUsage(force: true) } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless).disabled(m.loading).help(L("Refresh", "Aktualisieren")).accessibilityLabel(L("Refresh", "Aktualisieren"))
                }
            } else if m.requests.isEmpty, !m.sessions.contains(where: \.working) {
                Text(L("No open questions.", "Keine offenen Fragen.")).small()
            }
        }
        .onAppear { if limits { m.refreshUsage() } }
    }
}

/// Rückfrage einer KI. Zeigt alles, was freigegeben würde, ungekürzt zum Blättern.
struct RequestCard: View {
    @ObservedObject var m: Agents
    let r: AgentRequest
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
                Text(title).font(.callout.weight(.semibold)).lineLimit(1)
                Spacer()
                Text(r.project).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            switch r.kind {
            case .permission(_, let detail): text(detail, mono: true); buttons(L("Allow", "Erlauben")) { m.allow(r) }
            case .plan(let plan): text(plan, mono: false); buttons(L("Approve Plan", "Plan freigeben")) { m.allow(r) }
            case .questions(let list):
                ForEach(list, id: \.text) { question($0) }
                buttons(L("Send", "Senden"), ready: r.reply(m.answers(r)) != nil) { m.reply(r) }
            }
        }
        .padding(10).background(.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
    }
    private var title: String {
        switch r.kind {
        case .permission(let tool, _): return L("\(r.service.title) wants to use \(tool)", "\(r.service.title) will \(tool) benutzen")
        case .plan: return L("\(r.service.title) has a plan", "\(r.service.title) hat einen Plan")
        case .questions: return L("\(r.service.title) asks", "\(r.service.title) fragt")
        }
    }
    private func text(_ s: String, mono: Bool) -> some View {
        ScrollView { Text(s).font(mono ? .system(.caption, design: .monospaced) : .callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
            .frame(height: min(150, CGFloat(max(1, s.components(separatedBy: "\n").reduce(0) { $0 + 1 + $1.count / 44 })) * 16 + 4))
    }
    private func question(_ q: AgentRequest.Question) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(q.text).font(.callout).fixedSize(horizontal: false, vertical: true)
            ForEach(q.options, id: \.label) { o in
                let on = m.choices[r.id]?[q.text]?.contains(o.label) == true
                Button { m.choose(r, q, o.label) } label: {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: on ? (q.multiple ? "checkmark.square.fill" : "largecircle.fill.circle") : (q.multiple ? "square" : "circle")).foregroundStyle(on ? .orange : .secondary)
                        VStack(alignment: .leading, spacing: 1) { Text(o.label).font(.callout); if !o.detail.isEmpty { Text(o.detail).small() } }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
            TextField(L("Own answer", "Eigene Antwort"), text: Binding(get: { m.typed[r.id]?[q.text] ?? "" }, set: { m.typed[r.id, default: [:]][q.text] = $0 })).textFieldStyle(.roundedBorder).controlSize(.small)
        }
    }
    private func buttons(_ yes: String, ready: Bool = true, _ run: @escaping () -> Void) -> some View {
        HStack {
            Button(L("Decline", "Ablehnen")) { m.deny(r) }
            Button(L("Later", "Später")) { m.later(r) }.help(L("Answer in the AI itself", "In der KI selbst beantworten"))
            Spacer()
            Button(yes, action: run).buttonStyle(.borderedProminent).tint(.orange).disabled(!ready).background(ClickZone(id: r.id))
        }
        .controlSize(.small)
    }
}

// MARK: - Konverter, Timer, Medien

/// Ablage zum Umwandeln. Ein Klick öffnet die Auswahl.
struct DropView: View {
    @ObservedObject var m: Converter
    let open: () -> Void
    /// Das Menü schließt sich, sobald man im Finder etwas anfasst. Dort lässt sich deshalb nichts ablegen.
    var drops = true
    @Environment(\.tile) private var tile
    @Environment(\.narrow) private var narrow
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if m.items.isEmpty {
                Button { m.choose(); if !m.items.isEmpty { open() } } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.2.circlepath").font(.title3)
                        Text(drops ? L("Drop files here or click", "Dateien hier ablegen oder klicken") : L("Choose files …", "Dateien wählen …")).font(.callout)
                        Text(L("Images, video, audio, documents, tables, archives, 3D …", "Bilder, Video, Audio, Dokumente, Tabellen, Archive, 3D …")).small().opacity(narrow && tile ? 0 : 1).frame(maxHeight: narrow && tile ? 0 : nil)
                    }
                    .multilineTextAlignment(.center).padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, maxHeight: tile ? .infinity : nil).padding(.vertical, tile ? 0 : 10)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1, dash: [5])))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                HStack { Text(m.running ? L("Converting …", "Wandle um …") : L("\(m.items.count) files", "\(m.items.count) Dateien")).font(.callout); Spacer(); Button(L("Open", "Öffnen"), action: open).controlSize(.small) }
                ProgressView(value: m.total)
            }
        }
        .acceptsFiles { m.add($0); open() }
    }
}
extension View {
    func acceptsFiles(_ targeted: Binding<Bool>? = nil, _ take: @escaping @MainActor ([URL]) -> Void) -> some View {
        dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            MainActor.assumeIsolated { take(files) }
            return true
        } isTargeted: { targeted?.wrappedValue = $0 }
    }
}

struct TimersView: View {
    @ObservedObject var m: Timers
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ForEach([1, 5, 10, 25], id: \.self) { min in Button("\(min)m") { _ = m.start(seconds: min * 60) }.controlSize(.small).accessibilityLabel(L("Timer for \(min) minutes", "Timer für \(min) Minuten")) }
                Spacer()
                if !m.ringing.isEmpty { Button(L("Stop Alarm", "Alarm aus")) { m.silenceAlarm() }.buttonStyle(.borderedProminent).controlSize(.small) }
            }
            ForEach(m.entries) { t in
                HStack {
                    TimelineView(.periodic(from: .now, by: 1)) { c in Text(KeepAwakePlan.left(t.end.timeIntervalSince(c.date))).font(.callout.weight(.semibold)).monospacedDigit() }
                    Text(Action.duration(t.seconds)).small()
                    Spacer()
                    Button { m.cancel(id: t.id) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel(L("Stop timer", "Timer stoppen"))
                }
            }
        }
    }
}

struct MediaView: View {
    @ObservedObject var m: NowPlaying
    @Environment(\.narrow) private var narrow
    var body: some View {
        if let s = m.song {
            HStack(spacing: 10) {
                Group {
                    if let art = m.art { Image(nsImage: art).resizable().scaledToFill() } else { Image(systemName: "music.note").font(.title2).foregroundStyle(.secondary) }
                }
                .frame(width: 46, height: 46).background(.quaternary).clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(s.artist.isEmpty ? s.app : s.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if !narrow { controls(s) }
            }
            if narrow { controls(s).frame(maxWidth: .infinity) }
        } else { Text(L("Nothing is playing.", "Gerade läuft nichts.")).small() }
        if !m.note.isEmpty { Text(m.note).small() }
    }
    private func controls(_ s: NowPlaying.Song) -> some View { MediaControls(m: m, playing: s.playing, spacing: narrow ? 20 : 12) }
}
struct MediaControls: View {
    let m: NowPlaying, playing: Bool, spacing: CGFloat
    var body: some View {
        HStack(spacing: spacing) {
            control("backward.fill", L("Back", "Zurück")) { m.send(.previous) }
            control(playing ? "pause.fill" : "play.fill", playing ? L("Pause", "Pause") : L("Play", "Abspielen")) { m.send(.toggle) }.font(.title3)
            control("forward.fill", L("Next", "Weiter")) { m.send(.next) }
        }
    }
    private func control(_ symbol: String, _ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: symbol).frame(width: 22, height: 22).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(title)
    }
}

struct ToolsView: View {
    let hub: Hub
    @Environment(\.narrow) private var narrow
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: narrow ? 2 : 4), spacing: 10) {
            tool("text.cursor", L("Command", "Befehl"), hub.command)
            tool("moon.zzz", "Fake Sleep", hub.fakeSleep)
            tool("bubbles.and.sparkles", L("Cleaning", "Putzen"), hub.clean)
            tool("list.bullet.rectangle", L("Log", "Protokoll"), hub.log)
        }
    }
    private func tool(_ symbol: String, _ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 3) { Image(systemName: symbol).font(.title3).frame(height: 20); Text(title).font(.caption).lineLimit(1) }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }
}
