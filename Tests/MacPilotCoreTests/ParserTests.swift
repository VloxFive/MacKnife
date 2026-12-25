import Foundation
import Testing
@testable import MacPilotCore

let parser = CommandParser(appNames: ["safari": "Safari", "notes": "Notes", "system settings": "System Settings", "spotify": "Spotify"])
let youtube = URL(string: "https://youtube.com")!

@Test func testsatzSafariUndYoutube() {
    #expect(parser.parse("Öffne Safari und geh auf YouTube") == [.openURL(youtube, browser: "Safari")])
}
@Test func testsatzNotiz() {
    #expect(parser.parse("Erstell eine Notiz mit Milch, Brot und Red Bull") == [.createNote("Milch\nBrot\nRed Bull")])
}
@Test func testsatzDarkMode() {
    #expect(parser.parse("Mach den Dark Mode an") == [.darkMode(true)])
    #expect(parser.parse("Dunkelmodus aus.") == [.darkMode(false)])
}
@Test func testsatzLoeschen() {
    #expect(parser.parse("Lösch die Datei test.txt auf dem Schreibtisch") == [.trashFile(folder: "Desktop", name: "test.txt")])
}
@Test(arguments: [
    ("Öffne Spotify", Action.openApp("Spotify")), ("starte Notizen bitte", .openApp("Notes")),
    ("Öffne die Einstellungen", nil), ("Öffne Einstellungen", .openApp("System Settings")),
    ("Lautstärke auf 30 %", .setVolume(30)), ("lauter", .changeVolume(10)), ("mach leiser", .changeVolume(-10)), ("Ton aus", .mute(true)),
    ("Geh auf heise.de", .openURL(URL(string: "https://heise.de")!, browser: nil)),
])
func einzelbefehle(_ input: String, _ expected: Action?) {
    #expect(parser.parse(input) == expected.map { [$0] })
}
@Test(arguments: [
    "Schreib Anna, dass ich später komme", "Öffne die Mail von gestern", "Lautstärke auf 300",
    "Erstell eine Notiz mit einem Gedicht über Brot", "Lösch die Datei ../geheim.txt auf dem Schreibtisch",
    "Lösch alle Dateien auf dem Schreibtisch", "Öffne Safari und kauf Milch",
])
func unklaresGehtAnDieKI(_ input: String) {
    #expect(parser.parse(input) == nil)
}
@Test func appVorschlaege() {
    let apps = [["Safari"], ["Notizen", "Notes"], ["Google Chrome"], ["Systemeinstellungen", "System Settings"]]
    #expect(AppSuggest.matches("saf", apps) == [0])
    #expect(AppSuggest.matches("Öffne note", apps) == [1])
    #expect(AppSuggest.matches("chro", apps) == [2])
    #expect(AppSuggest.matches("s", apps) == [0, 3])          // Namensanfang, Reihenfolge der Liste
    #expect(AppSuggest.matches("google c", apps) == [2])
    #expect(AppSuggest.matches("wie wird das Wetter", apps) == [])
    #expect(AppSuggest.matches("öffne ", apps) == [])
    #expect(AppSuggest.matches("", apps) == [])
}
@Test func aufwachwort() {
    #expect(WakeWord.command("Jarvis, öffne Safari.") == "öffne Safari.")
    #expect(WakeWord.command("und dann hey jarvis mach den Dark Mode an") == "mach den Dark Mode an")
    #expect(WakeWord.command("Jarvis. Jarvis, lauter") == "lauter")
    #expect(WakeWord.command("Jarvis.") == "")
    #expect(WakeWord.command("Davvis, öffne Safari.") == "öffne Safari.")   // so schreibt es die Erkennung manchmal
    #expect(WakeWord.command("Dschawis lauter") == "lauter")
    #expect(WakeWord.command("Hey Computer, lauter", name: "computer") == "lauter")
    #expect(WakeWord.command("Jarvis, lauter", name: "Computer") == nil)
    #expect(WakeWord.command("Frau Müller. lauter", name: "Frau Müller") == "lauter")
    #expect(WakeWord.command("Jarvis, lauter", name: " ") == "lauter")    // zu kurz: Jarvis gilt
    #expect(WakeWord.command("a b c", name: "a") == nil)
    #expect(WakeWord.command("öffne Safari") == nil)
    #expect(WakeWord.command("Jarvisson ruft an") == nil)
}
