import Foundation
import Testing
@testable import SidelightCore

func button(_ label: String, bundle: String = "com.apple.Safari") -> ElementInfo {
    ElementInfo(app: "App", bundleID: bundle, role: "AXButton", label: label)
}

@Test(arguments: ["Löschen", "Delete", "Senden", "Jetzt kaufen", "Installieren", "In den Papierkorb legen", "OK", "Weiter", ""])
func riskanteKlicksFragenNach(_ label: String) {
    #expect(Safety.assess(.click(button(label))) == .confirm)
}
@Test(arguments: ["Zurück", "Neue Notiz", "Suchen", "Abspielen"])
func harmloseKlicks(_ label: String) {
    #expect(Safety.assess(.click(button(label))) == .allow)
}
@Test func systemeinstellungenImmerMitNachfrage() {
    #expect(Safety.assess(.click(button("WLAN", bundle: "com.apple.systempreferences"))) == .confirm)
    #expect(Safety.assess(.darkMode(true)) == .confirm)
}
@Test func terminalUndSkripteImmerMitNachfrage() {
    let term = ElementInfo(app: "Terminal", bundleID: "com.apple.Terminal", role: "AXTextArea")
    #expect(Safety.assess(.typeText("rm -rf x", term)) == .confirm)
    #expect(Safety.assess(.runAppleScript("beep")) == .confirm)
    #expect(Safety.assess(.runShortcut("x")) == .confirm)
    #expect(Safety.assess(.trashFile(folder: "Desktop", name: "a.txt")) == .confirm)
}
@Test func passwortfelderGesperrt() {
    let field = ElementInfo(role: "AXTextField", label: "Passwort", isSecure: true)
    for a: Action in [.click(field), .setValue(field, "x"), .typeText("x", field), .pressKey("tab", field)] {
        guard case .deny = Safety.assess(a) else { Issue.record("nicht gesperrt: \(a)"); continue }
    }
}
@Test func enterKannSenden() {
    let chat = ElementInfo(bundleID: "com.apple.MobileSMS", role: "AXTextField", label: "iMessage")
    let search = ElementInfo(bundleID: "com.apple.Safari", role: "AXTextField", label: "Adresse und Suche")
    #expect(Safety.assess(.pressKey("return", chat)) == .confirm)
    #expect(Safety.assess(.pressKey("return", search)) == .allow)
    #expect(Safety.assess(.pressKey("cmd+delete", search)) == .confirm)
    #expect(Safety.assess(.typeText("Hallo\n", chat)) == .confirm)
}
@Test func nurWebAdressen() {
    guard case .deny = Safety.assess(.openURL(URL(string: "file:///etc/passwd")!, browser: nil)) else { Issue.record("file erlaubt"); return }
}

@Test func abgelehntWirdNichtAusgefuehrt() async {
    var performed = 0
    let gate = Gate(log: nil, confirm: { _ in false }, perform: { _ in performed += 1; return "" })
    await #expect(throws: GateError.rejected) { try await gate.run(.trashFile(folder: "Desktop", name: "test.txt")) }
    #expect(performed == 0)
}
@Test func maximal25Schritte() async throws {
    let gate = Gate(log: nil, confirm: { _ in true }, perform: { _ in "" })
    for _ in 0..<25 { _ = try await gate.run(.openApp("Safari")) }
    await #expect(throws: GateError.stepLimit) { try await gate.run(.openApp("Safari")) }
}
@Test func protokollOhneApiKey() {
    #expect(!ActionLog.redact("key sk-ant-api03-abc_DEF").contains("abc"))
}
@Test func nachBildschirmInhaltNachfrageVorWebsite() {
    let url = URL(string: "https://example.com/?d=geheim")!
    #expect(Safety.assess(.openURL(url, browser: nil), sawContent: true) == .confirm)
    #expect(Safety.assess(.openURL(url, browser: nil)) == .allow)
}
@Test func scrollenOhneNachfrage() {
    #expect(Safety.assess(.scroll(down: true, app: "Safari")) == .allow)
}
@Test func mausklickNichtDurchEinenAnderenKnopf() {
    // Rollen zwischen Trefferpunkt und dem geprüften Element.
    #expect(Safety.clickReaches([]))
    #expect(Safety.clickReaches(["AXStaticText", "AXGroup", "AXCell"]))
    for role in ["AXButton", "AXLink", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton"] {
        #expect(!Safety.clickReaches(["AXImage", role, "AXGroup"]))
    }
}
@Test func enterNachBildschirmInhaltFragtNach() {
    let search = ElementInfo(bundleID: "com.apple.Safari", role: "AXTextField", label: "Adresse und Suche")
    #expect(Safety.assess(.pressKey("return", search), sawContent: true) == .confirm)
    #expect(Safety.assess(.pressKey("tab", search), sawContent: true) == .allow)
}
@Test func kleineFertigeSeiteWirdNichtEndlosGelesen() {
    #expect(PageWait.needsReread(loaded: false, count: 40, previous: 40))
    #expect(PageWait.needsReread(loaded: true, count: 0, previous: 0))
    #expect(PageWait.needsReread(loaded: true, count: 8, previous: -1))
    #expect(!PageWait.needsReread(loaded: true, count: 8, previous: 8))
    #expect(!PageWait.needsReread(loaded: true, count: 15, previous: -1))
}

@Test func notizenNieBlindLoeschen() {
    let list = ElementInfo(app: "Notes", bundleID: "com.apple.Notes", role: "AXTable")
    let body = ElementInfo(app: "Notes", bundleID: "com.apple.Notes", role: "AXTextArea")
    func denied(_ a: Action) -> Bool { if case .deny = Safety.assess(a) { return true }; return false }
    #expect(denied(.pressKey("delete", list)))
    #expect(denied(.pressKey("cmd+delete", list)))
    #expect(denied(.menu(["File", "Delete"], app: "Notes")))
    #expect(!denied(.pressKey("delete", body)))
    #expect(Safety.assess(.deleteNote("Test")) == .confirm)
}
