import SidelightCore
import SwiftUI

/// Ein Baustein als Kachel, wenn in der Notch alles nebeneinander steht. Alle sind gleich hoch. Was nicht hineinpasst, lässt sich in der Kachel blättern.
struct NotchTile: View {
    let n: NotchModule, hub: Hub
    @ObservedObject var layout: Layout
    let activities: [Activity]
    private var small: Bool { layout.isSmall(n) }
    /// Ohne den Rand der Karte.
    private var inner: CGFloat { layout.notchTile - 20 }

    var body: some View {
        content
            .frame(width: layout.tileWidth(n) - 20, height: inner, alignment: .topLeading)
            .clipped()
            .card()
            .environment(\.tile, true).environment(\.narrow, small)
    }
    @ViewBuilder private var content: some View {
        switch n {
        case .media: MediaTile(m: hub.media, small: small, height: inner)
        case .activities: scroll { VStack(alignment: .leading, spacing: 9) { ForEach(activities) { ActivityRow(a: $0) } } }
        case .calendar: AgendaView(m: hub.agenda, layout: hub.layout)
        case .terminal: TerminalView(m: hub.terminal)
        case .ai: LimitsTile(m: hub.agents, settings: { hub.settings(.ai) })
        case .keepAwake: scroll { KeepAwakeView(m: hub.awake, layout: layout, flat: true) }
        case .files: DropView(m: hub.converter, open: hub.openConverter)
        case .clipboard: titled { ClipsView(m: hub.clips, rows: max(2, Int((inner - 56) / 32))) }
        case .mixer: titled { ScrollView { MixerView(m: hub.mixer) }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.never) }
        case .stats: StatsTile(r: hub.readings, config: hub.metrics, small: small)
        case .timers: TimersTile(m: hub.timers)
        case .tools: ToolsTile(hub: hub)
        }
    }
    private func scroll(_ v: () -> some View) -> some View { ScrollView { v().frame(maxWidth: .infinity, alignment: .leading) }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.never) }
    private func titled(_ v: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 7) { TileTitle(n: n); scroll(v) }
    }
}
private struct TileTitle: View {
    let n: NotchModule
    var body: some View { Label(n.title, systemImage: n.symbol).font(.callout.weight(.medium)).lineLimit(1) }
}

/// Breit: großes Cover links. Schmal: Cover füllt die Kachel, Titel und Tasten liegen darauf.
private struct MediaTile: View {
    @ObservedObject var m: NowPlaying
    let small: Bool, height: CGFloat
    var body: some View {
        if let s = m.song {
            if small {
                VStack(spacing: 6) {
                    cover(max(40, height - 72))
                    VStack(spacing: 1) { title(s) }.multilineTextAlignment(.center)
                    MediaControls(m: m, playing: s.playing, spacing: 18)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 12) {
                    cover(min(height, 150))
                    VStack(alignment: .leading, spacing: 3) {
                        Spacer(minLength: 0)
                        title(s, lines: 3)
                        Spacer(minLength: 0)
                        MediaControls(m: m, playing: s.playing, spacing: 14)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
            }
        }
    }
    private func cover(_ side: CGFloat) -> some View {
        Group {
            if let art = m.art { Image(nsImage: art).resizable().scaledToFill() } else { Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.secondary) }
        }
        .frame(width: side, height: side).background(.quaternary).clipShape(RoundedRectangle(cornerRadius: 10))
    }
    @ViewBuilder private func title(_ s: NowPlaying.Song, lines: Int = 1) -> some View {
        Text(s.title).font(.callout.weight(.semibold)).lineLimit(lines)
        Text(s.artist.isEmpty ? s.app : s.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
    }
}

/// Nur die Balken. Die ausführliche Fassung steht im Menü.
private struct LimitsTile: View {
    @ObservedObject var m: Agents
    let settings: () -> Void
    var body: some View {
        let known = m.usage.filter { !$0.limits.isEmpty }
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                TileTitle(n: .ai)
                Spacer(minLength: 0)
                if m.connected.isEmpty { icon("hand.raised", L("Answer AI questions here …", "KI-Fragen hier beantworten …"), settings) }
                icon("arrow.clockwise", L("Refresh", "Aktualisieren")) { m.refreshUsage(force: true) }.disabled(m.loading)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(m.sessions.filter(\.working).prefix(2)) { s in
                        HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(s.project).font(.caption).lineLimit(1) }
                    }
                    ForEach(known) { u in
                        if known.count > 1 { Text(u.title).font(.caption.weight(.semibold)) }
                        ForEach(u.limits) { l in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack { Text(l.name).lineLimit(1); Spacer(minLength: 4); Text(Show.percent(l.used)).monospacedDigit().fontWeight(.semibold) }.font(.callout)
                                Meter(share: l.used, color: l.used >= 0.9 ? .red : l.used >= 0.7 ? .orange : .green)
                                if let reset = l.reset { Text(L("Starts again \(reset)", "Beginnt neu: \(reset)")).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8) }
                            }
                        }
                    }
                    if known.isEmpty { Text(m.loading ? L("Loading limits …", "Lade Limits …") : L("No limits known yet.", "Noch keine Limits bekannt.")).small() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
        }
        .onAppear { m.refreshUsage() }
    }
    private func icon(_ symbol: String, _ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: symbol).font(.caption) }.buttonStyle(.borderless).help(title).accessibilityLabel(title)
    }
}

