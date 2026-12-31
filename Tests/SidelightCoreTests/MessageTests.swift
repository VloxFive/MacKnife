import Foundation
import Testing
@testable import SidelightCore

@Test(arguments: [
    ("Schreib Mama: Bin gleich da!", "Mama", "Bin gleich da!"), ("schreibe eine Nachricht an Max Muster: Kommst du und Anna?", "Max Muster", "Kommst du und Anna?"),
    ("Send a message to Mom: I'm late, please wait", "Mom", "I'm late, please wait"), ("text Mom: hi", "Mom", "hi"),
    ("Nachricht an Mama: Treffen um 15:30 bitte", "Mama", "Treffen um 15:30 bitte"), ("message +43 660 1234567: Test", "+43 660 1234567", "Test"),
    ("bitte schick Mama: ok", "Mama", "ok"),
])
func nachrichtErkennen(_ input: String, _ name: String, _ text: String) {
    #expect(parser.parse(input) == [.sendMessage(name: name, handle: "", text: text)])
}
@Test(arguments: ["Schreib Mama, dass ich später komme", "Schreib eine Mail an Max: Hallo", "Schreib Notiz: Milch", "write a poem: roses", "Schreib Max auf WhatsApp: Hallo", "text Mom I'm late"])
func keineSofortNachricht(_ input: String) {
    if case .sendMessage? = parser.parse(input)?.first { Issue.record("\(input)") }
}

@Test func dauerhaftErlaubenGiltNurFuerDasEine() {
    let call = Action.call(name: "Mama", handle: "+431", video: false), text = Action.sendMessage(name: "Mama", handle: "+431", text: "Hallo")
    #expect(Safety.assess(call) == .confirm && Safety.assess(text) == .confirm)
    let calls = Permissions(calls: true), messages = Permissions(messages: true), both = Permissions(calls: true, messages: true)
    #expect(Safety.assess(call, permissions: calls) == .allow && Safety.assess(text, permissions: calls) == .confirm)
    #expect(Safety.assess(call, permissions: messages) == .confirm && Safety.assess(text, permissions: messages) == .allow)
    // Fremder Inhalt gelesen: immer fragen.
    #expect(Safety.assess(call, sawContent: true, permissions: both) == .confirm && Safety.assess(text, sawContent: true, permissions: both) == .confirm)
    // Alles andere bleibt, wie es war.
    let chat = ElementInfo(bundleID: "com.apple.MobileSMS", role: "AXTextField", label: "iMessage")
    #expect(Safety.assess(.pressKey("return", chat), permissions: both) == .confirm)
    #expect(Safety.assess(.trashFile(folder: "Desktop", name: "a.txt"), permissions: both) == .confirm)
    for bad: Action in [.sendMessage(name: "Mama", handle: "", text: "x"), .sendMessage(name: "Mama", handle: "+431", text: " \n")] {
        guard case .deny = Safety.assess(bad, permissions: both) else { Issue.record("\(bad)"); continue }
    }
}
@Test func erlaubnisSpeichern() {
    let d = UserDefaults(suiteName: "test.permissions")!
    d.removePersistentDomain(forName: "test.permissions")
    #expect(Permissions.load(d) == Permissions())
    Permissions(calls: true).save(d)
    #expect(Permissions.load(d) == Permissions(calls: true))
    d.removePersistentDomain(forName: "test.permissions")
}
@Test func tuerSchliesstNachErlaubnisNicht() async throws {
    var asked = 0, done = 0
    let gate = Gate(log: nil, permissions: Permissions(messages: true), confirm: { _ in asked += 1; return false }, perform: { _ in done += 1; return "" })
    _ = try await gate.run(.sendMessage(name: "a", handle: "1", text: "x"))
    #expect(asked == 0 && done == 1)
    await #expect(throws: GateError.rejected) { try await gate.run(.call(name: "a", handle: "1", video: false)) }
    #expect(asked == 1 && done == 1)
}

