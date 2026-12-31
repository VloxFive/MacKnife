import Foundation
import Security
import SidelightCore

/// Die API-Keys liegen nur im Schlüsselbund. Nach einem neuen Build fragt macOS beim ersten Lesen nach
/// ("Immer erlauben"), deshalb werden sie erst bei Bedarf und abseits des Hauptthreads gelesen. Je Anbieter ein Eintrag.
enum Keychain {
    private static let service = AppHome.id
    /// So hieß die App früher. Ein dort gespeicherter Key (damals nur für Claude) wird beim ersten Lesen übernommen.
    private static let oldService = "local.macpilot"

    private static func query(_ service: String, _ provider: Provider) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: provider.keyAccount]
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: [Provider: String] = [:]

    private static func services(_ provider: Provider) -> [String] { provider == .claude && !AppHome.isTest ? [service, oldService] : [service] }

    /// Prüft nur, ob es den Eintrag gibt. Liest den Key nicht und löst keine Nachfrage aus.
    static func hasKey(_ provider: Provider) -> Bool {
        services(provider).contains { SecItemCopyMatching(query($0, provider) as CFDictionary, nil) == errSecSuccess }
    }

    static func apiKey(_ provider: Provider) async -> String? {
        await Task.detached { read(provider) }.value
    }

    private static func read(_ provider: Provider) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let known = cached[provider] { return known }
        var key = load(service, provider)
        if key == nil, provider == .claude, !AppHome.isTest, let old = load(oldService, provider) {
            // Der alte Eintrag bleibt liegen, bis ein neuer Key gespeichert wird.
            _ = SecretItem.save(Data(old.utf8), query(service, provider))
            key = old
        }
        cached[provider] = key
        return key
    }

    private static func load(_ service: String, _ provider: Provider) -> String? {
        var q = query(service, provider)
        q[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// nil: hat geklappt. Sonst der Grund von macOS.
    static func setAPIKey(_ key: String, for provider: Provider) -> String? {
        lock.lock(); defer { lock.unlock() }
        cached[provider] = nil
        let status = key.isEmpty ? SecretItem.remove(query(service, provider)) : SecretItem.save(Data(key.utf8), query(service, provider))
        guard status == errSecSuccess else { return SecretItem.message(status) }
        // Auch den Eintrag von früher entfernen, sonst käme ein gelöschter Key zurück.
        for name in services(provider) where name != service { SecretItem.remove(query(name, provider)) }
        if !key.isEmpty { cached[provider] = key }
        return nil
    }
}
