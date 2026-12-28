import Foundation
import Testing
@testable import SidelightCore

/// Führt `body` mit deutscher Oberfläche aus, ohne andere Tests umzustellen.
func inGerman<T>(_ body: () throws -> T) rethrows -> T { try AppLanguage.$override.withValue(.de, operation: body) }
func inGerman<T>(_ body: () async throws -> T) async rethrows -> T { try await AppLanguage.$override.withValue(.de, operation: body) }

@Test func englischIstStandard() {
    #expect(AppLanguage.current == .en && AppLanguage.speech == .en)
    #expect(Action.duration(5400) == "1 hour 30 minutes")
    #expect(Action.setVolume(30).summary == "Volume to 30%")
    #expect(Gate.maxSteps == 25 && GateError.rejected.errorDescription == "Declined by the user.")
    #expect(BuiltInAI.gigabytes(6_616_615_741) == "6.6 GB")
}
@Test func deutschLaesstSichWaehlen() {
    inGerman {
        #expect(Action.duration(5400) == "1 Stunde 30 Minuten")
        #expect(Action.setVolume(30).summary == "Lautstärke auf 30 %")
        #expect(GateError.rejected.errorDescription == "Vom Benutzer abgelehnt.")
        #expect(BuiltInAI.gigabytes(6_616_615_741) == "6,6 GB")
    }
}
@Test func kiAntwortetInDerSpracheDerApp() async throws {
    func sent(_ model: String?) async throws -> String {
        let t = FakeTransport([done])
        _ = try await Agent(transport: t, choice: model == nil ? .haiku : .local, localModel: model, tools: [], execute: { _ in ToolOutput("") }).run("x")
        return String(decoding: try JSONSerialization.data(withJSONObject: t.bodies[0]), as: UTF8.self)
    }
    let claude = try await sent(nil), local = try await sent("m")
    #expect(claude.contains("Antworte immer auf Englisch") && claude.contains("Answer in English.") && !claude.contains("auf Deutsch"))
    #expect(local.contains("Always answer in English") && local.contains("Answer in English.") && !local.contains("answer in German"))
    try await inGerman {
        let claude = try await sent(nil), local = try await sent("m")
        #expect(claude.contains("Antworte immer auf Deutsch") && claude.contains("Antworte auf Deutsch.") && !claude.contains("Answer in English"))
        #expect(local.contains("Always answer in German") && !local.contains("answer in English"))
    }
}

/// Befehle gehen immer in beiden Sprachen, egal wie die Oberfläche steht.
@Test(arguments: [
    ("Open Safari", Action.openApp("Safari")), ("please open the Spotify app", .openApp("Spotify")), ("open settings", .openApp("System Settings")),
    ("start Spotify", .openApp("Spotify")), ("Öffne Safari", .openApp("Safari")),
    ("open youtube", .openURL(youtube, browser: nil)), ("Go to YouTube", .openURL(youtube, browser: nil)),
    ("Open Safari and go to YouTube", .openURL(youtube, browser: "Safari")),
    ("Volume 30", .setVolume(30)), ("Set the volume to 30 percent", .setVolume(30)), ("turn the volume down to 20%", .setVolume(20)),
    ("louder", .changeVolume(10)), ("turn it up", .changeVolume(10)), ("Turn down the volume a bit", .changeVolume(-10)), ("make it a little quieter", .changeVolume(-10)), ("volume up", .changeVolume(10)),
    ("mute", .mute(true)), ("turn off the sound", .mute(true)), ("unmute", .mute(false)), ("sound on", .mute(false)),
    ("Turn on dark mode", .darkMode(true)), ("dark mode off", .darkMode(false)), ("disable dark mode", .darkMode(false)),
    ("Create a note with milk, bread and Red Bull", .createNote("milk\nbread\nRed Bull")), ("Note: call the bank", .createNote("call the bank")),
    ("Delete the file test.txt on the desktop", .trashFile(folder: "Desktop", name: "test.txt")),
    ("move test.txt from my downloads folder to the trash", .trashFile(folder: "Downloads", name: "test.txt")),
    ("Call Mom", .call(name: "Mom", handle: "", video: false)), ("call Max Miller on FaceTime", .call(name: "Max Miller", handle: "", video: true)),
    ("video call with Mom", .call(name: "Mom", handle: "", video: true)), ("FaceTime audio with Mom", .call(name: "Mom", handle: "", video: false)),
    ("Set a timer for 5 minutes", .setTimer(seconds: 300)), ("Start a 10-second timer", .setTimer(seconds: 10)), ("timer 1 hour and 30 minutes", .setTimer(seconds: 5400)),
    ("timer for half an hour", .setTimer(seconds: 1800)), ("set a timer for an hour and a half", .setTimer(seconds: 5400)), ("twenty-five minute timer", .setTimer(seconds: 1500)),
    ("set a timer for two hours", .setTimer(seconds: 7200)), ("Set timer to 5", .setTimer(seconds: 300)),
    ("cancel the 5 minute timer", .cancelTimers(seconds: 300)), ("stop all timers", .cancelTimers(seconds: nil)), ("stop the timer for 5 minutes", .cancelTimers(seconds: 300)),
    ("show my timers", .showTimers), ("how much time is left on my timer?", .showTimers), ("which timers are running", .showTimers),
])
func englischeBefehle(_ input: String, _ expected: Action) {
    #expect(parser.parse(input) == [expected])
    inGerman { #expect(parser.parse(input) == [expected]) }
}
@Test func englischeKombination() {
    #expect(parser.parse("Set a timer for 10 minutes and open Spotify") == [.setTimer(seconds: 600), .openApp("Spotify")])
}
@Test(arguments: [
    "Write Anna that I'm late", "open the mail from yesterday", "volume 300", "volume down 20", "create a note with a poem about bread", "call a taxi", "call me later",
    "call Mom when I get home", "set a timer until 3 pm", "delete all files on the desktop", "open Safari and buy milk", "timer for one and a half hours", "set a timer for 0 minutes",
])
func unklaresEnglischGehtAnDieKI(_ input: String) { #expect(parser.parse(input) == nil) }

@Test func englischUebersetzen() {
    #expect(Translation.parse("Good morning in German")! == ("Good morning", "German"))
    #expect(Translation.parse("translate good morning to French.")! == ("good morning", "French"))
    #expect(Translation.parse("How do you say good night in Italian?")! == ("good night", "Italian"))
    for s in ["Set the language to German", "write an email in German", "translate this page into English", "open YouTube in Safari", "answer in German"] {
        #expect(Translation.parse(s) == nil, "\(s)")
    }
    #expect((Translation.body("x", to: "German")["system"] as? String)?.contains("into German") == true)
    #expect((Translation.body("x", to: "Englisch")["system"] as? String)?.contains("ins Englische") == true)
}
@Test func englischeAntwortenUndRueckfragen() {
    for s in ["yes", "Sure", "no, the other one", "yeah open Safari"] { #expect(Dialog.isAnswer(s, actions: [.openApp("Safari")]), "\(s)") }
    #expect(!Dialog.isAnswer("Open Safari", actions: [.openApp("Safari")]))
    #expect(Dialog.asks("I need more details. Please tell me the title.") && Dialog.asks("Let me know which playlist you mean.")
            && !Dialog.asks("Safari is open.") && !Dialog.asks("The volume is lower now. Let me know if it’s still too loud."))
}
