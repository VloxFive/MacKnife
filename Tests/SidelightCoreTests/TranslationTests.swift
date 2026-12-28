import Testing
@testable import SidelightCore

@Test func uebersetzungErkennen() {
    #expect(Translation.parse("Wie geht es dir auf Englisch")! == ("Wie geht es dir", "Englisch"))
    #expect(Translation.parse("I am in London in deutsch.")! == ("I am in London", "Deutsch"))
    #expect(Translation.parse("Guten Morgen ins Französische")! == ("Guten Morgen", "Französisch"))
    #expect(Translation.parse("Öffne YouTube in Safari") == nil)
    #expect(Translation.parse("Lautstärke auf 30") == nil)
    #expect(Translation.parse("auf Englisch") == nil)
}
