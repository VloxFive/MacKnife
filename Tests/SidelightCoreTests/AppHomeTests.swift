import Testing
@testable import SidelightCore

/// Ändert sich hier etwas, verlieren installierte Versionen Updates, Einstellungen oder Keys.
@Test func alteKennungenBleiben() {
    #expect(AppHome.release == "local.sidelight" && AppHome.folder.lastPathComponent == "Sidelight")
    #expect(LocalModel.builtIn.server == "Sidelight")
    #expect(AppHome.listedName(file: "MacKnife") == "MacKnife" && AppHome.listedName(file: "Sidelight") == "MacKnife (Sidelight)")
}
