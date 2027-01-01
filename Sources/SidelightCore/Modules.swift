import Foundation

/// Bausteine des Menüs. Reihenfolge hier = Reihenfolge ab Werk.
public enum MenuModule: String, CaseIterable, Codable, Sendable {
    case stats, details, speed, keepAwake, ai, clipboard, mixer, converter, timers, tools

    public var title: String {
        switch self {
        case .stats: return L("CPU, GPU, RAM and SSD", "CPU, GPU, RAM und SSD")
        case .details: return L("More readings", "Weitere Werte")
        case .speed: return L("Internet speed", "Internet-Geschwindigkeit")
        case .keepAwake: return "Keep Awake"
        case .ai: return L("AI limits and approvals", "KI-Limits und Freigaben")
        case .clipboard: return L("Copy history", "Kopierverlauf")
        case .mixer: return L("Volume mixer", "Lautstärke-Mixer")
        case .converter: return L("File converter", "Datei-Konverter")
        case .timers: return L("Timers", "Timer")
        case .tools: return L("Quick actions", "Schnellaktionen")
        }
    }
    public var symbol: String {
        switch self {
        case .stats: return "cpu"
        case .details: return "list.bullet"
        case .speed: return "gauge.with.needle"
        case .keepAwake: return "cup.and.saucer.fill"
        case .ai: return "sparkles"
        case .clipboard: return "doc.on.clipboard"
        case .mixer: return "slider.vertical.3"
        case .converter: return "arrow.triangle.2.circlepath"
        case .timers: return "timer"
        case .tools: return "square.grid.2x2"
        }
    }
    public var hiddenByDefault: Bool { self == .timers }
}

/// Bereiche der aufgeklappten Notch.
public enum NotchModule: String, CaseIterable, Codable, Sendable {
    case media, activities, calendar, ai, keepAwake, files, clipboard, mixer, stats, timers, terminal, tools

    public var title: String {
        switch self {
        case .media: return L("Music and videos", "Musik und Videos")
        case .activities: return L("Live Activities", "Live-Aktivitäten")
        case .calendar: return L("Calendar", "Kalender")
        case .terminal: return "Terminal"
        case .files: return L("Drop files to convert", "Dateien zum Umwandeln ablegen")
        case .stats: return MenuModule.stats.title
        case .ai: return MenuModule.ai.title
        case .keepAwake: return MenuModule.keepAwake.title
        case .clipboard: return MenuModule.clipboard.title
        case .mixer: return MenuModule.mixer.title
        case .timers: return MenuModule.timers.title
        case .tools: return MenuModule.tools.title
        }
    }
    public var symbol: String {
        switch self {
        case .media: return "music.note"
        case .activities: return "bolt.horizontal.circle"
        case .calendar: return "calendar"
        case .terminal: return "terminal"
        case .files: return "tray.and.arrow.down"
        case .stats: return MenuModule.stats.symbol
        case .ai: return MenuModule.ai.symbol
        case .keepAwake: return MenuModule.keepAwake.symbol
        case .clipboard: return MenuModule.clipboard.symbol
        case .mixer: return MenuModule.mixer.symbol
        case .timers: return MenuModule.timers.symbol
        case .tools: return MenuModule.tools.symbol
        }
    }
    public var hiddenByDefault: Bool { [.mixer, .stats, .tools].contains(self) }
}

/// Was sich als Live-Aktivität neben der Notch zeigen darf. Weiter oben gewinnt, wenn mehreres gleichzeitig läuft.
public enum ActivityKind: String, CaseIterable, Codable, Sendable {
    case approval, notification, aiDone, device, battery, network, drive, media, aiWorking, convert, timer, download, speed, calendar, recording, keepAwake

    public var title: String {
        switch self {
        case .approval: return L("AI asks for approval", "KI fragt nach einer Freigabe")
        case .notification: return L("Notifications from other apps", "Mitteilungen anderer Apps")
        case .aiDone: return L("AI finished", "KI ist fertig")
        case .device: return L("Headphones and speakers", "Kopfhörer und Lautsprecher")
        case .battery: return L("Charging and low battery", "Laden und schwacher Akku")
        case .network: return L("Internet lost or back", "Internet weg oder wieder da")
        case .drive: return L("Drive connected", "Laufwerk verbunden")
        case .media: return L("Music and videos", "Musik und Videos")
        case .aiWorking: return L("AI is working", "KI arbeitet")
        case .convert: return L("File conversion", "Datei-Umwandlung")
        case .timer: return L("Running timer", "Laufender Timer")
        case .download: return L("Local AI and converter downloads", "Downloads von lokaler KI und Konverter")
        case .speed: return L("Speed test", "Speedtest")
        case .calendar: return L("Next calendar event", "Nächster Termin")
        case .recording: return L("Microphone in use", "Mikrofon in Benutzung")
        case .keepAwake: return "Keep Awake"
        }
    }
    /// Braucht eine eigene Berechtigung oder kann stören.
    public var hiddenByDefault: Bool { [.calendar, .recording].contains(self) }
}

/// Reihenfolge und Auswahl von Bausteinen. Gespeichert werden Namen: So übersteht die Auswahl neue und entfallene Bausteine.
public struct ModuleList: Codable, Equatable, Sendable {
    public private(set) var order: [String]
    public private(set) var hidden: Set<String>

    public init<M: RawRepresentable & CaseIterable>(_ type: M.Type, hidden: (M) -> Bool) where M.RawValue == String {
        order = M.allCases.map(\.rawValue)
        self.hidden = Set(M.allCases.filter(hidden).map(\.rawValue))
    }

