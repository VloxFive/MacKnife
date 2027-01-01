import SidelightCore
import SwiftUI

/// Kleines Abbild der Notch zum Anfassen: Bausteine verschieben, schmal oder breit machen, weglassen und die Breite ziehen.
struct NotchEditor: View {
    @MainActor final class Model: ObservableObject {
        @Published var dragged: NotchModule?
        @Published var finger = CGPoint.zero
        var grip = CGSize.zero
        /// Zuletzt getauscht. Erst wieder tauschen, wenn der Zeiger dort weg war, sonst flackern verschieden große Bausteine hin und her.
        var last: NotchModule?
        var startWidth: Double?
    }
    @ObservedObject var layout: Layout
    let style: PanelStyle
    @StateObject private var m = Model()
    private static let space = "notchEditor", stage: CGFloat = 540, row: CGFloat = 42, bar: CGFloat = 20, pad: CGFloat = 8, gap: CGFloat = 6

    /// Kacheln im Abbild so hoch, wie es der Regler vorgibt.
    private var column: CGFloat { 84 + (layout.notchTile - NotchPlan.tiles.lowerBound) * 0.45 }
    private var shown: [NotchModule] { layout.notch.visible(NotchModule.self) }
    private var scale: CGFloat { layout.notchHorizontal ? (Self.stage - 20 - least) / (NotchPlan.wide.upperBound - NotchPlan.wide.lowerBound) : Self.stage / 760 }
    /// Nebeneinander maßstäblich wären die Kacheln zu schmal für ihre Knöpfe. Deshalb beginnt das Abbild bei der Breite, die sie brauchen.
    private var least: CGFloat { min(480, CGFloat(shown.count) * (52 + Self.gap) + Self.pad * 2) }
    private var width: CGFloat {
        guard layout.notchHorizontal else { return layout.notchWidth * scale }
        return least + max(0, NotchPlan.width(shown.map(layout.tileWidth), limit: layout.notchWide) - NotchPlan.wide.lowerBound) * scale
    }

    /// Lage jedes Bausteins, nach denselben Regeln wie in der echten Notch.
    private var frames: [NotchModule: CGRect] {
        var all: [NotchModule: CGRect] = [:]
        let inner = width - Self.pad * 2
        if layout.notchHorizontal {
            // Mehr Spalten als Platz: im Abbild zusammenrücken, in der Notch lässt es sich schieben.
            let wish = shown.map(layout.tileWidth), sum = wish.reduce(0, +)
            let free = inner - Self.gap * CGFloat(max(0, shown.count - 1))
            var x = Self.pad
            for (n, w) in zip(shown, wish) { let real = free * w / max(1, sum); all[n] = CGRect(x: x, y: Self.bar + Self.pad, width: real, height: column); x += real + Self.gap }
        } else {
            var y = Self.bar + Self.pad
            for row in NotchPlan.rows(shown, small: layout.isSmall) {
                let w = (inner - Self.gap * CGFloat(row.count - 1)) / CGFloat(row.count)
                for (i, n) in row.enumerated() { all[n] = CGRect(x: Self.pad + CGFloat(i) * (w + Self.gap), y: y, width: w, height: Self.row) }
                y += Self.row + Self.gap
            }
        }
        return all
    }

