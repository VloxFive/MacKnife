import Contacts
import SidelightCore

/// Ergänzt bei Anrufen die Nummer, *bevor* nachgefragt wird.
enum ContactLookup {
    static func resolve(_ action: Action) async throws -> Action {
        guard case .call(let query, _, let video) = action else { return action }
        if let handle = CallBook.direct(query) { return .call(name: query, handle: handle, video: video) }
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
        let hit = try CallBook.pick(query, from: entries)
        return .call(name: hit.name, handle: hit.handle, video: video)
    }
}
