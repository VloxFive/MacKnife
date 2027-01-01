import Foundation

/// Text für das Protokoll. Nimmt nur feste Texte aus dem Code, Zahlen und die unten erlaubten Angaben an:
/// Eine Variable mit Nachricht, Name oder Befehl einzusetzen lässt schon der Compiler nicht zu.
public struct LogText: ExpressibleByStringInterpolation, Equatable, Sendable {
    let text: String

    public init(stringLiteral value: StaticString) { text = "\(value)" }
    public init(stringInterpolation: StringInterpolation) { text = stringInterpolation.text }

    public struct StringInterpolation: StringInterpolationProtocol {
        fileprivate var text = ""
        public init(literalCapacity: Int, interpolationCount: Int) {}
        public mutating func appendLiteral(_ literal: StaticString) { text += "\(literal)" }
        public mutating func appendInterpolation(_ number: Int) { text += String(number) }
        public mutating func appendInterpolation(_ other: LogText) { text += other.text }
        /// Name einer installierten oder laufenden App, nie ein Name, den die KI oder der Benutzer nur genannt hat.
        public mutating func appendInterpolation(app: String) {
            let name = app.components(separatedBy: .newlines).joined(separator: " ").prefix(60)
            text += name.isEmpty ? "unknown app" : String(name)
        }
        /// Werkzeugnamen kommen von der KI: nur die bekannten, sonst stünde dort beliebiger Text.
        public mutating func appendInterpolation(tool: String, of known: [JSON]) {
            text += known.contains { $0["name"] as? String == tool } ? tool : "unknown tool"
        }
        /// Nur Art und Nummer. Die Meldung selbst kann Namen, Nummern, Dateien oder Fenstertext enthalten.
        public mutating func appendInterpolation(error: Error) { text += LogText.describe(error) }
    }

    private static let systemDomains: Set<String> = [NSCocoaErrorDomain, NSPOSIXErrorDomain, NSURLErrorDomain, NSOSStatusErrorDomain, NSMachErrorDomain]

    private static func describe(_ error: Error) -> String {
        switch error {
        case let e as LogPlaced: return "stopped at \(e.logPlace.text)"
        case let e as GateError:
            switch e {
            case .denied: return "not allowed"
            case .rejected: return "declined"
            case .stepLimit: return "step limit"
            }
        case ClaudeError.http(let code, _): return "Claude HTTP \(code)"
        case is ClaudeError: return "ClaudeError"
        case let e as CloudError:
            switch e {
            case .badKey(let p): return "\(p.rawValue) key rejected"
            case .noCredit(let p): return "\(p.rawValue) no credit"
            case .tooMany(let p): return "\(p.rawValue) too many requests"
            case .incomplete(let p): return "\(p.rawValue) incomplete answer"
            case .api(let p, let code, _): return "\(p.rawValue) HTTP \(code)"
            }
        default:
            let e = error as NSError
            return systemDomains.contains(e.domain) ? "\(e.domain) \(e.code)" : String(describing: type(of: error))
        }
    }
}

/// Fehler, deren Meldung privat sein kann, nennen dem Protokoll stattdessen ihre Stelle im Code.
public protocol LogPlaced: Error {
    var logPlace: LogText { get }
}

/// Protokoll auf diesem Mac: Art der Aktion, App, Ergebnis und Dauer, nie Inhalte. Einträge verschwinden nach 30 Tagen.
public final class ActionLog: @unchecked Sendable {
    public static let maxDays = 30
    public static let maxBytes = 1_000_000
    /// Bis 1.1 standen Befehle, Nachrichten und Nummern im Protokoll. Einträge ohne diese Kennung werden deshalb entfernt,
    /// auch wenn zwischendurch noch einmal eine ältere Version lief.
    static let format = 2

    public let url: URL
    private let lock = NSLock()
    private let limit: Int
    private let now: () -> Date
    private var cleaned = Date.distantPast

    public init(url: URL, maxBytes: Int = ActionLog.maxBytes, now: @escaping () -> Date = Date.init) {
        self.url = url; limit = maxBytes; self.now = now
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        lock.lock(); defer { lock.unlock() }
        create()
        clean()
    }

    public static func redact(_ s: String) -> String {
        // Schlüssel aller Anbieter. „sk-“ nur am Wortanfang, sonst träfe es auch „task-…“.
        s.replacingOccurrences(of: "(?<![A-Za-z0-9])(sk-ant-[A-Za-z0-9_-]+|(sk|xai|pplx)-[A-Za-z0-9_*-]{16,}|LLM[_|][A-Za-z0-9_|-]{16,}|AIza[A-Za-z0-9_-]{20,}|AQ\\.[A-Za-z0-9_-]{20,})",
                               with: "[API-KEY]", options: .regularExpression)
    }

    public func write(_ kind: StaticString, _ text: LogText, ms: Int? = nil) {
        var entry: [String: Any] = ["v": Self.format, "time": ISO8601DateFormatter().string(from: now()), "kind": "\(kind)", "text": Self.redact(text.text)]
        if let ms { entry["ms"] = ms }
        guard var data = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        data.append(0x0A)
        lock.lock(); defer { lock.unlock() }
        create()
        // MacKnife läuft oft wochenlang durch, das Aufräumen beim Start reicht nicht.
        if abs(now().timeIntervalSince(cleaned)) > 86_400 { clean() }
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.write(contentsOf: data)
        try? h.close()
        if Int(size) + data.count > limit { clean() }
    }

    /// Löscht alle Einträge. `false`, wenn es nicht ging.
    @discardableResult
    public func clear() -> Bool {
        lock.lock(); defer { lock.unlock() }
        create()
        return replace(with: Data())
    }

    private func create() {
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
    }

    /// Behält nur Einträge im heutigen Format, die höchstens 30 Tage alt sind, und bei zu großer Datei nur die neuesten.
    private func clean() {
        cleaned = now()
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return }
        let oldest = now().addingTimeInterval(-Double(Self.maxDays) * 86_400), dates = ISO8601DateFormatter()
        var kept = data.split(separator: 0x0A).filter { line in
            guard let entry = (try? JSONSerialization.jsonObject(with: Data(line))) as? JSON, entry["v"] as? Int == Self.format,
                  let time = (entry["time"] as? String).flatMap(dates.date) else { return false }
            return time >= oldest
        }
        var size = kept.reduce(0) { $0 + $1.count + 1 }
        if size > limit {
            // Gleich auf die Hälfte, sonst müsste danach jeder Eintrag aufräumen.
            var drop = 0
            while drop < kept.count, size > limit / 2 { size -= kept[drop].count + 1; drop += 1 }
            kept.removeFirst(drop)
        }
        let rest = Data(kept.flatMap { $0 + [0x0A] })
        if rest != data { replace(with: rest) }
    }

    /// An Ort und Stelle, damit die Datei nur für den eigenen Benutzer lesbar bleibt.
    @discardableResult
    private func replace(with data: Data) -> Bool {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        guard let h = try? FileHandle(forWritingTo: url) else { return false }
        defer { try? h.close() }
        do { try h.truncate(atOffset: 0); try h.write(contentsOf: data); return true } catch { return false }
    }
}