    var body: some View {
        let frames = frames, height = max(Self.bar + Self.pad * 2 + Self.row, (frames.values.map(\.maxY).max() ?? 0) + Self.pad)
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .top) {
                LinearGradient(colors: [.indigo, .purple, .orange], startPoint: .topLeading, endPoint: .bottomTrailing)
                ZStack(alignment: .topLeading) {
                    surface
                    ForEach(shown, id: \.self) { n in
                        if let f = frames[n] { tile(n, f, frames) }
                    }
                }
                .frame(width: width, height: height)
                .overlay(alignment: .trailing) { grip }
                .coordinateSpace(.named(Self.space))
            }
            .frame(maxWidth: .infinity).frame(height: height + 26)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .animation(.spring(response: 0.34, dampingFraction: 0.82), value: layout.notch)
            .animation(.spring(response: 0.34, dampingFraction: 0.82), value: layout.notchSmall)
            .animation(.spring(response: 0.34, dampingFraction: 0.82), value: layout.notchHorizontal)
            Text(L("Drag to rearrange. The arrows make a tile narrow or wide, the X removes it. Drag the right edge to change the width.",
                   "Ziehen ordnet um. Die Pfeile machen einen Baustein schmal oder breit, das X nimmt ihn heraus. Am rechten Rand ziehst du die Breite.")).small()
            let hidden = layout.notch.all(NotchModule.self).filter { !layout.notch.isVisible($0) }
            if !hidden.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(hidden, id: \.self) { n in
                        Button { layout.notch.show(n, true) } label: {
                            Label(n.title, systemImage: "plus.circle.fill").font(.callout).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 9).padding(.vertical, 6).glassFill(.buttons, Capsule(), plain: .quaternary.opacity(0.6)).contentShape(Capsule())
                        }
                        .buttonStyle(.plain).accessibilityLabel(L("Add \(n.title)", "\(n.title) hinzufügen"))
                    }
                }
            }
        }
    }

    private var surface: some View {
        let shape = NotchShape(ear: 0, top: 0, bottom: 14)
        return VStack(spacing: 0) {
            Color.black.frame(height: Self.bar)
            if let stops = style.stops { LinearGradient(colors: [.black, Color(nsColor: stops.top.nsColor), Color(nsColor: stops.bottom.nsColor)], startPoint: .top, endPoint: .bottom) }
            else { Color(nsColor: .windowBackgroundColor) }
        }
        .clipShape(shape).glassEffect(style.glass, in: shape)
    }
    private var grip: some View {
        Capsule().fill(.white.opacity(0.85)).frame(width: 5, height: 34).padding(.horizontal, 5).contentShape(Rectangle()).offset(x: 9)
            .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { g in
                let horizontal = layout.notchHorizontal, start = m.startWidth ?? (horizontal ? layout.notchWide : layout.notchWidth)
                m.startWidth = start
                // Sie wächst nach beiden Seiten, deshalb doppelt.
                let wish = start + g.translation.width * 2 / scale, range = horizontal ? NotchPlan.wide : NotchPlan.widths
                let value = min(range.upperBound, max(range.lowerBound, (wish / 10).rounded() * 10))
                if horizontal { layout.notchWide = value } else { layout.notchWidth = value }
            }.onEnded { _ in m.startWidth = nil })
            .accessibilityHidden(true)
    }

    private func tile(_ n: NotchModule, _ f: CGRect, _ frames: [NotchModule: CGRect]) -> some View {
        let lifted = m.dragged == n, small = layout.isSmall(n), tall = layout.notchHorizontal
        return Group {
            if tall {
                VStack(spacing: 5) {
                    Image(systemName: n.symbol).font(.title3)
                    Text(n.title).font(.system(size: 10)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    HStack(spacing: f.width < 56 ? 1 : 8) { buttons(n, small) }
                }
                .padding(.vertical, 8).padding(.horizontal, 3)
            } else {
                HStack(spacing: 7) {
                    Image(systemName: n.symbol).frame(width: 18)
                    Text(n.title).font(.callout).lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength: 0)
                    buttons(n, small)
                }
                .padding(.horizontal, 9)
            }
        }
        .foregroundStyle(.white)
        .frame(width: f.width, height: f.height)
        .background(.black.opacity(lifted ? 0.75 : 0.4), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(lifted ? 0.7 : 0.18)))
        .contentShape(Rectangle())
        .scaleEffect(lifted ? 1.04 : 1).shadow(color: .black.opacity(lifted ? 0.5 : 0), radius: 8, y: 3)
        .position(lifted ? CGPoint(x: m.finger.x - m.grip.width, y: m.finger.y - m.grip.height) : CGPoint(x: f.midX, y: f.midY))
        .zIndex(lifted ? 1 : 0)
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space)).onChanged { g in
            if m.dragged == nil { m.dragged = n; m.grip = CGSize(width: g.startLocation.x - f.midX, height: g.startLocation.y - f.midY) }
            m.finger = g.location
            let over = frames.first { $0.value.contains(g.location) }?.key
            if over == nil || over == n { m.last = nil }
            else if let over, over != m.last { m.last = over; layout.notch.move(NotchModule.self, n, onto: over) }
        }.onEnded { _ in withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { m.dragged = nil }; m.last = nil })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(n.title).accessibilityValue(small ? L("narrow", "schmal") : L("wide", "breit"))
        .accessibilityAction(named: L("Move earlier", "Nach vorne")) { step(n, -1) }
        .accessibilityAction(named: L("Move later", "Nach hinten")) { step(n, 1) }
        .accessibilityAction(named: L("Change size", "Größe ändern")) { resize(n) }
        .accessibilityAction(named: L("Remove", "Herausnehmen")) { layout.notch.show(n, false) }
    }
    @ViewBuilder private func buttons(_ n: NotchModule, _ small: Bool) -> some View {
        Group {
        Button { resize(n) } label: { Image(systemName: small ? "arrow.left.and.right" : "arrow.right.and.line.vertical.and.arrow.left").frame(width: 18, height: 18).contentShape(Rectangle()) }
            .help(small ? L("Make wide", "Breit machen") : L("Make narrow", "Schmal machen"))
        Button { layout.notch.show(n, false) } label: { Image(systemName: "xmark").frame(width: 16, height: 18).contentShape(Rectangle()) }.help(L("Remove", "Herausnehmen"))
        }
        .buttonStyle(.plain).font(.system(size: 10, weight: .semibold)).opacity(0.8)
    }
    private func resize(_ n: NotchModule) { if layout.isSmall(n) { layout.notchSmall.remove(n.rawValue) } else { layout.notchSmall.insert(n.rawValue) } }
    private func step(_ n: NotchModule, _ by: Int) {
        guard let i = shown.firstIndex(of: n), shown.indices.contains(i + by) else { return }
        layout.notch.move(NotchModule.self, n, onto: shown[i + by])
    }
}
