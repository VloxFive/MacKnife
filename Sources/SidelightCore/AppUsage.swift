import Foundation

/// Merkt sich, welche Vorschläge geöffnet werden. Liegt nur in den Einstellungen auf diesem Mac.
public struct AppUsage: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable { var score: Double, last: Date }
    /// Nach zwei Wochen zählt ein Öffnen nur noch halb: Neue Gewohnheiten setzen sich durch.
    static let halfLife: TimeInterval = 14 * 86_400
    /// Einmal vertippt soll noch nichts umsortieren.
    static let threshold = 1.5

    private var entries: [String: Entry] = [:]
    public init() {}

    private func value(_ app: String, _ now: Date) -> Double {
        guard let e = entries[app.lowercased()] else { return 0 }
        return e.score * pow(0.5, max(0, now.timeIntervalSince(e.last)) / Self.halfLife)
    }

    public mutating func record(_ app: String, now: Date = Date()) {
        entries[app.lowercased()] = Entry(score: value(app, now) + 1, last: now)
    }

    /// 0, solange die App noch nicht oft genug geöffnet wurde.
    public func score(_ app: String, now: Date = Date()) -> Double {
        let v = value(app, now)
        return v >= Self.threshold ? v : 0
    }

    private static let key = "appUsage"
    public static func load(_ defaults: UserDefaults = .standard) -> AppUsage {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(AppUsage.self, from: $0) } ?? AppUsage()
    }
    public func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
    public static func forget(_ defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }
}
