import Foundation
import Security

/// Der API-Key liegt nur im Schlüsselbund. Nach einem neuen Build fragt macOS beim ersten Lesen nach
/// ("Immer erlauben"), deshalb wird er erst bei Bedarf und abseits des Hauptthreads gelesen.
enum Keychain {
    private static let service = "local.sidelight"
    /// So hieß die App früher. Ein dort gespeicherter Key wird beim ersten Lesen übernommen.
    private static let oldService = "local.macpilot"

    private static func query(_ service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "anthropic-api-key"]
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: String?

    /// Prüft nur, ob es den Eintrag gibt. Liest den Key nicht und löst keine Nachfrage aus.
    static func hasKey() -> Bool {
        [service, oldService].contains { SecItemCopyMatching(query($0) as CFDictionary, nil) == errSecSuccess }
    }

    static func apiKey() async -> String? {
        await Task.detached { read() }.value
    }

    private static func read() -> String? {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        cached = load(service)
        if cached == nil, let old = load(oldService) {
            // Der alte Eintrag bleibt liegen, bis ein neuer Key gespeichert wird.
            _ = add(old)
            cached = old
        }
        return cached
    }

    private static func load(_ service: String) -> String? {
        var q = query(service)
        q[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    private static func add(_ key: String) -> Bool {
        var q = query(service)
        q[kSecValueData as String] = Data(key.utf8)
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    static func setAPIKey(_ key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        cached = nil
        // Auch den alten Eintrag löschen, sonst käme ein gelöschter Key zurück.
        for name in [service, oldService] { SecItemDelete(query(name) as CFDictionary) }
        if key.isEmpty { return true }
        guard add(key) else { return false }
        cached = key
        return true
    }
}
