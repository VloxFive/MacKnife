import Foundation
import Testing
@testable import SidelightCore

@Test func schriftBleibtLesbar() {
    var s = PanelStyle()
    #expect(s.darkText == false && s.stops?.top.opacity == 0.92)
    s.kind = .classic; #expect(s.darkText == nil && s.stops == nil)
    s.kind = .gradient; #expect(s.darkText == false)
    s.top = "#FFE600"; s.bottom = "#FFE600"; #expect(s.darkText == true)
    // Ganz durchsichtig darf nicht durch null teilen.
    s.topOpacity = 0; s.bottomOpacity = 0; #expect(s.darkText != nil)
    #expect(PanelStyle.brightness("#FFFFFF") > 0.99 && PanelStyle.brightness("#000000") == 0 && PanelStyle.brightness("kaputt") == 0)
}
@Test func stilSpeichern() {
    let d = UserDefaults(suiteName: "test.style")!
    d.removePersistentDomain(forName: "test.style")
    #expect(PanelStyle.load(d) == PanelStyle())
    var s = PanelStyle(); s.kind = .gradient; s.top = "#123456"; s.save(d)
    #expect(PanelStyle.load(d) == s)
    d.removePersistentDomain(forName: "test.style")
}
