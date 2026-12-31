import Foundation
import Testing
@testable import SidelightCore

@Test func aboNieUeberApiKey() {
    let env = ClaudeCode.environment(["ANTHROPIC_API_KEY": "x", "ANTHROPIC_AUTH_TOKEN": "y", "CLAUDECODE": "1", "CLAUDE_CODE_OAUTH_TOKEN": "z", "HOME": "/h"])
    #expect(env["HOME"] == "/h" && !env.keys.contains { $0.hasPrefix("ANTHROPIC") || $0.hasPrefix("CLAUDE") })
    #expect(!Provider.claudeCode.needsKey && !Provider.local.needsKey && Provider.claude.needsKey && Provider.openai.needsKey)
    #expect(Provider.claudeCode.keyPage == nil && Provider.claudeCode.endpoint == nil)
}
@Test func claudeCodeOhneEigeneWerkzeuge() {
    let args = ClaudeCode.arguments(model: "haiku", system: "s", config: "/tmp/c.json")
    func value(_ flag: String) -> String? { args.firstIndex(of: flag).map { args[$0 + 1] } }
    // Kein Terminal, keine Dateien, keine Plugins und Hooks des Benutzers.
    #expect(value("--tools") == "WebSearch" && value("--setting-sources") == "" && args.contains("--strict-mcp-config"))
    #expect(value("--allowedTools") == "mcp__sidelight__*,WebSearch" && !args.contains { $0.contains("dangerously") })
    let plain = ClaudeCode.arguments(model: "haiku", system: "s", config: nil)
    #expect(plain.last == "" && !plain.contains("--mcp-config"))
}
@Test func claudeCodeEreignisse() {
    #expect(ClaudeCode.event(#"{"type":"result","subtype":"success","is_error":false,"result":"Fertig."}"#) == .result("Fertig."))
    #expect(ClaudeCode.event(#"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"WebSearch","input":{"query":"wetter"}}]}}"#) == .search("wetter"))
    #expect(ClaudeCode.event(#"{"type":"user","message":{"content":[{"type":"tool_result","content":"Web search results for query: \"x\"\n\nLinks: [{\"title\":\"A\",\"url\":\"https://a.at\"}]\n\nText"}]}}"#) == .sources([Source(url: "https://a.at", title: "A")]))
    // Text eines anderen Werkzeugs darf keine Quelle vortäuschen.
    #expect(ClaudeCode.event(#"{"type":"user","message":{"content":[{"type":"tool_result","content":"Links: [{\"title\":\"A\",\"url\":\"https://a.at\"}]"}]}}"#) == .ignore)
    #expect(ClaudeCode.event("kein json") == .ignore)
    guard case .failed(let m) = ClaudeCode.event(#"{"type":"result","subtype":"success","is_error":true,"result":"Not logged in · Please run /login"}"#) else { Issue.record("login"); return }
    #expect(m.contains("not signed in"))
}
@Test func claudeCodeKenntDasGespraech() {
    let input = ClaudeCode.input("Favourite Songs", history: [.init(user: "Musik", assistant: "Welche Playlist?")], image: "QUJD")
    let content = (input["message"] as! JSON)["content"] as! [JSON]
    #expect(content.count == 2 && content[0]["type"] as? String == "image")
    let text = content[1]["text"] as! String
    #expect(text.contains("Welche Playlist?") && text.contains("Favourite Songs"))
}

private let demo: [JSON] = [["name": "open_app", "description": "d", "input_schema": ["type": "object"] as JSON]]
@Test func einzelneWerkzeugeFuerClaude() {
    let list = Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#.utf8)
    func names(_ i: MCP.Incoming) -> [String] {
        guard case .reply(let r) = i else { return [] }
        return ((r["result"] as? JSON)?["tools"] as? [JSON] ?? []).compactMap { $0["inputSchema"] == nil ? nil : $0["name"] as? String }
    }
    #expect(names(MCP.handle(list, tools: demo)) == ["run_on_mac", "open_app"])
    #expect(names(MCP.handle(list, tools: demo, whole: false)) == ["open_app"])
    let call = Data(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"open_app","arguments":{"name":"Safari"}}}"#.utf8)
    guard case .tool(_, let c) = MCP.handle(call, tools: demo), c.name == "open_app", c.input["name"] as? String == "Safari" else { Issue.record("tool"); return }
    // Unbekannte Werkzeuge gibt es nicht, und ganze Aufträge nicht innerhalb eines eigenen Auftrags.
    guard case .reply(let unknown) = MCP.handle(call), unknown["error"] != nil else { Issue.record("unbekannt"); return }
    let whole = Data(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"run_on_mac","arguments":{"prompt":"x"}}}"#.utf8)
    guard case .reply(let refused) = MCP.handle(whole, tools: demo, whole: false), refused["error"] != nil else { Issue.record("whole"); return }
    let line = MCP.jobLine("abc")
    guard line.last == 0x0A, case .job("abc") = MCP.handle(line.dropLast()) else { Issue.record("job"); return }
    let image = MCP.result(id: 1, text: "x", jpegBase64: "QUJD", isError: false)
    #expect(((image["result"] as? JSON)?["content"] as? [JSON])?.last?["mimeType"] as? String == "image/jpeg")
}

@Test func wissenUeberDenBenutzer() async throws {
    #expect(UserMemory.prompt(" \n") == "")
    #expect(UserMemory.prompt("Wohnt in Wien").contains("Wohnt in Wien"))
    #expect(UserMemory.merge("a", ["b ", "", "c"]).text == "a\n\nb\n\nc")
    let long = UserMemory.merge("", [String(repeating: "x", count: UserMemory.limit + 5)])
    #expect(long.cut && long.text.count == UserMemory.limit)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(UserMemory.save("ä", to: url) && UserMemory.load(url) == "ä")
    #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o600)
    for (choice, local) in [(ModelChoice.haiku, nil), (.local, "m"), (Provider.openai.choices[1], nil)] as [(ModelChoice, String?)] {
        let t = FakeTransport([done])
        _ = try await Agent(transport: t, choice: choice, localModel: local, tools: [], about: UserMemory.prompt("Wohnt in Wien"), execute: { _ in ToolOutput("") }).run("x")
        #expect("\(t.bodies[0]["system"]!)".contains("Wohnt in Wien"))
    }
}
