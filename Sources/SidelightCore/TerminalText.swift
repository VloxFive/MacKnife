import Foundation

/// Ausgabe eines Befehls als reiner Text: ohne Farben und Cursorbefehle, mit Obergrenze.
public struct TerminalText: Equatable, Sendable {
    public private(set) var lines: [String] = [""]
    /// Der Zeiger steht nach `\r` am Zeilenanfang: Was folgt, ersetzt die Zeile (Fortschrittsanzeigen).
    private var restart = false
    private var escape = "", inEscape = false
    private var rest: [UInt8] = []
    public static let maxLines = 500, maxWidth = 2000
    public init() {}

    public var text: String { lines.joined(separator: "\n") }
    public var isEmpty: Bool { lines == [""] }

    public mutating func append(_ data: Data) {
        // Ein Zeichen kann auf zwei Stücke verteilt ankommen.
        var bytes = rest + data
        rest = []
        var tail = 0
        for back in 1...3 where bytes.count >= back {
            let b = bytes[bytes.count - back]
            if b & 0xC0 == 0x80 { continue }
            let need = b >= 0xF0 ? 4 : b >= 0xE0 ? 3 : b >= 0xC0 ? 2 : 1
            if need > back { tail = back }
            break
        }
        if tail > 0 { rest = Array(bytes.suffix(tail)); bytes.removeLast(tail) }
        append(String(decoding: bytes, as: UTF8.self))
    }
    public mutating func append(_ s: String) {
        var line = lines.removeLast()
        for u in s.unicodeScalars {
            if inEscape { finish(u); continue }
            switch u {
            case "\u{1B}": inEscape = true; escape = ""
            case "\n": lines.append(line); line = ""; restart = false
                if lines.count > Self.maxLines * 2 { lines.removeFirst(Self.maxLines) }
            case "\r": restart = true
            case "\u{08}": if !line.isEmpty { line.unicodeScalars.removeLast() }
            case "\t": put("    ", &line)
            default: if u.value >= 32, u.value != 127 { put(String(u), &line) }
            }
        }
        lines.append(line)
        if lines.count > Self.maxLines { lines.removeFirst(lines.count - Self.maxLines) }
    }
    private mutating func put(_ s: String, _ line: inout String) {
        if restart { line = ""; restart = false }
        if line.utf8.count < Self.maxWidth { line += s }
    }
    /// CSI endet mit einem Buchstaben, OSC (Fenstertitel) mit BEL oder ESC \.
    private mutating func finish(_ u: Unicode.Scalar) {
        if escape.isEmpty { escape = String(u); if u != "[", u != "]", u != "(", u != ")" { inEscape = false }; return }
        switch escape.first {
        case "[": if (0x40...0x7E).contains(u.value) { inEscape = false }
        case "]": if u == "\u{07}" || u == "\\" { inEscape = false }
        default: inEscape = false
        }
    }
}

/// Zuletzt eingegebene Befehle, mit den Pfeiltasten wie im Terminal. Nur im Arbeitsspeicher.
public struct CommandHistory: Equatable, Sendable {
    public private(set) var items: [String] = []
    private var at: Int?, draft = ""
    public init() {}
    public mutating func add(_ s: String) {
        at = nil; draft = ""
        guard items.last != s else { return }
        items.append(s)
        if items.count > 100 { items.removeFirst() }
    }
    public mutating func up(_ current: String) -> String {
        guard !items.isEmpty else { return current }
        if at == nil { draft = current }
        at = max(0, (at ?? items.count) - 1)
        return items[at!]
    }
    public mutating func down(_ current: String) -> String {
        guard let i = at else { return current }
        if i + 1 < items.count { at = i + 1; return items[i + 1] }
        at = nil
        return draft
    }
}
