import Contacts
import SidelightCore

/// Ergänzt bei Anrufen und Nachrichten die Nummer, *bevor* nachgefragt wird.
enum ContactLookup {
    static func resolve(_ action: Action) async throws -> Action {
        switch action {
        case .call(let query, _, let video):
            let hit = try await find(query)
            return .call(name: hit.name, handle: hit.handle, video: video)
        case .sendMessage(let query, _, let text, let named):
            let order = named.map { [$0] } ?? MessengerConfig.load().order
            // Discord und Root kennen keine Nummern: Dort sucht erst der Executor in der App.
            guard order[0] == .messages else { return .sendMessage(name: query, handle: "", text: text, service: order[0]) }
            do {
                let hit = try await find(query)
                return .sendMessage(name: hit.name, handle: hit.handle, text: text, service: .messages)
            } catch let problem as CallBook.Problem where problem.missing && order.count > 1 {
                return .sendMessage(name: query, handle: "", text: text, service: order[1])
            }
        default: return action
        }
    }

    /// Der zweite Haupt-Messenger, wenn die Person im ersten fehlt und der Benutzer keinen Dienst genannt hat.
    static func second(for action: Action, after error: Error) async throws -> Action? {
        guard case .sendMessage(let name, _, let text, nil) = action, let missing = error as? NotFoundThere,
              let next = MessengerConfig.load().order.dropFirst().first, next != missing.service else { return nil }
        return try await resolve(.sendMessage(name: name, handle: "", text: text, service: next))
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
        let denied = CallBook.Problem(L("No access to Contacts: System Settings › Privacy & Security › Contacts › \(AppHome.listedName).", "Kein Zugriff auf Kontakte: Systemeinstellungen › Datenschutz & Sicherheit › Kontakte › \(AppHome.listedName)."))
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
