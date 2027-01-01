import CoreGraphics
import Foundation

/// Die vier Ränder des Trackpads.
public enum PadEdge: String, CaseIterable, Codable, Sendable, Identifiable {
    case left, right, top, bottom
    public var id: String { rawValue }
    public var vertical: Bool { self == .left || self == .right }
    public var title: String {
        switch self {
        case .left: return L("Left", "Links")
        case .right: return L("Right", "Rechts")
        case .top: return L("Top", "Oben")
        case .bottom: return L("Bottom", "Unten")
        }
    }
}

public enum EdgeAction: String, CaseIterable, Codable, Sendable, Identifiable {
    case off, volume, display, keyboard
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .off: return L("Off", "Aus")
        case .volume: return L("Volume", "Lautstärke")
        case .display: return L("Screen brightness", "Bildschirmhelligkeit")
        case .keyboard: return L("Keyboard brightness", "Tastaturhelligkeit")
        }
    }
    public var symbol: String {
        switch self {
        case .off: return "circle.slash"
        case .volume: return "speaker.wave.2.fill"
        case .display: return "sun.max.fill"
        case .keyboard: return "light.max"
        }
    }
}

/// Die Fläche an einem Rand: Breite in Millimetern, dazu Anfang und Ende entlang des Randes (0 ist links oder unten, 1 rechts oder oben).
public struct EdgeZone: Codable, Equatable, Sendable {
    public var action: EdgeAction, width: Double, from: Double, to: Double, flipped: Bool
    public init(_ action: EdgeAction, width: Double = 9, from: Double = 0, to: Double = 1, flipped: Bool = false) {
        self.action = action; self.width = width; self.from = from; self.to = to; self.flipped = flipped
    }
    public static let widths = 4.0...25.0
    /// Kürzer ließe sich darin nicht mehr wischen.
    public static let shortest = 0.2
    public static let standard: [PadEdge: EdgeZone] = [.left: .init(.display), .right: .init(.volume), .top: .init(.keyboard), .bottom: .init(.off)]

    /// Fläche auf dem Trackpad in Millimetern, Nullpunkt unten links.
    public func rect(_ edge: PadEdge, _ pad: CGSize) -> CGRect {
        let long = edge.vertical ? pad.height : pad.width
        let a = min(from, to) * long, l = abs(to - from) * long
        switch edge {
        case .left: return CGRect(x: 0, y: a, width: width, height: l)
        case .right: return CGRect(x: pad.width - width, y: a, width: width, height: l)
        case .top: return CGRect(x: a, y: pad.height - width, width: l, height: width)
        case .bottom: return CGRect(x: a, y: 0, width: l, height: width)
        }
    }
}

/// Ein Finger in Millimetern, Nullpunkt unten links.
public struct PadTouch: Equatable, Sendable {
    public var id: Int, x: Double, y: Double
    public init(id: Int, x: Double, y: Double) { self.id = id; self.x = x; self.y = y }
}

/// Entscheidet, ob ein Finger am Rand etwas einstellt oder nur den Zeiger bewegt.
/// Er muss allein sein, im Rand aufsetzen und zuerst entlang des Randes gleiten. Ab dann gehört ihm der Rand, bis er abhebt.
public struct EdgeTracker: Sendable {
    public enum Event: Equatable, Sendable {
        /// Ein Finger sitzt im Rand. Noch ist nichts entschieden.
        case near
        case begin(PadEdge)
        /// Weg in Millimetern seit dem letzten Bild, nach oben und rechts positiv.
        case move(PadEdge, Double)
        case end(PadEdge)
    }
    private enum State { case idle, blocked, near(PadTouch, [PadEdge]), active(PadEdge, Int, Double) }
    private var state = State.blocked
    public var zones: [PadEdge: EdgeZone], pad: CGSize
    /// So weit muss der Finger gleiten, bis es zählt.
    public static let start = 3.0

    public init(zones: [PadEdge: EdgeZone], pad: CGSize) { self.zones = zones; self.pad = pad }
    public var active: PadEdge? { if case .active(let e, _, _) = state { return e }; return nil }
    /// Solange nichts entschieden ist, zählen Tippen und Klicken.
    public var open: Bool { switch state { case .idle, .near: return true; default: return false } }

    /// Finger, die schon liegen, zählen erst nach dem Abheben.
    public mutating func cancel() -> [Event] { defer { state = .blocked }; return active.map { [.end($0)] } ?? [] }

    /// `busy`: Gerade wurde getippt oder es wird geklickt, dann ist es eher ein Handballen oder ein Ziehen.
    public mutating func frame(_ touches: [PadTouch], busy: Bool = false) -> [Event] {
        if touches.isEmpty { let old = active; state = .idle; return old.map { [.end($0)] } ?? [] }
        switch state {
        case .blocked: return []
        case .active(let edge, let id, let last):
            guard let t = touches.first(where: { $0.id == id }) else { return cancel() }
            let now = edge.vertical ? t.y : t.x
            state = .active(edge, id, now)
            return now == last ? [] : [.move(edge, now - last)]
        case .idle:
            let t = touches[0], edges = PadEdge.allCases.filter { e in zones[e].map { $0.action != .off && $0.rect(e, pad).insetBy(dx: -0.01, dy: -0.01).contains(CGPoint(x: t.x, y: t.y)) } ?? false }
            guard touches.count == 1, !busy, !edges.isEmpty else { state = .blocked; return [] }
            state = .near(t, edges)
            return [.near]
        case .near(let first, let edges):
            guard touches.count == 1, !busy, let t = touches.first, t.id == first.id else { state = .blocked; return [] }
            let dx = abs(t.x - first.x), dy = abs(t.y - first.y)
            guard max(dx, dy) >= Self.start else { return [] }
            // In den Ecken entscheidet die Richtung.
            guard let edge = edges.first(where: { $0.vertical ? dy > dx * 1.5 : dx > dy * 1.5 }) else { state = .blocked; return [] }
            state = .active(edge, t.id, edge.vertical ? t.y : t.x)
            return [.begin(edge)]
        }
    }
}
