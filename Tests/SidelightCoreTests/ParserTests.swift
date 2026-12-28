import Foundation
import Testing
@testable import SidelightCore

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
@Test(arguments: [
    ("Stell einen Timer auf 5 Minuten", 300), ("Timer 5", 300), ("Timer auf 10 Sekunden stellen", 10),
    ("Timer 1 Stunde und 30 Minuten", 5400), ("Stell mir einen 5-Minuten-Timer", 300), ("Timer auf eine Minute", 60),
    ("Timer für eine halbe Stunde", 1800), ("Timer auf zwei Stunden", 7200), ("Timer 1h 5min", 3900), ("timer to 10 min", 600), ("Timer 30 Minuten und 1 Stunde", 5400),
])
func timerStellen(_ input: String, _ seconds: Int) {
    #expect(parser.parse(input) == [.setTimer(seconds: seconds)])
}
@Test func timerStoppenUndKombinieren() {
    #expect(parser.parse("Timer abbrechen") == [.cancelTimers(seconds: nil)])
    for s in ["timer 5min löschen", "Lösch den 5 Minuten Timer", "Stopp den Timer mit 5 Minuten", "5-Minuten-Timer abbrechen"] {
        #expect(parser.parse(s) == [.cancelTimers(seconds: 300)])
    }
    #expect(parser.parse("Stopp den Timer") == [.cancelTimers(seconds: nil)])
    for s in ["Timer anzeigen", "zeig mir die Timer", "Welche Timer laufen?", "Wie lange noch?", "wie lange läuft der Timer noch"] {
        #expect(parser.parse(s) == [.showTimers])
    }
    #expect(parser.parse("Timer 10 Minuten und öffne Spotify") == [.setTimer(seconds: 600), .openApp("Spotify")])
    #expect(parser.parse("Timer auf 0 Minuten") == nil)
    #expect(parser.parse("Timer bis 15 Uhr") == nil)
    #expect(Translation.parse("Timer auf 5 Minuten") == nil)
    #expect(Action.duration(5400) == "1 Stunde 30 Minuten")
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
