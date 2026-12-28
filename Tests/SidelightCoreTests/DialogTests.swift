import Foundation
import Testing
@testable import SidelightCore

@Test func antwortKenntAuftragUndFrage() async throws {
    let t = FakeTransport([done])
    let history = [Dialog.Turn(user: "spiele meine Lieblingsmusik ab", assistant: "Welche Playlist?")]
    _ = try await Agent(transport: t, choice: .haiku, tools: [], execute: { _ in ToolOutput("") }).run("Favourite Songs", history: history)
    let messages = t.bodies[0]["messages"] as! [JSON]
    #expect(messages.map { $0["role"] as! String } == ["user", "assistant", "user"])
    #expect(messages[0]["content"] as? String == "spiele meine Lieblingsmusik ab")
    #expect(messages[1]["content"] as? String == "Welche Playlist?")
    #expect((messages[2]["content"] as? String)?.hasPrefix("Favourite Songs") == true)
}
@Test func gespraechBleibtBeimStaerkerenModell() async throws {
    let t = FakeTransport([tools("escalate"), done])
    _ = try await Agent(transport: t, choice: .auto, tools: [], execute: { _ in ToolOutput("") })
        .run("ja", history: [.init(user: "a", assistant: "b?")])
    #expect((t.bodies[1]["messages"] as! [JSON]).count == 3)
}
@Test func ausschnittBleibtImGespraech() async throws {
    let t = FakeTransport([done])
    _ = try await Agent(transport: t, choice: .haiku, tools: [], execute: { _ in ToolOutput("") })
        .run("die linke", history: [.init(user: "Was ist das?", assistant: "Welche Figur?", image: "QUJD")])
    let first = (t.bodies[0]["messages"] as! [JSON])[0]["content"] as! [JSON]
    #expect((first[0]["source"] as? JSON)?["data"] as? String == "QUJD")
}
@Test(arguments: [("Welche Musik meinst du genau? Nenne mir einen Titel.", true), ("Bitte nenne mir die Aufgabe.", true), ("Safari ist offen.", false), ("Geklickt: Was ist das? 23 Minuten", false), ("Ich finde nichts. Soll ich das tun?", true)])
func erkenntRueckfragen(_ reply: String, _ asks: Bool) { #expect(Dialog.asks(reply) == asks) }

@Test func gespraechLaeuftAbUndBleibtKurz() {
    var d: Dialog?
    for i in 0..<10 { d = Dialog(after: d, .init(user: "\(i)", assistant: "?"), sawContent: i == 0, now: Date(timeIntervalSince1970: 0)) }
    #expect(d!.turns.count == Dialog.maxTurns && d!.turns.last!.user == "9")
    #expect(d!.isFresh(now: Date(timeIntervalSince1970: 599)) && !d!.isFresh(now: Date(timeIntervalSince1970: 601)))
    #expect(d!.sawContent)
}
@Test func antwortenUndNeueBefehle() {
    let parser = CommandParser(appNames: ["safari": "Safari"])
    func local(_ s: String) -> Bool { parser.parse(s).map { !Dialog.isAnswer(s, actions: $0) } ?? false }
    for s in ["Ja", "Safari", "ok, öffne Safari", "5 Minuten", "Timer", "nein"] { #expect(!local(s), "\(s)") }
    for s in ["Öffne Safari", "Timer 5 Minuten", "Mach lauter"] { #expect(local(s), "\(s)") }
}

/// Echte Antworten aus dem Protokoll, bei denen man nicht antworten konnte.
@Test func erkenntFragenMitNachsatz() {
    func asked(_ reply: String, acted: Bool = false) -> Bool { Dialog(after: nil, .init(user: "x", assistant: reply), sawContent: false, acted: acted).asked }
    #expect(asked("Grün ist deine Lieblingsfarbe? Dann verrat mir gern, warum es dir gefällt, oder ich stelle dir eine andere Frage dazu."))
    #expect(asked("Soll ich weitermachen? Das dauert etwa eine Minute."))
    #expect(!asked("Geklickt: Was ist das? 23 Minuten", acted: true))
    #expect(!asked("Die Hauptstadt von Peru ist Lima."))
}
