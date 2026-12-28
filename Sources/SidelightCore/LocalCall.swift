import Foundation

/// Gemma lässt manchmal das Startzeichen weg. Dann kommt der Aufruf als Text an: `open_app{name:<|"|>Safari<|"|>}`.
/// Nur wenn die ganze Antwort so aussieht, wird ein normaler Aufruf daraus; er läuft durch dieselben Sicherheitsregeln.
enum LocalCall {
    static func repair(_ reply: Reply, tools: [JSON]) -> Reply {
        guard reply.toolCalls.isEmpty, reply.stopReason == "end_turn" else { return reply }
        // „Gerne! done“: Das Werkzeug gehört nicht in den Satz.
        if let end = reply.text.range(of: #"(?<=[.!?…])\s+done\s*$"#, options: .regularExpression) {
            var clean = reply
            clean.content = [["type": "text", "text": String(reply.text[..<end.lowerBound])]]
            return clean
        }
        let names = Set(tools.compactMap { $0["name"] as? String })
        var rest = Substring(reply.text.replacingOccurrences(of: "<tool_call|>", with: " ").trimmingCharacters(in: .whitespacesAndNewlines))
        var calls: [JSON] = []
        while !rest.isEmpty {
            let name = rest.prefix { $0.isLetter || $0 == "_" }
            guard names.contains(String(name)) else { return reply }
            rest = rest.dropFirst(name.count)
            var input: JSON = [:]
            if rest.first == "{" {
                guard let parsed = arguments(&rest) else { return reply }
                input = parsed
            } else if !["done", "read_ui", "screenshot"].contains(name) { return reply }
            calls.append(["type": "tool_use", "id": "text_\(UUID().uuidString.prefix(8))", "name": String(name), "input": input])
            rest = rest.drop { $0.isWhitespace }
        }
        guard !calls.isEmpty else { return reply }
        var fixed = reply
        fixed.content = calls
        fixed.stopReason = "tool_use"
        return fixed
    }

    /// `{a:<|"|>Text<|"|>,b:-10,c:true}`; alles andere gilt nicht als Aufruf.
    private static func arguments(_ s: inout Substring) -> JSON? {
        let quote = "<|\"|>"
        var out: JSON = [:]
        s = s.dropFirst()
        while true {
            if s.first == "}" { s = s.dropFirst(); return out }
            let key = s.prefix { $0.isLetter || $0 == "_" }
            s = s.dropFirst(key.count)
            guard !key.isEmpty, s.first == ":" else { return nil }
            s = s.dropFirst()
            if s.hasPrefix(quote) {
                s = s.dropFirst(quote.count)
                guard let end = s.range(of: quote) else { return nil }
                out[String(key)] = String(s[..<end.lowerBound])
                s = s[end.upperBound...]
            } else {
                let raw = String(s.prefix { $0 != "," && $0 != "}" })
                s = s.dropFirst(raw.count)
                if let n = Int(raw) { out[String(key)] = n } else if let b = Bool(raw) { out[String(key)] = b } else { return nil }
            }
            if s.first == "," { s = s.dropFirst() } else if s.first != "}" { return nil }
        }
    }
}
