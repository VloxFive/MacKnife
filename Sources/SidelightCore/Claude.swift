import Foundation

public typealias JSON = [String: Any]

public struct ToolCall {
    public let id: String
    public let name: String
    public let input: JSON
    public init(id: String, name: String, input: JSON) { self.id = id; self.name = name; self.input = input }
}

public struct Source: Equatable, Sendable {
    public let url: String, title: String
}

public struct Reply {
    /// Inhaltsblöcke unverändert, damit sie zurückgeschickt werden können (inkl. Denkblöcke).
    public var content: [JSON] = []
    public var stopReason = ""
    public var usage: [String: Int] = [:]
    public var toolCalls: [ToolCall] {
        content.compactMap { b in
            guard b["type"] as? String == "tool_use", let id = b["id"] as? String, let n = b["name"] as? String else { return nil }
            return ToolCall(id: id, name: n, input: b["input"] as? JSON ?? [:])
        }
    }
    /// Zitierte Webseiten, ohne Doppelte. Die API verlangt, sie mit anzuzeigen.
    public var sources: [Source] {
        var found: [Source] = []
        for c in content.flatMap({ $0["citations"] as? [JSON] ?? [] }) {
            guard let url = c["url"] as? String, !found.contains(where: { $0.url == url }) else { continue }
            found.append(Source(url: url, title: c["title"] as? String ?? url))
        }
        return found
    }
    public var searches: [String] {
        content.compactMap { $0["type"] as? String == "server_tool_use" ? ($0["input"] as? JSON)?["query"] as? String : nil }
    }
    public var text: String { content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined() }
}

public enum ClaudeError: LocalizedError {
    case http(Int, String), stream(String), incomplete, local(String)
    public var errorDescription: String? {
        switch self {
        case .http(401, _): return L("Invalid API key. Please check it in the settings.", "API-Key ungültig. Bitte in den Einstellungen prüfen.")
        case .http(let code, let msg): return L("API error", "API-Fehler") + " \(code): \(msg)"
        case .stream(let msg): return L("API error", "API-Fehler") + ": \(msg)"
        case .local(let msg): return L("Local AI", "Lokale KI") + ": \(msg)"
        case .incomplete: return L("The API’s answer was cut off.", "Die Antwort der API brach ab.")
        }
    }
}

/// Setzt die SSE-Ereignisse eines Streams zu einer Antwort zusammen.
public struct StreamAssembler {
    public private(set) var reply = Reply()
    public private(set) var finished = false
    private var partialInput: [Int: String] = [:]

    public init() {}

    /// `line` ist eine Zeile des Streams; nur `data:`-Zeilen zählen.
    public mutating func feed(_ line: String) throws {
        guard line.hasPrefix("data:"),
              let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces).data(using: .utf8),
              let event = try JSONSerialization.jsonObject(with: data) as? JSON,
              let type = event["type"] as? String else { return }
        let index = event["index"] as? Int ?? 0
        switch type {
        case "message_start":
            merge((event["message"] as? JSON)?["usage"])
        case "content_block_start":
            guard var block = event["content_block"] as? JSON else { return }
            while reply.content.count <= index { reply.content.append([:]) }
            if block["type"] as? String == "tool_use" { block["input"] = JSON() }
            reply.content[index] = block
        case "content_block_delta":
            guard index < reply.content.count, let delta = event["delta"] as? JSON else { return }
            switch delta["type"] as? String {
            case "text_delta": append("text", delta["text"], index)
            case "thinking_delta": append("thinking", delta["thinking"], index)
            case "signature_delta": append("signature", delta["signature"], index)
            case "citations_delta":
                if let c = delta["citation"] as? JSON { reply.content[index]["citations"] = (reply.content[index]["citations"] as? [JSON] ?? []) + [c] }
            case "input_json_delta": partialInput[index, default: ""] += delta["partial_json"] as? String ?? ""
            default: break
            }
        case "content_block_stop":
            if let raw = partialInput.removeValue(forKey: index), !raw.isEmpty, index < reply.content.count {
                guard let obj = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? JSON else { throw ClaudeError.incomplete }
                reply.content[index]["input"] = obj
            }
        case "message_delta":
            if let reason = (event["delta"] as? JSON)?["stop_reason"] as? String { reply.stopReason = reason }
            merge(event["usage"])
        case "message_stop":
            finished = true
        case "error":
            throw ClaudeError.stream((event["error"] as? JSON)?["message"] as? String ?? L("unknown", "unbekannt"))
        default:
            break
        }
    }

    private mutating func append(_ key: String, _ value: Any?, _ i: Int) {
        reply.content[i][key] = (reply.content[i][key] as? String ?? "") + (value as? String ?? "")
    }
    private mutating func merge(_ usage: Any?) {
        for (k, v) in usage as? JSON ?? [:] { if let n = v as? Int { reply.usage[k] = n } }
    }
}

public protocol ClaudeTransport {
    func send(_ body: JSON) async throws -> Reply
}

public struct ClaudeAPI: ClaudeTransport {
    let key: String
    let base: String
    let local: Bool
    public init(key: String) { self.key = key; base = "https://api.anthropic.com"; local = false }
    /// Der Server auf diesem Mac prüft den Schlüssel nicht; der echte wird nie mitgeschickt.
    public init(local model: LocalModel) { key = "lokal"; base = model.base?.absoluteString ?? ""; local = true }
    public init(localBase: String, key: String) { self.key = key; base = localBase; local = true }

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c)
    }()

    /// Beim ersten Mal lädt der Server erst das Modell, und lange Fenstertexte brauchen lokal ihre Zeit.
    static let localSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 300
        return URLSession(configuration: c)
    }()

    private func request(_ path: String) -> URLRequest {
        var r = URLRequest(url: URL(string: base + "/v1/" + path)!)
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        return r
    }

    /// Baut die Verbindung vorab auf (spart den TLS-Handshake beim ersten Befehl).
    public func warmUp() async {
        _ = try? await Self.session.data(for: request("models?limit=1"))
    }

    public func send(_ body: JSON) async throws -> Reply {
        var r = request("messages")
        r.httpMethod = "POST"
        if local { r.timeoutInterval = 300 }
        r.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        let (bytes, response) = try await (local ? Self.localSession : Self.session).bytes(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status != 200 {
            var text = ""
            for try await line in bytes.lines { text += line }
            let msg = ((try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? JSON).flatMap { ($0["error"] as? JSON)?["message"] as? String }
            if local { throw ClaudeError.local(msg ?? String(text.prefix(200))) }
            throw ClaudeError.http(status, msg ?? String(text.prefix(200)))
        }
        var assembler = StreamAssembler()
        for try await line in bytes.lines {
            try assembler.feed(line)
            if assembler.finished { return assembler.reply }
        }
        throw ClaudeError.incomplete
    }
}