@Test func richtigerChat() {
    let ids = ["any;-;+436601234567", "any;-;a@b.at", "any;+;chat123", "any;-;+4917612345678"]
    #expect(CallBook.chat(for: "+436601234567", in: ids) == ids[0])
    #expect(CallBook.chat(for: "06601234567", in: ids) == ids[0])
    #expect(CallBook.chat(for: "00436601234567", in: ids) == ids[0])
    #expect(CallBook.chat(for: "A@b.at", in: ids) == ids[1])
    #expect(CallBook.chat(for: "0660999", in: ids) == nil && CallBook.chat(for: "+43660", in: ids) == nil && CallBook.chat(for: "x@b.at", in: ids) == nil)
    // Zwei Länder, gleiche Nummer: nicht raten.
    #expect(CallBook.chat(for: "06601234567", in: ids + ["any;-;+496601234567"]) == nil)
}

@Test func nurDieRichtigeAnrufkarte() {
    #expect(CallCard.isCall("Call") && CallCard.isCall("Anrufen") && !CallCard.isCall("Call Back") && !CallCard.isCall("Accept") && !CallCard.isCall(""))
    #expect(CallCard.isEnd("End") && CallCard.isEnd("Auflegen") && !CallCard.isEnd("Call"))
    #expect(CallCard.matches(texts: ["Click to Call", "Anna Berg", "Call"], name: "Anna Berg", handle: "+43660222"))
    #expect(CallCard.matches(texts: ["+43 660 123 45 67", "Anrufen"], name: "Unbekannt", handle: "06601234567"))
    #expect(CallCard.matches(texts: ["a@b.at"], name: "a@b.at", handle: "a@b.at"))
    #expect(CallCard.matches(texts: ["Anna Berg, Click to Call", "Cancel", "Call"], name: "0660 1234567", handle: "06601234567", names: ["Anna Berg"]))
    #expect(!CallCard.matches(texts: ["Max, Click to Call", "Call"], name: "0660 1234567", handle: "06601234567", names: ["Anna Berg"]))
    let card = ["MacInCallService", "FaceTime Audio", "Anna, Click to Call", "Cancel", "Call"]
    #expect(CallCard.fromUnknownNumber(texts: card, name: "0660 1234567", names: []))
    #expect(!CallCard.fromUnknownNumber(texts: card, name: "0660 1234567", names: ["Max"]))
    #expect(!CallCard.fromUnknownNumber(texts: card, name: "Max", names: []))
    #expect(!CallCard.fromUnknownNumber(texts: card + ["Accept"], name: "0660 1234567", names: []))
    #expect(CallCard.isCancel("Cancel") && CallCard.isCancel("Abbrechen") && !CallCard.isEnd("Cancel"))
    #expect(!CallCard.matches(texts: ["Max", "Call"], name: "Anna Berg", handle: "+436601234567"))
    #expect(!CallCard.matches(texts: ["Anna Berg", "Accept", "Decline"], name: "Anna Berg", handle: "1"))
    #expect(!CallCard.matches(texts: ["123"], name: "123", handle: "123"))
}
@Test(arguments: ["Fake Sleep", "starte fakesleep", "Start Fake Sleep", "fake-sleep an"]) func fakeSleepErkennen(_ s: String) {
    #expect(parser.parse(s) == [.fakeSleep])
}

@Test func einzelneWerkzeugeFuerClaude() {
    let demo: [JSON] = [["name": "open_app", "description": "d", "input_schema": ["type": "object"] as JSON]]
    let list = Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#.utf8)
    guard case .reply(let r) = MCP.handle(list, tools: demo) else { Issue.record("list"); return }
    #expect(((r["result"] as? JSON)?["tools"] as? [JSON] ?? []).compactMap { $0["inputSchema"] == nil ? nil : $0["name"] as? String } == ["run_on_mac", "open_app"])
    let call = Data(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"open_app","arguments":{"name":"Safari"}}}"#.utf8)
    guard case .tool(_, let c) = MCP.handle(call, tools: demo), c.name == "open_app", c.input["name"] as? String == "Safari" else { Issue.record("tool"); return }
    guard case .reply(let unknown) = MCP.handle(call), unknown["error"] != nil else { Issue.record("unbekannt"); return }
    let image = MCP.result(id: 1, text: "x", jpegBase64: "QUJD", isError: false)
    #expect(((image["result"] as? JSON)?["content"] as? [JSON])?.last?["mimeType"] as? String == "image/jpeg")
}
