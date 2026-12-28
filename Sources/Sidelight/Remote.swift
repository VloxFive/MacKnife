import AppKit
import LocalAuthentication
import SidelightCore

/// Aufträge von Claude über das Plugin.
struct RemoteState {
    /// Nach Touch ID darf eine Verbindung 10 Minuten lang Aufträge schicken.
    var unlocked: [ObjectIdentifier: Date] = [:]
    /// Der laufende Auftrag: Verbindung und Anfrage-Nummer.
    var current: (connection: MCPSocket.Connection, id: String)?
}

extension AppController {
    func startRemote() {
        let ok = MCPSocket.serve(onLine: { [weak self] in self?.receive($1, from: $0) },
                                 onClose: { [weak self] in self?.disconnected($0) })
        if !ok { log.write("claude", "interface could not start") }
    }

    private func receive(_ line: Data, from connection: MCPSocket.Connection) {
        switch MCP.handle(line) {
        case .reply(let message): connection.send(message)
        case .cancel(let id):
            if remote.current?.connection === connection, remote.current?.id == "\(id)" { stop() }
        case .call(let id, let prompt): start(prompt, id: id, from: connection)
        case .ignore: break
        }
    }

    private func disconnected(_ connection: MCPSocket.Connection) {
        remote.unlocked[ObjectIdentifier(connection)] = nil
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
                guard await touchID(L("Claude wants to control your Mac", "Claude will deinen Mac steuern"), show: prompt,
                                    reason: L("let Claude control your Mac for 10 minutes", "Claude 10 Minuten lang deinen Mac steuern lassen")) else {
                    remote.current = nil
                    overlay.show(L("Declined.", "Abgelehnt."), hideAfter: 2)
                    log.write("claude", "access declined")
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