    /// Alle bekannten Bausteine in der gewählten Reihenfolge. Neue stehen dort, wo sie ab Werk stünden.
    public func all<M: RawRepresentable & CaseIterable & Equatable>(_ type: M.Type) -> [M] where M.RawValue == String {
        var seen = Set<String>()
        var result = order.filter { seen.insert($0).inserted }.compactMap(M.init(rawValue:))
        let factory = Array(M.allCases)
        for (i, m) in factory.enumerated() where !result.contains(m) {
            // Hinter dem nächsten Vorgänger, den es schon gibt.
            let before = factory[..<i].last(where: result.contains).flatMap(result.firstIndex(of:))
            result.insert(m, at: before.map { $0 + 1 } ?? 0)
        }
        return result
    }
    public func visible<M: RawRepresentable & CaseIterable & Equatable>(_ type: M.Type) -> [M] where M.RawValue == String {
        all(type).filter { !hidden.contains($0.rawValue) }
    }
    public func isVisible<M: RawRepresentable>(_ m: M) -> Bool where M.RawValue == String { !hidden.contains(m.rawValue) }

    public mutating func show<M: RawRepresentable>(_ m: M, _ on: Bool) where M.RawValue == String {
        if on { hidden.remove(m.rawValue) } else { hidden.insert(m.rawValue) }
    }
    /// `to`: Platz vor dem Verschieben, wie bei `onMove`.
    public mutating func move<M: RawRepresentable & CaseIterable & Equatable>(_ type: M.Type, from: IndexSet, to: Int) where M.RawValue == String {
        var list = all(type)
        let moving = from.sorted().compactMap { list.indices.contains($0) ? list[$0] : nil }
        let target = max(0, min(list.count, to)) - from.filter { $0 < to }.count
        for i in from.sorted(by: >) where list.indices.contains(i) { list.remove(at: i) }
        list.insert(contentsOf: moving, at: max(0, min(list.count, target)))
        // Namen, die diese Version nicht kennt, bleiben für eine neuere erhalten.
        order = list.map(\.rawValue) + order.filter { M(rawValue: $0) == nil }
    }

    /// Direkt vor oder hinter einen anderen Baustein ziehen.
    public mutating func move<M: RawRepresentable & CaseIterable & Equatable>(_ type: M.Type, _ m: M, onto other: M) where M.RawValue == String {
        let list = all(type)
        guard m != other, let from = list.firstIndex(of: m), let to = list.firstIndex(of: other) else { return }
        move(type, from: [from], to: from < to ? to + 1 : to)
    }

    /// `known`: Ein Baustein, den die gespeicherte Auswahl noch nicht kennt, startet wie ab Werk.
    public static func load<M: RawRepresentable & CaseIterable>(_ key: String, _ type: M.Type, hidden: (M) -> Bool, _ defaults: UserDefaults = .standard) -> ModuleList where M.RawValue == String {
        var list = ModuleList(type, hidden: hidden)
        guard let data = defaults.data(forKey: key), let saved = try? JSONDecoder().decode(ModuleList.self, from: data) else { return list }
        let new = Set(list.order).subtracting(saved.order)
        list.hidden = saved.hidden.union(list.hidden.intersection(new))
        list.order = saved.order
        return list
    }
    public func save<M: RawRepresentable & CaseIterable & Equatable>(_ key: String, _ type: M.Type, _ defaults: UserDefaults = .standard) where M.RawValue == String {
        var copy = self
        copy.order = all(type).map(\.rawValue) + order.filter { M(rawValue: $0) == nil }
        if let data = try? JSONEncoder().encode(copy) { defaults.set(data, forKey: key) }
    }
}

/// Anordnung der aufgeklappten Notch.
public enum NotchPlan {
    public static let gap = 10.0, padding = 14.0
    public static let widths = 380.0...720.0, wide = 500.0...1400.0, heights = 220.0...640.0
    /// Nebeneinander sind alle Kacheln gleich hoch, aber so breit, wie ihr Inhalt es braucht.
    public static let tiles = 140.0...260.0
    public static func tile(_ m: NotchModule, small: Bool) -> Double {
        switch m {
        case .media: return small ? 170 : 310
        case .activities: return small ? 200 : 260
        case .calendar: return small ? 180 : 350
        case .terminal: return small ? 260 : 400
        case .ai: return small ? 190 : 270
        case .keepAwake: return small ? 200 : 250
        case .files: return small ? 140 : 190
        case .clipboard: return small ? 190 : 260
        case .mixer: return small ? 180 : 280
        case .stats: return small ? 150 : 220
        case .timers, .tools: return small ? 130 : 180
        }
    }

    /// Übereinander: Zwei kleine Bausteine hintereinander teilen sich eine Zeile. Ein einzelner kleiner bekommt die ganze.
    public static func rows<M>(_ list: [M], small: (M) -> Bool) -> [[M]] {
        var rows: [[M]] = [], open = false
        for m in list {
            if open, small(m) { rows[rows.count - 1].append(m); open = false }
            else { rows.append([m]); open = small(m) }
        }
        return rows
    }
    /// Nebeneinander: So breit wie alle Spalten zusammen, aber nie breiter als erlaubt. Der Rest lässt sich schieben.
    public static func width(_ tiles: [Double], limit: Double) -> Double {
        let all = tiles.reduce(0, +) + gap * Double(max(0, tiles.count - 1)) + padding * 2
        return min(max(all, widths.lowerBound), max(widths.lowerBound, limit))
    }
}

/// Aussehen auf Bildschirmen ohne echte Notch.
public enum NotchElsewhere: String, CaseIterable, Codable, Sendable {
    case off, notch, island
    public var title: String {
        switch self {
        case .off: return L("Nothing", "Nichts")
        case .notch: return "Notch"
        case .island: return "Island"
        }
    }
}
