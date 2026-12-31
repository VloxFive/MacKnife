import Foundation
import Security

/// Schreiben und Entfernen im Schlüsselbund, auch über Updates hinweg.
/// macOS lässt eine neue Version den Eintrag der vorigen nicht löschen (-25244), ändern aber schon.
/// Löschen und neu anlegen scheiterte deshalb nach jedem Update.
public enum SecretItem {
    /// `query`: Klasse, Dienst und Konto. Liefert errSecSuccess oder den Fehler von macOS.
    public static func save(_ data: Data, _ query: [String: Any]) -> OSStatus {
        let changed = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard changed == errSecItemNotFound else { return changed }
        var new = query
        new[kSecValueData as String] = data
        return SecItemAdd(new as CFDictionary, nil)
    }

    @discardableResult
    public static func remove(_ query: [String: Any]) -> OSStatus {
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound { return errSecSuccess }
        // Darf der Eintrag nicht weg, wird er geleert und beiseitegelegt. Das Geheimnis ist dann trotzdem weg.
        return SecItemUpdate(query as CFDictionary, [kSecValueData as String: Data(), kSecAttrAccount as String: "removed-" + UUID().uuidString] as CFDictionary)
    }

    public static func message(_ status: OSStatus) -> String {
        ((SecCopyErrorMessageString(status, nil) as String?) ?? "macOS") + " (\(status))"
    }
}
