import Foundation

/// Eine KI, die auf diesem Mac läuft. LM Studio und Ollama sprechen dieselbe Schnittstelle wie Anthropic.
public struct LocalModel: Codable, Hashable, Sendable {
    public let server: String, id: String
    public init(server: String, id: String) { self.server = server; self.id = id }

    public static let servers = ["LM Studio": "http://127.0.0.1:1234", "Ollama": "http://127.0.0.1:11434"]
    public var base: URL? { Self.servers[server].flatMap(URL.init) }
    public var title: String { "\(id) (\(server))" }

    private static let key = "localModel"
    public static func load(_ defaults: UserDefaults = .standard) -> LocalModel? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(LocalModel.self, from: $0) }
    }
    public func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    /// Antwort von `/v1/models`. Einbettungsmodelle können nicht antworten.
    static func parse(_ data: Data, server: String) -> [LocalModel] {
        let list = ((try? JSONSerialization.jsonObject(with: data)) as? JSON)?["data"] as? [JSON] ?? []
        return list.compactMap { $0["id"] as? String }.filter { !$0.lowercased().contains("embed") }.map { LocalModel(server: server, id: $0) }
    }

    /// Alle Modelle der laufenden Server.
    public static func available() async -> [LocalModel] {
        var found: [LocalModel] = []
        for (server, base) in servers.sorted(by: { $0.key < $1.key }) {
            var r = URLRequest(url: URL(string: base + "/v1/models")!)
            r.timeoutInterval = 2
            if let (data, response) = try? await ClaudeAPI.session.data(for: r), (response as? HTTPURLResponse)?.statusCode == 200 {
                found += parse(data, server: server)
            }
        }
        return found
    }
}
