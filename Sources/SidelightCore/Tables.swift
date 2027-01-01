import Foundation

/// Tabellen, Daten und Untertitel umwandeln. Nur Text rein, Text raus.
public enum Tables {
    /// CSV nach RFC 4180: Anführungszeichen, Zeilenumbrüche in Feldern.
    public static func parse(_ text: String, separator: Character) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        // „\r\n“ ist in Swift ein einziges Zeichen.
        let text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var i = text.hasPrefix("\u{FEFF}") ? text.index(after: text.startIndex) : text.startIndex
        while i < text.endIndex {
            let c = text[i]
            i = text.index(after: i)
            if quoted {
                if c != "\"" { field.append(c) }
                else if i < text.endIndex, text[i] == "\"" { field.append("\""); i = text.index(after: i) }
                else { quoted = false }
            } else if c == "\"", field.isEmpty { quoted = true }
            else if c == separator { row.append(field); field = "" }
            else if c == "\n" { row.append(field); rows.append(row); row = []; field = "" }
            else { field.append(c) }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }
    /// Deutsche Programme trennen mit Semikolon, weil das Komma in Zahlen steckt.
    public static func separator(_ text: String) -> Character {
        let line = text.prefix { !$0.isNewline }
        return [";", "\t", ","].max { a, b in line.filter { $0 == a }.count < line.filter { $0 == b }.count }.flatMap { c in line.contains(c) ? c : nil } ?? ","
    }
    public static func write(_ rows: [[String]], separator: Character) -> String {
        rows.map { $0.map { f in
            f.contains(where: { $0 == separator || $0 == "\"" || $0.isNewline }) ? "\"" + f.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : f
        }.joined(separator: String(separator)) }.joined(separator: "\n") + "\n"
    }
    /// Erste Zeile = Namen der Felder.
    public static func objects(_ rows: [[String]]) -> [[(String, String)]] {
        guard let head = rows.first else { return [] }
        return rows.dropFirst().filter { $0 != [""] }.map { row in head.indices.map { (head[$0].isEmpty ? "Column \($0 + 1)" : head[$0], $0 < row.count ? row[$0] : "") } }
    }
    public static func json(_ rows: [[String]]) -> String {
        let q = { (s: String) -> String in String(decoding: (try? JSONSerialization.data(withJSONObject: s, options: [.fragmentsAllowed, .withoutEscapingSlashes])) ?? Data(), as: UTF8.self) }
        // Zahlen bleiben Text: „007“ oder Telefonnummern würden sonst verändert.
        return "[\n" + objects(rows).map { "  {" + $0.map { "\(q($0.0)): \(q($0.1))" }.joined(separator: ", ") + "}" }.joined(separator: ",\n") + "\n]\n"
    }
    public static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    public static func html(_ rows: [[String]], title: String) -> String {
        let cells = { (row: [String], tag: String) in "<tr>" + row.map { "<\(tag)>\(escape($0))</\(tag)>" }.joined() + "</tr>" }
        return "<!DOCTYPE html>\n<html><head><meta charset=\"utf-8\"><title>\(escape(title))</title><style>body{font:14px -apple-system,sans-serif}table{border-collapse:collapse}td,th{border:1px solid #bbb;padding:4px 8px;text-align:left}</style></head><body><table>\n"
            + (rows.first.map { cells($0, "th") + "\n" } ?? "") + rows.dropFirst().map { cells($0, "td") }.joined(separator: "\n") + "\n</table></body></html>\n"
    }

    // MARK: Excel

