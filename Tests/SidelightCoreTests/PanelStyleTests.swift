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
    var s = PanelStyle(); s.kind = .gradient; s.top = "#123456"; s.tintStrength = 0.4; s.tintColor = "#00FF00"; s.roundness = 0.9; s.flat = [.cards]; s.save(d)
    #expect(PanelStyle.load(d) == s)
    d.removePersistentDomain(forName: "test.style")
}

@Test func olderStyleSurvivesUpdate() throws {
    let old = Data(##"{"kind":"gradient","top":"#123456","bottom":"#654321","topOpacity":0.8,"bottomOpacity":0.2}"##.utf8)
    let s = try JSONDecoder().decode(PanelStyle.self, from: old)
    #expect(s.kind == .gradient && s.top == "#123456" && s.topOpacity == 0.8 && s.transparency == 0.5 && !s.clearGlass && s.tintStrength == 0 && s.roundness == 0.5 && GlassArea.allCases.allSatisfy(s.has))
    // Ein unbekannter Bereich kostet nicht den ganzen Stil.
    let odd = try JSONDecoder().decode(PanelStyle.self, from: Data(##"{"kind":"classic","flat":["menu","gibtsnicht"],"roundness":7}"##.utf8))
    #expect(odd.kind == .classic && odd.flat == [.menu] && odd.roundness == 1)
}
@Test func transparencyGoesFromSolidToGlass() {
    var s = PanelStyle()
    #expect(s.stops?.top.opacity == 0.92 && s.stops?.bottom.opacity == 0.3)
    s.transparency = 0
    #expect(s.stops?.top.opacity == 1 && s.stops?.bottom.opacity == 1)
    s.transparency = 1
    #expect(s.stops?.top.opacity == 0 && s.stops?.bottom.opacity == 0)
}

@Test func farbtonBleibtLesbar() {
    for hex in ["#FFD60A", "#FFFFFF", "#0A6CFF", "#000000", "#000080"] {
        #expect(PanelStyle.brightness(PanelStyle.readable(hex, dark: true)) <= 0.16)
        #expect(PanelStyle.brightness(PanelStyle.readable(hex, dark: false)) >= 0.5)
    }
    #expect(PanelStyle.readable("#000080", dark: true) == "#000080" && PanelStyle.readable("kaputt", dark: true) == "kaputt")
}

@Test func eigenesGlasJeOrt() throws {
    var s = PanelStyle(); s.transparency = 0.3
    var g = s.shared; g.transparency = 0.9; g.flat = [.cards]; s[.notch] = g
    #expect(s.at(.notch).transparency == 0.9 && !s.at(.notch).has(.cards) && s.at(.menu).transparency == 0.3 && s.at(.menu).has(.cards))
    // Später Geändertes gilt nur dort, wo es nichts Eigenes gibt.
    s.transparency = 0.1
    #expect(s.at(.notch).transparency == 0.9 && s.at(.windows).transparency == 0.1)
    #expect(try JSONDecoder().decode(PanelStyle.self, from: JSONEncoder().encode(s)) == s)
    #expect(try JSONDecoder().decode(PanelStyle.self, from: Data(##"{"kind":"classic","own":{"notch":{"kaputt":1}}}"##.utf8)).kind == .classic)
    s[.notch] = nil; #expect(s.at(.notch).transparency == 0.1)
}