/// Vier Ringe statt vier Kästen.
private struct StatsTile: View {
    let r: Readings, config: MetricsConfig, small: Bool
    var body: some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            GridRow { ring(.cpu, r.cpu); ring(.gpu, r.gpu) }
            GridRow { ring(.memory, r.memory); ring(.disk, r.disk) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func ring(_ metric: Metric, _ share: Double?) -> some View {
        VStack(spacing: 4) {
            ZStack {
                Ring(share: share ?? 0, color: Color(nsColor: share.flatMap { NSColor(hex: config.color($0)) } ?? .controlAccentColor))
                Text(share.map(Show.percent) ?? Readings.missing).font(.system(size: 10, weight: .semibold)).monospacedDigit().minimumScaleFactor(0.7).padding(4)
            }
            .frame(maxWidth: 52, maxHeight: 52).aspectRatio(1, contentMode: .fit)
            Text(metric.short).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityElement(children: .combine).accessibilityLabel(metric.title)
    }
}

private struct TimersTile: View {
    @ObservedObject var m: Timers
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            TileTitle(n: .timers)
            if !m.entries.isEmpty {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(m.entries) { t in
                            HStack {
                                TimelineView(.periodic(from: .now, by: 1)) { c in Text(KeepAwakePlan.left(t.end.timeIntervalSince(c.date))).font(.title3.weight(.semibold)).monospacedDigit() }
                                Spacer(minLength: 0)
                                Button { m.cancel(id: t.id) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel(L("Stop timer", "Timer stoppen"))
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach([[1, 5], [10, 25]], id: \.self) { row in
                    GridRow {
                        ForEach(row, id: \.self) { min in
                            TileButton(run: { _ = m.start(seconds: min * 60) }, height: m.entries.isEmpty ? nil : 26) { Text("\(min)m").font(.callout.weight(.semibold)) }
                                .accessibilityLabel(L("Timer for \(min) minutes", "Timer für \(min) Minuten"))
                        }
                    }
                }
            }
            .frame(maxHeight: m.entries.isEmpty ? .infinity : nil)
        }
    }
}

private struct ToolsTile: View {
    let hub: Hub
    var body: some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            GridRow { tool("text.cursor", L("Command", "Befehl"), hub.command); tool("moon.zzz", "Fake Sleep", hub.fakeSleep) }
            GridRow { tool("bubbles.and.sparkles", L("Cleaning", "Putzen"), hub.clean); tool("list.bullet.rectangle", L("Log", "Protokoll"), hub.log) }
        }
    }
    private func tool(_ symbol: String, _ title: String, _ run: @escaping () -> Void) -> some View {
        TileButton(run: run) { VStack(spacing: 4) { Image(systemName: symbol).font(.title3).frame(height: 20); Text(title).font(.caption).lineLimit(1).minimumScaleFactor(0.7) }.padding(.horizontal, 2) }
    }
}
private struct TileButton<V: View>: View {
    let run: () -> Void
    var height: CGFloat?
    @ViewBuilder let label: () -> V
    var body: some View {
        Button(action: run) { label().frame(maxWidth: .infinity, maxHeight: .infinity).frame(height: height).glassFill(.buttons, RoundedRectangle(cornerRadius: 8), tint: .primary.opacity(0.07), plain: .quaternary).contentShape(RoundedRectangle(cornerRadius: 8)) }.buttonStyle(.plain)
    }
}
