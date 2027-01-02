import Foundation

public enum LidStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case glass, fold
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .glass: return L("Glass", "Glas")
        case .fold: return L("Crease", "Falte")
        }
    }
}

/// Läuft einem Ziel weich hinterher, ohne zu schwingen. Der Sensor meldet nur grobe Stufen.
public struct Glide: Sendable {
    public var value: Double, speed = 0.0
    public init(_ value: Double) { self.value = value }
    public mutating func step(_ target: Double, pace: Double, _ dt: Double) {
        // Genau gerechnet, damit auch ein Ruckler im Bild nichts aufschaukelt.
        let d = value - target, k = speed + pace * d, e = exp(-pace * dt)
        value = target + (d + k * dt) * e
        speed = (speed - pace * k * dt) * e
    }
    public func rests(at target: Double, _ slack: Double) -> Bool { abs(value - target) < slack && abs(speed) < slack * 10 }
}

/// Wann und wie stark die Klapp-Animation zu sehen ist. Winkel in Grad: 0 ist zu, um 110 ist üblich.
public struct LidPlan: Sendable {
    public var start: Double
    public static let starts = 40.0...110.0
    /// Halb geklappt, zum Ansehen beim Einstellen.
    public var half: Double { (start + Self.end) / 2 }
    /// Ab hier ist nichts mehr zu sehen, und gleich darauf geht der Bildschirm aus.
    public static let end = 12.0
    /// Ruht der Deckel so lange, wird alles wieder normal. Sonst könnte man mit flachem Deckel nicht arbeiten.
    public static let patience = 2.0
    /// Darunter gilt der Deckel als zu.
    public static let shut = 30.0
    private var low = -Double.infinity
    /// Ob der Deckel gerade erst aufging. Ohne Frist liefe die Animation nach dem Entsperren auch Stunden später noch.
    public func opened(at time: Double) -> Bool { time - low < 60 }
    public mutating func forget() { low = -.infinity }
    private var anchor: Double?, since = 0.0, tired = false
    private(set) public var angle = 180.0

    public init(start: Double) { self.start = start }

    public mutating func read(_ a: Double, at time: Double) {
        angle = a
        guard let old = anchor else { anchor = a; since = time; tired = a < start; return }
        if old < Self.shut || a < Self.shut { low = time }
        guard abs(a - old) >= 3 else { return }
        // Nach einer Pause zählt Öffnen nur, wenn der Deckel fast zu war. Sonst klappte das Bild erst weg, um gleich wiederzukommen.
        if a < old || old < Self.shut || a >= start { tired = false }
        anchor = a; since = time
    }
    /// Ob der Inhalt gerade gekippt werden soll.
    public mutating func wants(at time: Double) -> Bool {
        if angle < start, time - since > Self.patience { tired = true }
        return angle < start && !tired
    }
    /// Schon etwas vorher vorbereiten, damit das erste Bild da ist.
    public func near(at time: Double) -> Bool { angle < start + 25 && !tired && time - since < Self.patience + 2 }
    /// 0: flach, 1: zu.
    public func amount(_ a: Double) -> Double { min(1, max(0, (start - a) / (start - Self.end))) }
}
