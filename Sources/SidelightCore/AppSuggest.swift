import Foundation

/// App-Vorschläge beim Tippen, wie in Spotlight.
public enum AppSuggest {
    /// `apps` enthält je App ihre Namen. Oft geöffnete zuerst (`score`), sonst Treffer am Namensanfang vor Wortanfang.
    public static func matches(_ input: String, _ apps: [[String]], limit: Int = 4, score: (Int) -> Double = { _ in 0 }) -> [Int] {
        var q = input.lowercased()
        for verb in ["öffne ", "starte ", "open ", "start ", "launch "] where q.hasPrefix(verb) { q.removeFirst(verb.count) }
        q = q.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        func hits(_ test: (String) -> Bool) -> [Int] {
            apps.indices.filter { apps[$0].contains { test($0.lowercased()) } }
        }
        let start = hits { $0.hasPrefix(q) }
        let word = hits { $0.contains(" " + q) }.filter { !start.contains($0) }
        let ranked = (start + word).enumerated().map { (place: $0.offset, app: $0.element, score: score($0.element)) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.place < $1.place }
        return ranked.prefix(limit).map(\.app)
    }
}
