import Foundation
import Testing
@testable import SidelightCore

@Test(arguments: [
    ("Schreib Max auf Discord: Bin gleich da", "Max", Messenger.discord, "Bin gleich da"),
    ("Schreib auf Discord an Max: Kommst du?", "Max", .discord, "Kommst du?"),
    ("Schick Max eine Nachricht auf Root: hi", "Max", .root, "hi"),
    ("Discord-Nachricht an Max: hi", "Max", .discord, "hi"),
    ("Schreib in Discord an #general: Hallo zusammen", "#general", .discord, "Hallo zusammen"),
    ("Send a message to Max on Discord: I'm late", "Max", .discord, "I'm late"),
    ("message Max on root: Test", "Max", .root, "Test"),
    ("SMS an Mama: ok", "Mama", .messages, "ok"),
])
func dienstErkennen(_ input: String, _ name: String, _ service: Messenger, _ text: String) {
    #expect(parser.parse(input) == [.sendMessage(name: name, handle: "", text: text, service: service)])
}
@Test func dienstImTextZaehltNicht() {
    #expect(parser.parse("Schreib Max: Bist du auf Discord?") == [.sendMessage(name: "Max", handle: "", text: "Bist du auf Discord?")])
    for other in ["Schreib auf Discord: hallo", "Schreib Max auf WhatsApp: hallo", "Schreib Max auf Discord und Root: hallo", "Schreib Max auf Discord, dass ich komme"] {
        if case .sendMessage? = parser.parse(other)?.first { Issue.record("\(other)") }
    }
}
@Test func hauptMessengerSpeichern() {
    let d = UserDefaults(suiteName: "test.messenger")!
    d.removePersistentDomain(forName: "test.messenger")
    #expect(MessengerConfig.load(d) == MessengerConfig() && MessengerConfig().order == [.messages])
    MessengerConfig(main: .discord, second: .messages).save(d)
    #expect(MessengerConfig.load(d).order == [.discord, .messages])
    MessengerConfig(main: .root).save(d)
    #expect(MessengerConfig.load(d).order == [.root] && MessengerConfig(main: .root, second: .root).order == [.root])
    d.removePersistentDomain(forName: "test.messenger")
}
@Test func nurDerRichtigeChat() {
    #expect(ChatMatch.pick("Max", from: ["Maximilian, maxi", "Max, max_99", "Max, max_99"]) == .one(1))
    #expect(ChatMatch.pick("max_99", from: ["Max, max_99"]) == .one(0))
    #expect(ChatMatch.pick("@Max", from: ["Max Muster, mm", "Maxi"]) == .one(0))
    #expect(ChatMatch.pick("Max", from: ["Max, max_1", "Max, max_2"]) == .several(["Max, max_1", "Max, max_2"]))
    let twins = ["Max, User, max", "Max, User, max_2"]
    #expect(ChatMatch.pick("max", from: twins) == .several(twins) && ChatMatch.pick("@max", from: twins) == .one(0) && ChatMatch.pick("@max_2", from: twins) == .one(1))
    #expect(ChatMatch.hasTwin(twins[0], in: twins) && !ChatMatch.hasTwin("Max, User, max", in: ["Max, User, max", "Max", "Anna, User, a"]))
    #expect(ChatMatch.pick("Max", from: ["Maximilian", "Anna"]) == .none && ChatMatch.pick(" ", from: ["Max"]) == .none)
}
@Test func nurDasRichtigeEingabefeld() {
    #expect(ChatMatch.isComposer("Message @Max", for: "Max, max_99"))
    #expect(ChatMatch.isComposer("Message @MaX1", for: "Max1") && !ChatMatch.isComposer("Message @MaX12", for: "Max1"))
    #expect(ChatMatch.same("@MaX1", "max1") && !ChatMatch.same("Max", "Maxi") && !ChatMatch.same("", " "))
    #expect(ChatMatch.isComposer("Nachricht an #general", for: "general, Server"))
    #expect(ChatMatch.isComposer("Nachricht an @Max Muster", for: "Max Muster, mm"))
    #expect(!ChatMatch.isComposer("Message @Anna", for: "Max, max_99"))
    #expect(!ChatMatch.isComposer("Message @Maxi", for: "Max") && !ChatMatch.isComposer("Search", for: "Max"))
    #expect(!ChatMatch.isComposer("Message @Max", for: "Max Muster, mm"))
    #expect(ChatMatch.looksLikeComposer("Message @Max") && !ChatMatch.looksLikeComposer("Where would you like to go?"))
}
@Test func discordTipptNurUndFragtBeiFremdemInhalt() {
    let a = Action.sendMessage(name: "Max", handle: "", text: "hi", service: .discord)
    #expect(Safety.assess(a) == .allow && Safety.assess(a, sawContent: true, permissions: Permissions(messages: true)) == .confirm)
    for bad: Action in [.sendMessage(name: " ", handle: "", text: "x", service: .root), .sendMessage(name: "Max\nx", handle: "", text: "x", service: .discord),
                        .sendMessage(name: "Max", handle: "", text: " ", service: .discord), .sendMessage(name: "Max", handle: "", text: "x", service: .messages)] {
        guard case .deny = Safety.assess(bad) else { Issue.record("\(bad)"); continue }
    }
}
@Test(arguments: ["a\nb", "a\r\nb", "a\rb"]) func zeilenumbruchSchicktNichtsAb(_ text: String) {
    #expect(ChatText.clean(text, for: .root) == "a b" && ChatText.clean(text, for: .discord) == "a\nb")
    #expect(Safety.assess(.sendMessage(name: "Max", handle: "", text: text, service: .discord)) == .confirm)
}