    /// „A“, „B“, …, „AA“
    static func column(_ index: Int) -> String {
        var n = index, s = ""
        repeat { s = String(UnicodeScalar(UInt8(65 + n % 26))) + s; n = n / 26 - 1 } while n >= 0
        return s
    }
    static func index(_ reference: String) -> Int? {
        let letters = reference.prefix { $0.isLetter }
        guard !letters.isEmpty else { return nil }
        return letters.uppercased().unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 } - 1
    }
    /// Die Dateien, aus denen eine einfache xlsx besteht.
    public static func xlsx(_ rows: [[String]]) -> [(path: String, text: String)] {
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n", ns = "http://schemas.openxmlformats.org/"
        let clean = { (s: String) in escape(String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 32 || [9, 10, 13].contains($0.value) }))) }
        let body = rows.enumerated().map { r, row in
            "<row r=\"\(r + 1)\">" + row.enumerated().filter { !$1.isEmpty }.map { c, v in
                // Nur eindeutige Zahlen als Zahl, sonst gingen führende Nullen und lange Nummern verloren.
                v.wholeMatch(of: #/-?(0|[1-9]\d{0,14})(\.\d{1,10})?/#) != nil ? "<c r=\"\(column(c))\(r + 1)\"><v>\(v)</v></c>"
                    : "<c r=\"\(column(c))\(r + 1)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(clean(v))</t></is></c>"
            }.joined() + "</row>"
        }.joined()
        return [
            ("[Content_Types].xml", head + "<Types xmlns=\"\(ns)package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>"),
            ("_rels/.rels", head + "<Relationships xmlns=\"\(ns)package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(ns)officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"),
            ("xl/workbook.xml", head + "<workbook xmlns=\"\(ns)spreadsheetml/2006/main\" xmlns:r=\"\(ns)officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"),
            ("xl/_rels/workbook.xml.rels", head + "<Relationships xmlns=\"\(ns)package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(ns)officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/></Relationships>"),
            ("xl/worksheets/sheet1.xml", head + "<worksheet xmlns=\"\(ns)spreadsheetml/2006/main\"><sheetData>\(body)</sheetData></worksheet>"),
        ]
    }
    /// Liest das erste Blatt. Datumswerte kommen als Zahl, weil Excel sie so speichert.
    public static func readXLSX(sheet: Data, strings: Data?) -> [[String]] {
        final class Reader: NSObject, XMLParserDelegate {
            var shared: [String] = [], rows: [[String]] = [], row: [String] = []
            var text = "", kind = "", at = 0, take = false, item = ""
            func parser(_ p: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
                switch name {
                case "si": item = ""
                case "row":
                    row = []
                    // Leere Zeilen stehen nicht in der Datei.
                    if let n = a["r"].flatMap(Int.init), n <= 1_048_576 { while rows.count < n - 1 { rows.append([]) } }
                case "c": kind = a["t"] ?? ""; at = a["r"].flatMap(Tables.index) ?? row.count; text = ""
                case "v", "t": take = true; if name == "v" { text = "" }
                default: break
                }
            }
            func parser(_ p: XMLParser, foundCharacters s: String) { if take { text += s; item += s } }
            func parser(_ p: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
                switch name {
                case "v", "t": take = false
                case "si": shared.append(item); text = ""
                case "c":
                    guard at < 16_384 else { return }
                    while row.count <= at { row.append("") }
                    row[at] = kind == "s" ? Int(text).flatMap { shared.indices.contains($0) ? shared[$0] : nil } ?? "" : kind == "b" ? (text == "1" ? "TRUE" : "FALSE") : text
                case "row": rows.append(row)
                default: break
                }
            }
        }
        let reader = Reader()
        for data in [strings, sheet].compactMap({ $0 }) { let p = XMLParser(data: data); p.delegate = reader; p.parse() }
        let width = reader.rows.map(\.count).max() ?? 0
        return reader.rows.map { $0 + Array(repeating: "", count: width - $0.count) }
    }

    // MARK: Daten

    public static func yaml(_ value: Any, _ indent: Int = 0) -> String {
        let pad = String(repeating: "  ", count: indent)
        func scalar(_ v: Any) -> String {
            if v is NSNull { return "null" }
            if let n = v as? NSNumber { return CFGetTypeID(n) == CFBooleanGetTypeID() ? (n.boolValue ? "true" : "false") : "\(n)" }
            if let d = v as? Date { return d.ISO8601Format() }
            if let d = v as? Data { return "!!binary " + d.base64EncodedString() }
            // JSON-Text ist immer auch gültiges YAML.
            return String(decoding: (try? JSONSerialization.data(withJSONObject: "\(v)", options: [.fragmentsAllowed, .withoutEscapingSlashes])) ?? Data(), as: UTF8.self)
        }
        func isNested(_ v: Any) -> Bool { (v as? [String: Any])?.isEmpty == false || (v as? [Any])?.isEmpty == false }
        func empty(_ v: Any) -> String { v is [String: Any] ? "{}" : v is [Any] ? "[]" : scalar(v) }
        if let d = value as? [String: Any], !d.isEmpty {
            return d.sorted { $0.key < $1.key }.map { pad + scalar($0.key) + ":" + (isNested($0.value) ? "\n" + yaml($0.value, indent + 1) : " " + empty($0.value) + "\n") }.joined()
        }
        if let a = value as? [Any], !a.isEmpty { return a.map { pad + "-" + (isNested($0) ? "\n" + yaml($0, indent + 1) : " " + empty($0) + "\n") }.joined() }
        return pad + empty(value) + "\n"
    }
    /// Liste gleichartiger Objekte als Tabelle. nil: die Daten sind anders aufgebaut.
    public static func rows(_ value: Any) -> [[String]]? {
        guard let list = value as? [[String: Any]], !list.isEmpty else { return nil }
        let keys = Set(list.flatMap(\.keys)).sorted()
        return [keys] + list.map { o in keys.map { k in
            guard let v = o[k], !(v is NSNull) else { return "" }
            if v is [Any] || v is [String: Any] { return String(decoding: (try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data(), as: UTF8.self) }
            if let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            return "\(v)"
        } }
    }
    /// plist kennt Datum und Daten, JSON nicht.
    public static func plain(_ value: Any) -> Any {
        if let d = value as? [String: Any] { return d.mapValues(plain) }
        if let a = value as? [Any] { return a.map(plain) }
        if let d = value as? Date { return d.ISO8601Format() }
        if let d = value as? Data { return d.base64EncodedString() }
        return value
    }
    /// plist kennt kein null.
    public static func withoutNull(_ value: Any) -> Any {
        if let d = value as? [String: Any] { return d.filter { !($0.value is NSNull) }.mapValues(withoutNull) }
        if let a = value as? [Any] { return a.filter { !($0 is NSNull) }.map(withoutNull) }
        return value
    }

    // MARK: Untertitel

    public static func vtt(fromSRT text: String) -> String {
        "WEBVTT\n\n" + text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}").union(.whitespacesAndNewlines))
            .replacing(#/(\d{2}:\d{2}:\d{2}),(\d{3})/#) { "\($0.1).\($0.2)" } + "\n"
    }
    public static func srt(fromVTT text: String) -> String {
        let blocks = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n").compactMap { block -> String? in
            let lines = block.components(separatedBy: "\n")
            guard let i = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let times = lines[i].matches(of: #/(?:(\d{2,}):)?(\d{2}):(\d{2})\.(\d{3})/#).prefix(2).map { "\($0.1 ?? "00"):\($0.2):\($0.3),\($0.4)" }
            guard times.count == 2 else { return nil }
            return times.joined(separator: " --> ") + "\n" + lines[(i + 1)...].joined(separator: "\n").replacing(#/<[^>]+>/#, with: "").trimmingCharacters(in: .newlines)
        }
        return blocks.enumerated().map { "\($0 + 1)\n\($1)\n" }.joined(separator: "\n")
    }
}
