import Foundation
import Testing
@testable import MacPilotCore

@Test func streamWirdZusammengesetzt() throws {
    var a = StreamAssembler()
    for line in [
        #"data: {"type":"message_start","message":{"usage":{"input_tokens":5}}}"#,
        "event: content_block_start",
        #"data: {"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"t1","name":"open_app","input":{}}}"#,
        #"data: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"name\":\"Sa"}}"#,
        #"data: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"fari\"}"}}"#,
        #"data: {"type":"content_block_stop","index":0}"#,
        #"data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":9}}"#,
        #"data: {"type":"message_stop"}"#,
    ] { try a.feed(line) }
    #expect(a.finished)
    #expect(a.reply.stopReason == "tool_use")
    #expect(a.reply.toolCalls.first?.input["name"] as? String == "Safari")
    #expect(a.reply.usage["output_tokens"] == 9)
}

final class FakeTransport: ClaudeTransport {
    var bodies: [JSON] = []
    var replies: [Reply]
    init(_ replies: [Reply]) { self.replies = replies }
    func send(_ body: JSON) async throws -> Reply { bodies.append(body); return replies.removeFirst() }
}
func tools(_ names: String...) -> Reply {
    Reply(content: names.enumerated().map { ["type": "tool_use", "id": "t\($0.offset)", "name": $0.element, "input": JSON()] }, stopReason: "tool_use")
}
let done = Reply(content: [["type": "text", "text": "Fertig."]], stopReason: "end_turn")

@Test func nachFehlerWirdDerRestNichtAusgefuehrt() async throws {
    let t = FakeTransport([tools("a", "b"), done])
    var executed: [String] = []
    let agent = Agent(transport: t, choice: .haiku, tools: [], execute: { call in
        executed.append(call.name)
        throw GateError.denied("nein")
    })
    #expect(try await agent.run("x") == "Fertig.")
    #expect(executed == ["a"])
    let results = (t.bodies[1]["messages"] as! [JSON]).last!["content"] as! [JSON]
    #expect(results.count == 2 && results.allSatisfy { $0["is_error"] as? Bool == true })
}
@Test func ablehnungBeendetDenAuftrag() async {
    let t = FakeTransport([tools("a"), done])
    let agent = Agent(transport: t, choice: .haiku, tools: [], execute: { _ in throw GateError.rejected })
    await #expect(throws: GateError.rejected) { try await agent.run("x") }
    #expect(t.bodies.count == 1)
}
@Test func eskaliertZuSonnet() async throws {
    let t = FakeTransport([tools("escalate"), done])
    _ = try await Agent(transport: t, choice: .auto, tools: [], execute: { _ in ToolOutput("") }).run("x")
    #expect(t.bodies.map { $0["model"] as! String } == ["claude-haiku-5-5", "claude-sonnet-5-6"])
    #expect(t.bodies[1]["thinking"] == nil)
}
/// Die Rückmeldungen aktualisieren die Oberfläche und müssen auf dem Hauptthread ankommen.
@Test func rueckmeldungenKommenAufDemHauptthread() async throws {
    nonisolated(unsafe) var onMain: [Bool] = []
    let t = FakeTransport([done])
    let agent = Agent(transport: t, choice: .haiku, tools: [], execute: { _ in ToolOutput("") },
                      status: { _ in onMain.append(Thread.isMainThread) },
                      timing: { _, _ in onMain.append(Thread.isMainThread) })
    _ = try await agent.run("x")
    #expect(onMain == [true, true])
}
@Test func doneSpartDieZweiteRunde() async throws {
    let t = FakeTransport([tools("open_app", "done")])
    let result = try await Agent(transport: t, choice: .haiku, tools: [], execute: { _ in ToolOutput("Safari ist offen.") }).run("x")
    #expect(result == "Safari ist offen.")
    #expect(t.bodies.count == 1)
}
@Test func doneZaehltNichtNachEinemFehler() async throws {
    let t = FakeTransport([tools("open_app", "done"), done])
    _ = try await Agent(transport: t, choice: .haiku, tools: [], execute: { _ in throw GateError.denied("nein") }).run("x")
    #expect(t.bodies.count == 2)
}
@Test func doneZaehltNichtBeiUngelesenemBildschirm() async throws {
    let t = FakeTransport([tools("read_ui", "done"), done])
    _ = try await Agent(transport: t, choice: .haiku, tools: [], execute: { _ in ToolOutput("…") }).run("x")
    #expect(t.bodies.count == 2)
}
func lastResult(_ body: JSON) -> String { ((body["messages"] as! [JSON]).last!["content"] as! [JSON]).last!["content"] as! String }

@Test func nachEinemKlickKommtDerBildschirmMit() async throws {
    let t = FakeTransport([tools("click"), done])
    _ = try await Agent(transport: t, choice: .haiku, tools: [], execute: { _ in ToolOutput("Geklickt.") }, observe: { "NEUER BILDSCHIRM" }).run("x")
    #expect(lastResult(t.bodies[1]) == "Geklickt.\n\nNEUER BILDSCHIRM")
}
@Test(arguments: [["click", "done"], ["set_volume"], ["click", "read_ui"]])
func keinZusaetzlichesLesen(_ names: [String]) async throws {
    let calls = Reply(content: names.enumerated().map { ["type": "tool_use", "id": "t\($0.offset)", "name": $0.element, "input": JSON()] }, stopReason: "tool_use")
    var observed = 0
    _ = try await Agent(transport: FakeTransport([calls, done]), choice: .haiku, tools: [], execute: { _ in ToolOutput("ok") },
                        observe: { observed += 1; return "x" }).run("x")
    #expect(observed == 0)
}
@Test func unsichererKlickBeendetDenAuftragNicht() async throws {
    let t = FakeTransport([tools("click", "done"), done])
    _ = try await Agent(transport: t, choice: .haiku, tools: [], execute: { _ in ToolOutput("Nur ausgewählt.", needsCheck: true) },
                        observe: { "BILDSCHIRM" }).run("x")
    #expect(t.bodies.count == 2)
    let results = (t.bodies[1]["messages"] as! [JSON]).last!["content"] as! [JSON]
    #expect(results.first?["content"] as? String == "Nur ausgewählt.\n\nBILDSCHIRM")
}
