import CoreGraphics
import Foundation

/// Wo die Vorschau der Fenster erscheint.
public enum PreviewPlace: String, CaseIterable, Sendable {
    case off, dock, tab, both
    public var title: String {
        switch self {
        case .off: return L("Off", "Aus")
        case .dock: return L("Dock", "Dock")
        case .tab: return "Cmd+Tab"
        case .both: return L("Both", "Beides")
        }
    }
    public var dock: Bool { self == .dock || self == .both }
    public var tab: Bool { self == .tab || self == .both }
}

/// Bunte Knöpfe auf einer Vorschau.
public enum PreviewButton: String, CaseIterable, Codable, Sendable {
    case quit, close, minimize, zoom, bring
    public var title: String {
        switch self {
        case .quit: return L("Quit app", "App beenden")
        case .close: return L("Close window", "Fenster schließen")
        case .minimize: return L("Minimize", "Minimieren")
        case .zoom: return L("Fill the screen", "Maximieren")
        case .bring: return L("Bring to this screen", "Auf diesen Bildschirm holen")
        }
    }
    public var symbol: String {
        switch self {
        case .quit: return "power"
        case .close: return "xmark"
        case .minimize: return "minus"
        case .zoom: return "arrow.up.left.and.arrow.down.right"
        case .bring: return "display"
        }
    }
}

/// Tasten für die Vorschau bei Cmd+Tab. Entscheidet nur, was verschluckt wird und was passieren soll.
public struct SwitchKeys: Equatable, Sendable {
    public enum Action: Equatable, Sendable { case start(back: Bool), step(Int), row(Int), commit, cancel, press(PreviewButton) }
    public private(set) var active = false
    public init() {}

    /// Tastennummern, unabhängig von der Tastaturbelegung.
    public mutating func down(_ key: Int, cmd: Bool, shift: Bool, other: Bool, again: Bool = false) -> (swallow: Bool, action: Action?) {
        if !active {
            guard key == 48, cmd, !other, !again else { return (false, nil) }
            active = true
            return (true, .start(back: shift))
        }
        // Gehaltenes Q beendete sonst eine App nach der anderen.
        if again, [12, 13, 46, 36, 76, 53].contains(key) { return (true, nil) }
        switch key {
        case 48: return (true, .step(shift ? -1 : 1))
        case 124: return (true, .step(1))
        case 123: return (true, .step(-1))
        case 125: return (true, .row(1))
        case 126: return (true, .row(-1))
        case 36, 76: active = false; return (true, .commit)
        case 53: active = false; return (true, .cancel)
        case 12: return (true, .press(.quit))
        case 13: return (true, .press(.close))
        case 46: return (true, .press(.minimize))
        default: return (true, nil)
        }
    }
    /// Cmd losgelassen: wechseln. Das Loslassen selbst darf nie verschluckt werden, sonst klemmt Cmd in anderen Apps.
    public mutating func flags(cmd: Bool) -> Action? {
        guard active, !cmd else { return nil }
        active = false
        return .commit
    }
    public mutating func reset() { active = false }
}

public enum WindowPlan {
    /// Wie viele Karten nebeneinander passen und wie breit sie dann sind. Viele Fenster machen die Karten kleiner.
    public static func grid(count: Int, card: Double, screen: CGSize) -> (columns: Int, card: Double) {
        let n = max(1, count)
        var w = min(card, screen.width * 0.9 - margin * 2)
        while true {
            let columns = max(1, min(n, Int((screen.width * 0.92 - margin * 2 + gap) / (w + gap)))), rows = (n + columns - 1) / columns
            if w <= 130 || Double(rows) * (height(w) + gap) + margin * 2 <= screen.height * 0.84 { return (columns, w) }
            w = max(130, w - 10)
        }
    }
    public static let gap = 10.0, margin = 12.0, header = 38.0
    /// Höhe einer Karte samt Kopfzeile.
    public static func height(_ card: Double) -> Double { header + (card * 0.6).rounded() }

    /// Fenster auf einen anderen Bildschirm: gleiche Lage im Verhältnis, nie größer als der Platz dort.
    public static func moved(_ f: CGRect, from: CGRect, to: CGRect) -> CGRect {
        let w = min(f.width, to.width), h = min(f.height, to.height)
        func share(_ at: Double, _ low: Double, _ free: Double) -> Double { free > 0 ? min(1, max(0, (at - low) / free)) : 0.5 }
        return CGRect(x: to.minX + share(f.minX, from.minX, from.width - f.width) * (to.width - w),
                      y: to.minY + share(f.minY, from.minY, from.height - f.height) * (to.height - h), width: w, height: h)
    }
    /// Welcher Bildschirm das meiste vom Fenster zeigt.
    public static func screen(of f: CGRect, in screens: [CGRect]) -> Int? {
        let shown = screens.map { let c = $0.intersection(f); return c.isNull ? 0 : c.width * c.height }
        guard let most = shown.max(), most > 0 else { return nil }
        return shown.firstIndex(of: most)
    }
    public static func fills(_ f: CGRect, _ room: CGRect) -> Bool {
        abs(f.minX - room.minX) < 12 && abs(f.minY - room.minY) < 12 && abs(f.width - room.width) < 24 && abs(f.height - room.height) < 24
    }

    /// Sichtbare Fenster von vorne nach hinten. Apps ohne sichtbares Fenster kommen dorthin, wo sie zuletzt benutzt wurden, aber nie ganz nach vorne.
    /// `rank`: 0 ist die zuletzt benutzte App.
    public static func merge<T>(_ front: [T], _ others: [T], rank: (T) -> Int) -> [T] {
        var list = front
        for o in others.sorted(by: { rank($0) < rank($1) }) {
            let at = list.indices.first { $0 > 0 && rank(list[$0]) > rank(o) } ?? list.count
            list.insert(o, at: at)
        }
        return list
    }
    /// Pfeil nach unten oder oben bleibt in derselben Spalte.
    public static func row(_ at: Int, by: Int, count: Int, columns: Int) -> Int {
        let to = at + by * columns
        if to >= count, at / columns < (count - 1) / columns { return count - 1 }
        return (0..<count).contains(to) ? to : at
    }
}
