import Foundation

/// App-Vorschläge beim Tippen, wie in Spotlight.
public enum AppSuggest {
    /// `apps` enthält je App ihre Namen. Zuerst Treffer am Namensanfang, dann am Wortanfang.
    public static func matches(_ input: String, _ apps: [[String]], limit: Int = 4) -> [Int] {
        var q = input.lowercased()
        for verb in ["öffne ", "starte "] where q.hasPrefix(verb) { q.removeFirst(verb.count) }
        q = q.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        func hits(_ test: (String) -> Bool) -> [Int] {
            apps.indices.filter { apps[$0].contains { test($0.lowercased()) } }
        }
        let start = hits { $0.hasPrefix(q) }
        let word = hits { $0.contains(" " + q) }.filter { !start.contains($0) }
        return Array((start + word).prefix(limit))
    }
}
