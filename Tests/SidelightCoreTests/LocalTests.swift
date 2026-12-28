import Foundation
import Testing
@testable import SidelightCore

@Test func lokaleModelleOhneEinbettungen() {
    let data = Data(#"{"data":[{"id":"google/gemma-4-e2b"},{"id":"text-embedding-nomic-embed-text-v1.5"},{"id":"gpt-oss:120b-cloud"},{"id":"glm:cloud"}]}"#.utf8)
    #expect(LocalModel.parse(data, server: "LM Studio") == [LocalModel(server: "LM Studio", id: "google/gemma-4-e2b")])
    #expect(LocalModel.parse(Data("kaputt".utf8), server: "Ollama").isEmpty)
}
@Test func lokaleKIBekommtNurWasSieKann() async throws {
    // Auch ein erfundenes `escalate` darf nie zu einem Claude-Modell führen.
    let t = FakeTransport([tools("escalate"), done])
    let agent = Agent(transport: t, choice: .local, localModel: "gemma", tools: [], execute: { _ in throw GateError.denied("Unbekannt") })
    _ = try await agent.run("x")
    #expect(t.bodies.allSatisfy { $0["model"] as? String == "gemma" })
    let names = (t.bodies[0]["tools"] as! [JSON]).compactMap { $0["name"] as? String }
    #expect(names == ["done"])
    #expect(t.bodies[0]["cache_control"] == nil && t.bodies[0]["output_config"] == nil)
    let system = t.bodies[0]["system"] as! String
    #expect(!system.contains("web_search") && system.contains("no web search"))
}
@Test func lokaleKIBekommtNieDenEchtenSchluessel() {
    let api = ClaudeAPI(local: LocalModel(server: "Ollama", id: "x"))
    #expect(api.base == "http://127.0.0.1:11434" && api.key == "lokal")
    #expect(Translation.body("Hallo", to: "Englisch", model: "x")["model"] as? String == "x")
}
@Test func lokalesModellSpeichern() {
    let d = UserDefaults(suiteName: "sidelight.test.local")!
    defer { d.removePersistentDomain(forName: "sidelight.test.local") }
    #expect(LocalModel.load(d) == nil)
    let m = LocalModel(server: "LM Studio", id: "a/b"); m.save(d)
    #expect(LocalModel.load(d) == m)
}
@Test func aufrufAlsTextWirdErkannt() {
    let defs: [JSON] = ["open_app", "change_volume", "set_dark_mode", "call", "read_ui", "done"].map { ["name": $0] }
    func calls(_ text: String) -> [ToolCall] {
        LocalCall.repair(Reply(content: [["type": "text", "text": text]], stopReason: "end_turn"), tools: defs).toolCalls
    }
    #expect(calls(#"open_app{name:<|"|>App, die {so} heißt<|"|>}"#).first?.input["name"] as? String == "App, die {so} heißt")
    #expect(calls("change_volume{delta:-10}").first?.input["delta"] as? Int == -10)
    #expect(calls("set_dark_mode{on:true}\ndone").map(\.name) == ["set_dark_mode", "done"])
    #expect(calls(#"call{name:<|"|>Mama<|"|>,video:false}"#).first?.input["video"] as? Bool == false)
    #expect(calls("read_ui").count == 1)
    // Normale Sätze und halbe Aufrufe bleiben Text.
    for text in ["", "call Matthias true", "done ist erledigt", "Nutze open_app{name:1}", #"open_app{name:<|"|>Saf"#, "open_app", "trash_file{a:1}"] {
        #expect(calls(text).isEmpty, "\(text)")
    }
}
@Test func fertigOhneAktionIstKeinErfolg() async throws {
    func result(_ model: String?) async throws -> String {
        try await Agent(transport: FakeTransport([tools("done")]), choice: .local, localModel: model, tools: [], execute: { _ in ToolOutput("ok") }).run("x")
    }
    #expect(try await result("gemma").hasPrefix("Ich habe nichts ausgeführt"))
    #expect(try await result(nil) == "Fertig.")
}
