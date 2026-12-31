import Contacts
import SidelightCore

/// Ergänzt bei Anrufen und Nachrichten die Nummer, *bevor* nachgefragt wird.
enum ContactLookup {
    static func resolve(_ action: Action) async throws -> Action {
        switch action {
        case .call(let query, _, let video):
            let hit = try await find(query)
            return .call(name: hit.name, handle: hit.handle, video: video)
        case .sendMessage(let query, _, let text):
            let hit = try await find(query)
            return .sendMessage(name: hit.name, handle: hit.handle, text: text)
        default: return action
        }
    }

    /// Namen, unter denen macOS diese Nummer oder Adresse anzeigt. Fragt nicht nach Zugriff.
    static func names(for handle: String) -> [String] {
        guard CNContactStore.authorizationStatus(for: .contacts) == .authorized else { return [] }
        let match = handle.contains("@") ? CNContact.predicateForContacts(matchingEmailAddress: handle)
            : CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: handle))
        let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactNicknameKey as CNKeyDescriptor, CNContactOrganizationNameKey as CNKeyDescriptor]
        let found = (try? CNContactStore().unifiedContacts(matching: match, keysToFetch: keys)) ?? []
        return found.flatMap { [CNContactFormatter.string(from: $0, style: .fullName) ?? "", $0.nickname, $0.organizationName] }.filter { $0.count > 1 }
    }

    private static func find(_ query: String) async throws -> (name: String, handle: String) {
        if let handle = CallBook.direct(query) { return (query, handle) }
        let denied = CallBook.Problem(L("No access to Contacts: System Settings › Privacy & Security › Contacts › Sidelight.", "Kein Zugriff auf Kontakte: Systemeinstellungen › Datenschutz & Sicherheit › Kontakte › Sidelight."))
        let store = CNContactStore()
        guard (try? await store.requestAccess(for: .contacts)) == true else { throw denied }
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey, CNContactOrganizationNameKey,
                    CNContactPhoneNumbersKey, CNContactEmailAddressesKey] as [CNKeyDescriptor]
        var entries: [CallBook.Entry] = []
        try store.enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { c, _ in
            let full = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            entries.append(CallBook.Entry(
                name: full.isEmpty ? (c.nickname.isEmpty ? c.organizationName : c.nickname) : full,
                aliases: [c.nickname, c.givenName, c.organizationName].filter { !$0.isEmpty },
                phones: c.phoneNumbers.map { (label: $0.label ?? "", value: $0.value.stringValue) },
                emails: c.emailAddresses.map { $0.value as String }))
        }
        return try CallBook.pick(query, from: entries)
    }
}
