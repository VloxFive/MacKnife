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
    #expect(calls(#"open_app{name:<|"|>Musik<|"|>}<tool_call|>"#).count == 1)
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
@Test func lokalBleibtNurDerNeuesteBildschirm() async throws {
    let t = FakeTransport([tools("read_ui"), tools("read_ui"), done])
    var n = 0
    let agent = Agent(transport: t, choice: .local, localModel: "x", tools: [], execute: { _ in
        n += 1; return ToolOutput("<bildschirminhalt>\(n)</bildschirminhalt>")
    }, observe: { "nie mitschicken" })
    _ = try await agent.run("x")
    let sent = String(decoding: try JSONSerialization.data(withJSONObject: t.bodies.last!["messages"]!), as: UTF8.self)
    #expect(!sent.contains(">1<") && sent.contains(">2<") && sent.contains("nicht mehr gültig") && !sent.contains("nie mitschicken"))
}
@Test func doneGehoertNichtInDenSatz() {
    func text(_ s: String) -> String { LocalCall.repair(Reply(content: [["type": "text", "text": s]], stopReason: "end_turn"), tools: [["name": "done"]]).text }
    #expect(text("Gerne!  done") == "Gerne!")
    #expect(text("Das Spiel heißt done") == "Das Spiel heißt done")
}
@Test func eigeneKIIstFestgelegt() {
    let ai = BuiltInAI.standard
    #expect(ai.files.allSatisfy { $0.url.scheme == "https" && $0.sha256.count == 64 && $0.size > 0 })
    #expect(ai.engine.url.path.contains(ai.engineVersion))
    #expect(BuiltInAI.gigabytes(ai.downloadSize) == "6,6 GB")
    #expect(LocalModel.builtIn.isBuiltIn && LocalModel.builtIn.base == nil)
}
@Test func langeFensterWerdenLokalGekuerzt() {
    let long = "<bildschirminhalt app=\"X\">\n" + (0..<220).map { "\($0) TextField \"" + String(repeating: "ä", count: 80) + "\" = \"" + String(repeating: "b", count: 80) + "\"" }.joined(separator: "\n") + "\n</bildschirminhalt>"
    let short = Agent.shorten(long)
    #expect(short.count < 12_300 && short.hasSuffix("</bildschirminhalt>") && short.contains("\n0 TextField") && short.contains("gekürzt"))
    #expect(Agent.shorten("<bildschirminhalt>kurz</bildschirminhalt>") == "<bildschirminhalt>kurz</bildschirminhalt>")
}
@MainActor @Test func lokalOeffnetNichtImKreis() async throws {
    func open(_ name: String) -> Reply { Reply(content: [["type": "tool_use", "id": "t0", "name": "open_app", "input": ["name": name]]], stopReason: "tool_use") }
    var executed = 0
    func agent(_ t: FakeTransport, _ model: String?) -> Agent {
        Agent(transport: t, choice: model == nil ? .haiku : .local, localModel: model, tools: [], execute: { _ in executed += 1; return ToolOutput("Wetter ist offen.") })
    }
    #expect(try await agent(FakeTransport([open("Wetter"), open("wetter"), open("Wetter")]), "m").run("x") == "Wetter ist offen. Weiter bin ich nicht gekommen.")
    #expect(executed == 1)
    // Ein einzelner Doppelaufruf bricht nichts ab, und Claude bleibt unberührt.
    #expect(try await agent(FakeTransport([open("Wetter"), open("Wetter"), done]), "m").run("x") == "Fertig.")
    #expect(try await agent(FakeTransport([open("Wetter"), open("Wetter"), open("Wetter"), done]), nil).run("x") == "Fertig.")
    #expect(executed == 5)
}
