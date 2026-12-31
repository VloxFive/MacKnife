import Foundation
import SidelightCore

/// Ein Auftrag, den Claude Code für Sidelight bearbeitet. Seine Werkzeugaufrufe kommen über den Socket zurück und laufen
/// durch dieselbe Prüfung wie bei allen anderen Anbietern.
@MainActor
final class ClaudeCodeJob {
    /// Einmalig: Nur die Verbindung, die ihn kennt, darf ohne Touch ID in diesen Auftrag.
    let token = UUID().uuidString + UUID().uuidString
    var connection: MCPSocket.Connection?
    private let tools: Tools
    private var process: Process?
    private var chain: Task<Void, Never>?
    private var outputs: [String] = []
    private var failed = false, unsure = false
    /// Steht das Ergebnis schon fest, braucht es keine weitere Runde.
    private var finished: String?
    private var rejection: Error?

    init(tools: Tools) { self.tools = tools }

    static var url: URL? {
        ClaudeCode.candidates(home: FileManager.default.homeDirectoryForCurrentUser.path)
            .first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// Angemeldet? nil: nicht installiert. Fragt nur das Programm selbst.
    static func signedIn() async -> Bool? {
        guard let url else { return nil }
        return await Task.detached { () -> Bool in
            let p = Process(), out = Pipe()
            p.executableURL = url
            p.arguments = ["auth", "status"]
            p.environment = ClaudeCode.environment(ProcessInfo.processInfo.environment)
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return false }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            return (try? JSONSerialization.jsonObject(with: data) as? JSON)?["loggedIn"] as? Bool == true
        }.value
    }

    /// Werkzeugaufrufe nacheinander, auch wenn Claude mehrere auf einmal schickt.
    func handle(_ call: ToolCall, answer: @escaping (ToolOutput, Bool) -> Void) {
        let previous = chain
        chain = Task {
            await previous?.value
            guard !Task.isCancelled, finished == nil, rejection == nil else { return answer(ToolOutput("Stopped."), true) }
            if call.name == "done" {
                guard !failed, !unsure, !outputs.isEmpty else {
                    return answer(ToolOutput(L("Not finished yet: check the results first.", "Noch nicht fertig: erst die Ergebnisse prüfen.")), true)
                }
                finished = outputs.joined(separator: " ")
                answer(ToolOutput("ok"), false)
                process?.terminate()
                return
            }
            do {
                let out = try await tools.runShowingScreen(call)
                if Agent.readingTools.contains(call.name) { outputs = []; failed = false; unsure = false }
                else { outputs.append(out.text.components(separatedBy: "\n\n<bildschirminhalt")[0]); unsure = unsure || out.needsCheck }
                answer(out, false)
            } catch {
                failed = true
                answer(ToolOutput(error.localizedDescription), true)
                // Abgelehnt oder gestoppt heißt: Schluss, kein Umweg.
                if error is CancellationError || error as? GateError == .rejected || error as? GateError == .stepLimit {
                    rejection = error
                    process?.terminate()
                }
            }
        }
    }

    /// `system` und `config` siehe `ClaudeCode.arguments`. `tools: false` für reine Textaufgaben wie Übersetzen.
    func run(model: String, system: String, input: JSON, useTools: Bool = true,
             onSearch: @escaping (String) -> Void = { _ in }, onSources: @escaping ([Source]) -> Void = { _ in }) async throws -> String {
        guard let url = Self.url else {
            throw Failure(L("Claude Code is not installed on this Mac. See the settings, section AI.", "Claude Code ist auf diesem Mac nicht installiert. Siehe Einstellungen, Abschnitt KI."))
        }
        // Eigener leerer Ordner: So liest Claude Code keine fremden Projektdateien.
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Sidelight/ClaudeCode")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var config: URL?
        if useTools {
            // Datei statt Argument: Argumente kann jedes Programm in der Prozessliste lesen.
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("sidelight-\(UUID().uuidString).json")
            let data = try JSONSerialization.data(withJSONObject: ClaudeCode.config(app: Bundle.main.executablePath ?? "", token: token))
            guard FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) else { throw Failure(L("Could not start Claude Code.", "Claude Code ließ sich nicht starten.")) }
            config = file
        }
        defer { if let config { try? FileManager.default.removeItem(at: config) } }

        let p = Process(), stdin = Pipe(), stdout = Pipe()
        p.executableURL = url
        p.arguments = ClaudeCode.arguments(model: model, system: system, config: config?.path)
        p.environment = ClaudeCode.environment(ProcessInfo.processInfo.environment)
        p.currentDirectoryURL = folder
        p.standardInput = stdin
        p.standardOutput = stdout
        p.standardError = FileHandle.nullDevice
        var line = try JSONSerialization.data(withJSONObject: input)
        line.append(0x0A)
        try p.run()
        process = p
        defer { chain?.cancel(); if p.isRunning { p.terminate() }; process = nil }
        // Abseits des Hauptthreads: Ein Ausschnitt ist größer als der Puffer der Pipe.
        Task.detached { [line] in
            try? stdin.fileHandleForWriting.write(contentsOf: line)
            try? stdin.fileHandleForWriting.close()
        }
        var answer: String?
        try await withTaskCancellationHandler {
            for try await text in stdout.fileHandleForReading.bytes.lines {
                switch ClaudeCode.event(text) {
                case .search(let query): onSearch(query)
                case .sources(let sources): onSources(sources)
                case .result(let text): answer = text
                case .failed(let message): if finished == nil, rejection == nil { throw Failure(message) }
                case .ignore: break
                }
                if answer != nil { break }
            }
        } onCancel: { p.terminate() }
        try Task.checkCancellation()
        if let rejection { throw rejection }
        if let finished { return finished }
        guard let answer else { throw Failure(L("Claude Code ended without an answer.", "Claude Code hat ohne Antwort beendet.")) }
        return answer.isEmpty ? L("Done.", "Fertig.") : answer
    }
}
