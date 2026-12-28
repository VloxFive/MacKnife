import Foundation

public final class ActionLog: @unchecked Sendable {
    public let url: URL
    private let lock = NSLock()

    public init(url: URL) {
        self.url = url
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
    }

    public static func redact(_ s: String) -> String {
        // Schlüssel aller Anbieter. „sk-“ nur am Wortanfang, sonst träfe es auch „task-…“.
        s.replacingOccurrences(of: "(?<![A-Za-z0-9])(sk-ant-[A-Za-z0-9_-]+|(sk|xai|pplx)-[A-Za-z0-9_*-]{16,}|LLM[_|][A-Za-z0-9_|-]{16,}|AIza[A-Za-z0-9_-]{20,}|AQ\\.[A-Za-z0-9_-]{20,})",
                               with: "[API-KEY]", options: .regularExpression)
    }

    public func write(_ kind: String, _ text: String, ms: Int? = nil) {
        var entry: [String: Any] = ["time": ISO8601DateFormatter().string(from: Date()), "kind": kind, "text": Self.redact(text)]
        if let ms { entry["ms"] = ms }
        guard var data = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        data.append(0x0A)
        lock.lock(); defer { lock.unlock() }
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: data)
    }
}
