import Foundation
import Testing
@testable import SidelightCore

private func incoming(_ json: String) -> MCP.Incoming { MCP.handle(Data(json.utf8)) }

@Test func mcpNachrichten() {
    guard case .reply(let initReply) = incoming(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#),
          (initReply["result"] as? JSON)?["protocolVersion"] as? String == "2025-06-18" else { Issue.record("initialize"); return }
    guard case .call(_, let prompt) = incoming(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"run_on_mac","arguments":{"prompt":"Öffne Safari"}}}"#),
          prompt == "Öffne Safari" else { Issue.record("call"); return }
    guard case .reply(let empty) = incoming(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"run_on_mac","arguments":{"prompt":"  "}}}"#),
          empty["error"] != nil else { Issue.record("leer"); return }
    guard case .cancel = incoming(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":2}}"#) else { Issue.record("cancel"); return }
    guard case .ignore = incoming(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) else { Issue.record("notification"); return }
    guard case .ignore = incoming("kein json") else { Issue.record("müll"); return }
}

@Test func claudeDarfKeineTerminals() {
    #expect(Safety.offLimitsForRemote("com.apple.Terminal"))
    #expect(Safety.offLimitsForRemote("com.anthropic.claudefordesktop"))
    #expect(Safety.offLimitsForRemote("local.sidelight"))
    #expect(!Safety.offLimitsForRemote("com.apple.Safari"))
}
