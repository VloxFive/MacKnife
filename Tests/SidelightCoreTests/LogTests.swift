import Foundation
import Testing
@testable import SidelightCore

// Alles hier ist erfunden. Die Dateien liegen im temporären Ordner, nie im echten Datenordner.
private let secrets = ["Erika", "Mustermann", "+491700000000", "erika@example.com", "Zahnarzt", "Kuchenrezept", "geheim.example", "display dialog", "Urlaub.pdf", "Steuer"]

private func temporary() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("macknife-log-\(UUID().uuidString)/protokoll.jsonl")
}
private func remove(_ url: URL) { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
private func text(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
private func lines(_ url: URL) -> [Substring] { text(url).split(separator: "\n") }
private func clean(_ s: String) -> Bool { !secrets.contains { s.localizedCaseInsensitiveContains($0) } }

private let field = ElementInfo(app: "Safari", bundleID: "com.apple.Safari", role: "AXTextField", label: "Erika Mustermann")
private let privateActions: [Action] = [
    .openApp("Erika Mustermann"), .openURL(URL(string: "https://geheim.example/?q=Zahnarzt")!, browser: "Erika"),
    .createNote("Kuchenrezept für Erika"), .deleteNote("Kuchenrezept"),
    .call(name: "Erika Mustermann", handle: "+491700000000", video: false), .call(name: "Erika", handle: "erika@example.com", video: true),
    .sendMessage(name: "Erika Mustermann", handle: "+491700000000", text: "Zahnarzt um 10"),
    .sendMessage(name: "Erika", handle: "", text: "Zahnarzt", service: .discord), .sendMessage(name: "Erika", handle: "", text: "Zahnarzt", service: .root),
    .trashFile(folder: "Desktop", name: "Urlaub.pdf"), .runShortcut("Steuer Erika"), .runAppleScript("display dialog \"Zahnarzt\""),
    .click(field), .setValue(field, "Zahnarzt"), .typeText("Zahnarzt", field), .pressKey("Zahnarzt", field), .menu(["Erika", "Zahnarzt"], app: "Safari"),
]
private struct Chatty: LocalizedError { var errorDescription: String? { "Erika Mustermann (+491700000000) nicht gefunden: Zahnarzt" } }
private let errors: [Error] = [
    Chatty(), GateError.denied("Erika"), ClaudeError.http(400, "Zahnarzt"), ClaudeError.stream("Erika"), ClaudeError.local("Erika"),
    CloudError.api(.openai, 500, "Zahnarzt"), CallBook.Problem("Erika Mustermann"),
    NSError(domain: "Erika", code: 3), NSError(domain: NSCocoaErrorDomain, code: 4, userInfo: [NSFilePathErrorKey: "/tmp/Urlaub.pdf", NSLocalizedDescriptionKey: "Urlaub.pdf"]),
]

/// Jede Aktion mit jedem Fehler, dazu abgelehnt und gesperrt: In keiner Zeile steht etwas Privates.
@Test @MainActor func protokollNenntKeineInhalte() async {
    let url = temporary(); defer { remove(url) }
    let log = ActionLog(url: url)
    for action in privateActions {
        for error in errors {
            let gate = Gate(log: log, confirm: { _ in true }, perform: { _ in throw error })
            _ = try? await gate.run(action)
        }
        _ = try? await Gate(log: log, confirm: { _ in false }, perform: { _ in throw Chatty() }).run(action, sawContent: true)
    }
    _ = try? await Gate(log: log, confirm: { _ in true }, perform: { _ in "" }).run(.typeText("Zahnarzt", ElementInfo(app: "Safari", label: "Erika", isSecure: true)))
    #expect(lines(url).count > privateActions.count * errors.count)
    #expect(clean(text(url)))
    #expect(text(url).contains("\"declined\"") && text(url).contains("\"blocked\"") && text(url).contains("\"error\""))
}

@Test @MainActor func protokollNenntArtAppUndDauer() async throws {
    let url = temporary(); defer { remove(url) }
    let gate = Gate(log: ActionLog(url: url), confirm: { _ in true }, perform: { _ in "Nachricht an Erika" })
    for action in privateActions.dropFirst(2) { _ = try await gate.run(action) }
    _ = try await gate.run(.openApp("Safari"))
    let all = text(url)
    #expect(clean(all))
    for part in ["FaceTime audio call", "message in Discord", "create note", "type in Safari", "run AppleScript", "open app Safari", "\"ms\":"] { #expect(all.contains(part), "\(part)") }
    // Die Nachfrage zeigt weiterhin alles.
    #expect(Action.sendMessage(name: "Erika", handle: "+491700000000", text: "Zahnarzt").summary.contains("Zahnarzt"))
}

@Test func protokollMitUnbekanntemWerkzeugUndFehlern() {
    let known: [JSON] = [["name": "open_app"]]
    #expect(("\(tool: "open_app", of: known)" as LogText).text == "open_app")
    #expect(("\(tool: "Ruf Erika an", of: known)" as LogText).text == "unknown tool")
    #expect(("\(error: ClaudeError.http(429, "Erika"))" as LogText).text == "Claude HTTP 429")
    #expect(("\(error: NSError(domain: NSURLErrorDomain, code: -1009))" as LogText).text == "NSURLErrorDomain -1009")
    for error in errors { #expect(clean(("\(error: error)" as LogText).text)) }
}

@Test func protokollLoeschtNach30Tagen() {
    let url = temporary(); defer { remove(url) }
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let log = ActionLog(url: url, now: { now })
    log.write("start", "first")
    now += 20 * 86_400; log.write("start", "second")
    #expect(lines(url).count == 2)
    // Auch ohne Neustart.
    now += 11 * 86_400; log.write("start", "third")
    #expect(!text(url).contains("first") && text(url).contains("second") && text(url).contains("third"))
    now += 31 * 86_400
    _ = ActionLog(url: url, now: { now })
    #expect(text(url).isEmpty)
}

@Test func protokollEntferntEintraegeAlterVersionen() throws {
    let url = temporary(); defer { remove(url) }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let time = ISO8601DateFormatter().string(from: Date())
    let old = #"{"kind":"request","text":"Schreib Erika: Zahnarzt","time":"\#(time)"}"# + "\n" + #"{"kind":"ok","ms":12,"text":"Nachricht senden an Erika Mustermann (+491700000000)","time":"\#(time)"}"# + "\nkaputt Erika\n"
    try Data(old.utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
    let log = ActionLog(url: url)
    #expect(text(url).isEmpty)
    #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o600)
    // Neue Einträge überstehen den nächsten Start, alte einer zwischendurch gestarteten älteren Version nicht.
    log.write("start", "new")
    let h = try FileHandle(forWritingTo: url); try h.seekToEnd(); try h.write(contentsOf: Data(old.utf8)); try h.close()
    _ = ActionLog(url: url)
    #expect(lines(url).count == 1 && text(url).contains("new") && clean(text(url)))
}

@Test func protokollBleibtKlein() {
    let url = temporary(); defer { remove(url) }
    let log = ActionLog(url: url, maxBytes: 5_000)
    for i in 0..<300 { log.write("start", "entry \(i)") }
    #expect(text(url).utf8.count <= 5_000)
    #expect(text(url).contains("entry 299") && !text(url).contains("\"entry 0\""))
    #expect(log.clear() && text(url).isEmpty)
    log.write("start", "again")
    #expect(lines(url).count == 1)
}

/// Beim Öffnen der Leiste, beim Ausschnitt und beim Sprechen darf höchstens ein Programm auf diesem Mac starten.
@Test func vorwaermenNieInsInternet() {
    let models = [LocalModel.builtIn] + LocalModel.servers.keys.map { LocalModel(server: $0, id: "x") }
    for provider in Provider.allCases {
        for model in models {
            guard let warm = LocalModel.toWarmUp(provider, model) else { continue }
            #expect(provider == .local && !warm.isBuiltIn)
            #expect(warm.base?.host() == "127.0.0.1")
        }
    }
    #expect(LocalModel.toWarmUp(.local, models[1]) != nil)
}

@Test func mcpNenntDieVersionDerApp() {
    guard case .reply(let r) = MCP.handle(Data(#"{"id":1,"method":"initialize"}"#.utf8), version: "9.9") else { Issue.record("initialize"); return }
    #expect(((r["result"] as? JSON)?["serverInfo"] as? JSON)?["version"] as? String == "9.9")
}

@Test func experimentelleAnbieterSindGekennzeichnet() {
    for p in Provider.allCases {
        #expect((p.listTitle == p.title) == [.claude, .local].contains(p))
        #expect((p.server == nil) == (p == .local))
    }
    #expect(Provider.claude.server == "api.anthropic.com" && Provider.openai.server == "api.openai.com")
}
