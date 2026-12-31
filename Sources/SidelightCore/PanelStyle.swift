import Foundation

/// Aussehen von Suchfenster und Antwortfenster.
public struct PanelStyle: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// Glas mit schwarzem Verlauf, wie das Siri-Suchfeld von macOS 27.
        case black
        /// Dasselbe mit eigenen Farben.
        case gradient
        /// Wie Spotlight vor dem Glas-Design: eckiger, matt, hell oder dunkel wie das System.
        case classic
    }
    public var kind = Kind.black
    /// „#RRGGBB“, Deckkraft 0 bis 1.
    public var top = "#D70015", bottom = "#D70015"
    public var topOpacity = 0.9, bottomOpacity = 0.1
    public init() {}

    public struct Stop: Equatable, Sendable { public var color: String, opacity: Double }
    /// Oben und unten. nil: kein Verlauf.
    public var stops: (top: Stop, bottom: Stop)? {
        switch kind {
        case .black: return (Stop(color: "#000000", opacity: 0.92), Stop(color: "#000000", opacity: 0.3))
        case .gradient: return (Stop(color: top, opacity: topOpacity), Stop(color: bottom, opacity: bottomOpacity))
        case .classic: return nil
        }
    }
    /// Auf hellen Farben wäre weiße Schrift nicht lesbar. nil: wie das System.
    public var darkText: Bool? {
        switch kind {
        case .black: return false
        case .classic: return nil
        // Das Textfeld liegt in der Mitte des Verlaufs, oben zählt aber mehr, weil es dort deckender ist.
        case .gradient:
            let weight = max(0.01, topOpacity + bottomOpacity)
            return (Self.brightness(top) * topOpacity + Self.brightness(bottom) * bottomOpacity) / weight > 0.4
        }
    }
    /// Helligkeit nach WCAG, 0 bis 1.
    public static func brightness(_ hex: String) -> Double {
        guard hex.count == 7, let v = UInt32(hex.dropFirst(), radix: 16) else { return 0 }
        let parts = [v >> 16, v >> 8 & 255, v & 255].map { c -> Double in
            let x = Double(c) / 255
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
    }

    public static func load(_ defaults: UserDefaults = .standard) -> PanelStyle {
        defaults.data(forKey: "panelStyle").flatMap { try? JSONDecoder().decode(PanelStyle.self, from: $0) } ?? PanelStyle()
    }
    public func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: "panelStyle") }
    }
}
