import Foundation
import SidelightCore

/// Startet LM Studio bei Bedarf, damit niemand vorher ein Terminal öffnen muss.
enum LocalServer {
    private static let lms = NSHomeDirectory() + "/.lmstudio/bin/lms"

    private static func answers(_ server: String) async -> Bool {
        guard let base = LocalModel.servers[server], let url = URL(string: base + "/v1/models") else { return false }
        var r = URLRequest(url: url)
        r.timeoutInterval = 2
        return ((try? await URLSession.shared.data(for: r))?.1 as? HTTPURLResponse)?.statusCode == 200
    }

    static func startLMStudio() async {
        guard !(await answers("LM Studio")), FileManager.default.isExecutableFile(atPath: lms) else { return }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: lms)
            // Nur für diesen Mac erreichbar, nicht im WLAN.
            p.arguments = ["server", "start", "--port", "1234", "--bind", "127.0.0.1"]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            p.terminationHandler = { _ in c.resume() }
            do { try p.run() } catch { p.terminationHandler = nil; c.resume() }
        }
    }

    /// `false`, wenn der Server des Modells auch danach nicht antwortet.
    @discardableResult
    static func start(for model: LocalModel) async -> Bool {
        if await answers(model.server) { return true }
        guard model.server == "LM Studio" else { return false }
        await startLMStudio()
        return await answers(model.server)
    }
}
