import AppKit
import LocalAuthentication
import SidelightCore

/// Aufträge von Claude über das Plugin.
struct RemoteState {
    /// Nach Touch ID darf eine Verbindung 10 Minuten lang Aufträge schicken.
    var unlocked: [ObjectIdentifier: Date] = [:]
    /// Der laufende Auftrag: Verbindung und Anfrage-Nummer.
    var current: (connection: MCPSocket.Connection, id: String)?
    /// Werkzeuge je Verbindung: Die Nummern aus read_ui müssen bis zum nächsten Aufruf gelten.
    var tools: [ObjectIdentifier: Tools] = [:]
    /// Einzelne Werkzeuge laufen nacheinander.
    var queue: Task<Void, Never>?
    /// Auftrag, den Sidelight gerade selbst über Claude Code laufen lässt.
    var job: ClaudeCodeJob?
}

extension AppController {
    func startRemote() {
        let ok = MCPSocket.serve(onLine: { [weak self] in self?.receive($1, from: $0) },
                                 onClose: { [weak self] in self?.disconnected($0) })
        if !ok { log.write("claude", "interface could not start") }
    }

    private func receive(_ line: Data, from connection: MCPSocket.Connection) {
        if let job = remote.job, job.connection === connection {
            switch MCP.handle(line, tools: Tools.definitions + [Agent.doneTool], whole: false) {
            case .reply(let message): connection.send(message)
            case .tool(let id, let call):
                job.handle(call) { connection.send(MCP.result(id: id, text: $0.text, jpegBase64: $0.jpegBase64, isError: $1)) }
            default: break
            }
            return
        }
        // Claude selbst braucht den Umweg über die Claude-App nicht.
        switch MCP.handle(line, tools: Tools.definitions.filter { $0["name"] as? String != "ask_claude_app" }) {
        case .reply(let message): connection.send(message)
        case .cancel(let id):
            if remote.current?.connection === connection, remote.current?.id == "\(id)" { stop() }
        case .call(let id, let prompt): start(prompt, id: id, from: connection)
        case .tool(let id, let call): start(call, id: id, from: connection)
        case .job(let token):
            // Der Schlüssel gilt nur einmal und nur für den laufenden Auftrag.
            if let job = remote.job, job.connection == nil, job.token == token { job.connection = connection }
        case .ignore: break
        }
    }

    /// Touch ID, falls die letzte Freigabe abgelaufen ist.
    private func unlock(_ connection: MCPSocket.Connection, for text: String) async -> Bool {
        let session = ObjectIdentifier(connection)
        if remote.unlocked[session].map({ $0 > Date() }) == true { return true }
        remote.tools[session] = nil
        guard await touchID(L("Claude wants to control your Mac", "Claude will deinen Mac steuern"), show: text,
                            reason: L("let Claude control your Mac for 10 minutes", "Claude 10 Minuten lang deinen Mac steuern lassen")) else {
            overlay.show(L("Declined.", "Abgelehnt."), hideAfter: 2)
            log.write("claude", "access declined")
            return false
        }
        return true
    }

    /// Ein einzelnes Werkzeug für die Claude-App: Sie denkt, Sidelight führt aus.
    private func start(_ call: ToolCall, id: Any, from connection: MCPSocket.Connection) {
        let session = ObjectIdentifier(connection)
        func answer(_ out: ToolOutput, _ isError: Bool) { connection.send(MCP.result(id: id, text: out.text, jpegBase64: out.jpegBase64, isError: isError)) }
        let busyText = L("Sidelight is busy. Try again later.", "Sidelight ist beschäftigt. Später erneut versuchen.")
        let previous = remote.queue
        remote.queue = Task {
            await previous?.value
            guard remote.current == nil, !busy else { return answer(ToolOutput(busyText), true) }
            remote.current = (connection, "\(id)")
            defer { if remote.current?.connection === connection { remote.current = nil } }
            let input = call.input.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
            log.write("claude", call.name)
            guard await unlock(connection, for: call.name + (input.isEmpty ? "" : " – " + String(input.prefix(300)))) else {
                return answer(ToolOutput(L("The user did not confirm access.", "Der Benutzer hat den Zugriff nicht bestätigt.")), true)
            }
            // Inzwischen kann Claude abgebrochen oder der Benutzer selbst etwas gestartet haben.
            guard remote.current?.connection === connection, !busy else { return answer(ToolOutput(L("Not done.", "Nicht ausgeführt.")), true) }
            if remote.tools[session] == nil {
                remote.unlocked[session] = Date().addingTimeInterval(600)
                remote.tools[session] = remoteTools()
            }
            guard let tools = remote.tools[session] else { return }
            let result = await runTool(call, with: tools)
            // Esc ist der Notaus: danach wieder Touch ID.
            if result.stopped { remote.unlocked[session] = nil; remote.tools[session] = nil }
            answer(result.output, result.isError)
        }
    }

    private func disconnected(_ connection: MCPSocket.Connection) {
        remote.unlocked[ObjectIdentifier(connection)] = nil
        remote.tools[ObjectIdentifier(connection)] = nil
        if remote.current?.connection === connection { stop(); remote.current = nil }
    }

    private func start(_ prompt: String, id: Any, from connection: MCPSocket.Connection) {
        let session = ObjectIdentifier(connection)
        func answer(_ text: String, _ isError: Bool) { connection.send(MCP.result(id: id, text: text, isError: isError)) }
        guard remote.current == nil, !busy else { return answer(L("Sidelight is busy. Try again later.", "Sidelight ist beschäftigt. Später erneut versuchen."), true) }
        remote.current = (connection, "\(id)")
        log.write("claude", prompt)
        Task {
            if remote.unlocked[session].map({ $0 > Date() }) != true {
                guard await unlock(connection, for: prompt) else {
                    remote.current = nil
                    return answer(L("The user did not confirm access.", "Der Benutzer hat den Zugriff nicht bestätigt."), true)
                }
                // Inzwischen kann Claude abgebrochen oder der Benutzer selbst etwas gestartet haben.
                guard remote.current?.connection === connection, !busy else {
                    remote.current = nil
                    return answer(L("Not done.", "Nicht ausgeführt."), true)
                }
                remote.unlocked[session] = Date().addingTimeInterval(600)
            }
            run(prompt, speechMs: nil) { [weak self] text, isError, stopped in
                guard let self else { return }
                remote.current = nil
                // Esc ist der Notaus: danach wieder Touch ID.
                if stopped { remote.unlocked[session] = nil }
                answer(text, isError)
            }
        }
    }

    /// Fragt mit Touch ID (ersatzweise Passwort) und zeigt dabei genau, worum es geht.
    func touchID(_ title: String, show text: String, reason: String) async -> Bool {
        let context = LAContext()
        authentication = context
        overlay.show(title)
        overlay.model.touchID = true
        overlay.model.answer = { _ in context.invalidate() }
        overlay.ask(text)
        defer {
            authentication = nil
            overlay.model.touchID = false
            overlay.ask(nil)
        }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true
    }
}
