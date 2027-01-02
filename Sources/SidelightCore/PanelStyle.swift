import Foundation

/// Wo Liquid Glass abschaltbar ist.
public enum GlassArea: String, Codable, CaseIterable, Sendable { case menu, windows, cards, buttons, displays }

/// Wo es eigenes Glas geben kann.
public enum GlassPlace: String, CaseIterable, Sendable {
    case notch, menu, windows
    /// Was sich dort ausschalten lässt. Die Notch selbst richtet sich nach dem Stil.
    public var areas: [GlassArea] { switch self { case .notch: return [.cards, .buttons]; case .menu: return [.menu, .cards, .buttons]; case .windows: return [.windows, .cards, .buttons] } }
}
/// Eigenes Glas für einen Ort.
public struct GlassSet: Codable, Equatable, Sendable {
    public var clear: Bool, transparency: Double, tintColor: String, tintStrength: Double, roundness: Double, flat: [GlassArea]
}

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
    /// 0: deckend, 0,5: wie gestaltet, 1: nur noch Glas.
    public var transparency = 0.5
    /// Klares statt mattes Glas.
    public var clearGlass = false
    /// Farbton im Glas. Stärke 0: farblos.
    public var tintColor = "#0A6CFF"
    public var tintStrength = 0.0
    /// 0: fast eckig, 0,5: wie gestaltet, 1: sehr rund.
    public var roundness = 0.5
    /// Bereiche ohne Glas.
    public var flat: [GlassArea] = []
    public func has(_ area: GlassArea) -> Bool { !flat.contains(area) }
    /// Eigenes Glas je Ort. Was fehlt, folgt den allgemeinen Einstellungen.
    public var own: [String: GlassSet] = [:]
    public subscript(place: GlassPlace) -> GlassSet? { get { own[place.rawValue] } set { own[place.rawValue] = newValue } }
    public var shared: GlassSet {
        get { GlassSet(clear: clearGlass, transparency: transparency, tintColor: tintColor, tintStrength: tintStrength, roundness: roundness, flat: flat) }
        set { clearGlass = newValue.clear; transparency = newValue.transparency; tintColor = newValue.tintColor; tintStrength = newValue.tintStrength; roundness = newValue.roundness; flat = newValue.flat }
    }
    /// Das Aussehen an einem Ort.
    public func at(_ place: GlassPlace) -> PanelStyle { var s = self; if let g = self[place] { s.shared = g }; return s }
    public init() {}

    /// Was eine ältere Version nicht gespeichert hat, bleibt wie ab Werk. Sonst ginge beim Update der ganze Stil verloren.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = PanelStyle()
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? d.kind
        top = try c.decodeIfPresent(String.self, forKey: .top) ?? d.top
        bottom = try c.decodeIfPresent(String.self, forKey: .bottom) ?? d.bottom
        topOpacity = try c.decodeIfPresent(Double.self, forKey: .topOpacity) ?? d.topOpacity
        bottomOpacity = try c.decodeIfPresent(Double.self, forKey: .bottomOpacity) ?? d.bottomOpacity
        transparency = min(1, max(0, try c.decodeIfPresent(Double.self, forKey: .transparency) ?? d.transparency))
        clearGlass = try c.decodeIfPresent(Bool.self, forKey: .clearGlass) ?? d.clearGlass
        tintColor = try c.decodeIfPresent(String.self, forKey: .tintColor) ?? d.tintColor
        tintStrength = min(1, max(0, try c.decodeIfPresent(Double.self, forKey: .tintStrength) ?? d.tintStrength))
        roundness = min(1, max(0, try c.decodeIfPresent(Double.self, forKey: .roundness) ?? d.roundness))
        // Als Text gelesen: Ein Bereich, den es nicht mehr gibt, darf nicht den ganzen Stil kosten.
        flat = (try c.decodeIfPresent([String].self, forKey: .flat) ?? []).compactMap(GlassArea.init)
        own = (try? c.decodeIfPresent([String: GlassSet].self, forKey: .own)) ?? [:]
    }
    /// Unter der Mitte wird eine Farbe deckender, darüber durchsichtiger.
    public func seen(_ opacity: Double) -> Double {
        transparency < 0.5 ? opacity + (1 - opacity) * (1 - transparency * 2) : opacity * (2 - transparency * 2)
    }

    public struct Stop: Equatable, Sendable { public var color: String, opacity: Double }
    /// Oben und unten. nil: kein Verlauf.
    public var stops: (top: Stop, bottom: Stop)? {
        switch kind {
        case .black: return (Stop(color: "#000000", opacity: seen(0.92)), Stop(color: "#000000", opacity: seen(0.3)))
        case .gradient: return (Stop(color: top, opacity: seen(topOpacity)), Stop(color: bottom, opacity: seen(bottomOpacity)))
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

    /// Farbe so weit zu Schwarz oder Weiß gemischt, dass die Schrift darauf lesbar bleibt.
    public static func readable(_ hex: String, dark: Bool) -> String {
        guard hex.count == 7, let v = UInt32(hex.dropFirst(), radix: 16) else { return hex }
        var c = [v >> 16, v >> 8 & 255, v & 255].map(Double.init)
        func text() -> String { "#" + c.map { String(format: "%02X", Int($0.rounded())) }.joined() }
        while dark ? brightness(text()) > 0.16 : brightness(text()) < 0.5 { c = c.map { dark ? $0 * 0.96 : $0 + (255 - $0) * 0.05 } }
        return text()
    }

    public static func load(_ defaults: UserDefaults = .standard) -> PanelStyle {
        defaults.data(forKey: "panelStyle").flatMap { try? JSONDecoder().decode(PanelStyle.self, from: $0) } ?? PanelStyle()
    }
    public func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: "panelStyle") }
    }
}
