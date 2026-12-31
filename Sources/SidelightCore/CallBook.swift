import Foundation

/// Sucht zu einem gesprochenen Namen genau eine Nummer oder E-Mail. Im Zweifel Fehler, nie raten.
public enum CallBook {
    public struct Entry: Sendable {
        public var name: String
        public var aliases: [String]
        public var phones: [(label: String, value: String)]
        public var emails: [String]
        public init(name: String, aliases: [String] = [], phones: [(label: String, value: String)] = [], emails: [String] = []) {
            self.name = name; self.aliases = aliases; self.phones = phones; self.emails = emails
        }
    }

    public struct Problem: LocalizedError, Equatable {
        public let errorDescription: String?
        /// Es gibt niemanden mit diesem Namen (im Unterschied zu „mehrere passen“).
        public let missing: Bool
        public init(_ m: String, missing: Bool = false) { errorDescription = m; self.missing = missing }
    }

    /// Direkt getippte Nummer oder E-Mail, sonst nil.
    public static func direct(_ query: String) -> String? {
        if query.range(of: "^[^@\\s/?#:]+@[^@\\s/?#:]+\\.[a-zA-Z]{2,}$", options: .regularExpression) != nil { return query }
        guard query.range(of: "^\\+?[0-9 ()/-]{3,}$", options: .regularExpression) != nil else { return nil }
        return number(query)
    }

    /// Sucht den bestehenden Chat mit dieser Nummer oder E-Mail. Er kennt den richtigen Dienst (iMessage, SMS, RCS).
    /// Kennungen sehen so aus: „any;-;+436601234567“. Nur bei genau einem Treffer, sonst nil.
    public static func chat(for handle: String, in ids: [String]) -> String? {
        func address(_ id: String) -> String? { id.components(separatedBy: ";-;").count == 2 ? id.components(separatedBy: ";-;")[1] : nil }
        let exact = ids.filter { address($0)?.lowercased() == handle.lowercased() }
        if !exact.isEmpty { return exact.count == 1 ? exact[0] : nil }
        guard !handle.contains("@") else { return nil }
        // Im Kontakt steht oft „0660 …“ oder „0043 …“, im Chat immer „+43660…“.
        if handle.hasPrefix("00") { return chat(for: "+" + handle.dropFirst(2), in: ids) }
        guard handle.hasPrefix("0") else { return nil }
        let local = handle.dropFirst()
        guard local.count >= 8 else { return nil }
        let hits = ids.filter { id in
            guard let a = address(id), a.hasPrefix("+"), a.hasSuffix(local) else { return false }
            return (1...3).contains(a.count - 1 - local.count)
        }
        return hits.count == 1 ? hits[0] : nil
    }

    static func number(_ s: String) -> String { s.filter { $0.isASCII && ($0.isNumber || $0 == "+") } }

    public static func pick(_ query: String, from entries: [Entry]) throws -> (name: String, handle: String) {
        func key(_ s: String) -> String {
            s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).trimmingCharacters(in: .whitespaces)
        }
        let q = key(query)
        var hits = entries.filter { e in ([e.name] + e.aliases).contains { key($0) == q } }
        if hits.isEmpty { hits = entries.filter { key($0.name).hasPrefix(q + " ") } }
        guard let e = hits.first else { throw Problem(L("No contact “\(query)” found.", "Kein Kontakt „\(query)“ gefunden."), missing: true) }
        guard hits.count == 1 else {
            let names = hits.map(\.name).joined(separator: ", ")
            throw Problem(L("Several contacts match: \(names). Please say the full name.", "Mehrere Kontakte passen: \(names). Bitte den ganzen Namen sagen."))
        }
        // Dieselbe Nummer steht oft doppelt drin.
        func unique(_ values: [String]) -> [String] { values.reduce(into: []) { if !$1.isEmpty && !$0.contains($1) { $0.append($1) } } }
        let mobile = unique(e.phones.filter { p in ["mobile", "iphone"].contains { key(p.label).contains($0) } }.map { number($0.value) })
        let phones = unique(e.phones.map { number($0.value) })
        let emails = unique(e.emails)
        for list in [mobile, phones, emails] {
            if list.count == 1 { return (e.name, list[0]) }
            if list.count > 1 { throw Problem(L("\(e.name) has several numbers or addresses. Type the number you want.", "\(e.name) hat mehrere Nummern oder Adressen. Tipp die gewünschte Nummer ein.")) }
        }
        throw Problem(L("\(e.name) has no number or email.", "\(e.name) hat keine Nummer oder E-Mail."))
    }
}
