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
        s.replacingOccurrences(of: "sk-ant-[A-Za-z0-9_-]+", with: "[API-KEY]", options: .regularExpression)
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
