import Foundation
import Security

/// Der API-Key liegt nur im Schlüsselbund. Nach einem neuen Build fragt macOS beim ersten Lesen nach
/// ("Immer erlauben"), deshalb wird er erst bei Bedarf und abseits des Hauptthreads gelesen.
enum Keychain {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.macpilot",
         kSecAttrAccount as String: "anthropic-api-key"]
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: String?

    /// Prüft nur, ob es den Eintrag gibt. Liest den Key nicht und löst keine Nachfrage aus.
    static func hasKey() -> Bool {
        SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    static func apiKey() async -> String? {
        await Task.detached { read() }.value
    }

    private static func read() -> String? {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        var q = query
        q[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        cached = String(data: d, encoding: .utf8)
        return cached
    }

    @discardableResult
    static func setAPIKey(_ key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        cached = nil
        SecItemDelete(query as CFDictionary)
        if key.isEmpty { return true }
        var q = query
        q[kSecValueData as String] = Data(key.utf8)
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { return false }
        cached = key
        return true
    }
}
