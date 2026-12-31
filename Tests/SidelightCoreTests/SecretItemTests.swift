import Foundation
import Security
import Testing
@testable import SidelightCore

@Test func secretItemOverwritesAndRemoves() {
    let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "sidelight.test." + UUID().uuidString, kSecAttrAccount as String: "probe"]
    defer { SecItemDelete(q as CFDictionary) }
    func read() -> String? {
        var r = q, out: AnyObject?
        r[kSecReturnData as String] = true
        return SecItemCopyMatching(r as CFDictionary, &out) == errSecSuccess ? (out as? Data).flatMap { String(data: $0, encoding: .utf8) } : nil
    }
    #expect(SecretItem.save(Data("alt".utf8), q) == errSecSuccess && read() == "alt")
    #expect(SecretItem.save(Data("neu".utf8), q) == errSecSuccess && read() == "neu")
    #expect(SecretItem.remove(q) == errSecSuccess && read() == nil)
    #expect(SecretItem.remove(q) == errSecSuccess)
}
