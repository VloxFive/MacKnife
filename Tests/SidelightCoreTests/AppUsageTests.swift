import Foundation
import Testing
@testable import SidelightCore

private let apps = [["Rechner", "Calculator"], ["Reminders"], ["Roblox"], ["RobloxStudio"], ["App Store"], ["Modrinth App"]]
private func rank(_ q: String, _ u: AppUsage, _ now: Date) -> [String] {
    AppSuggest.matches(q, apps, score: { u.score(apps[$0].last!, now: now) }).map { apps[$0].last! }
}
private let day0 = Date(timeIntervalSince1970: 1_000_000)

@Test func oftGeoeffneteAppStehtOben() {
    var u = AppUsage()
    #expect(rank("r", u, day0).first == "Calculator")
    u.record("Roblox", now: day0)
    #expect(rank("r", u, day0).first == "Calculator")   // einmal reicht noch nicht
    u.record("Roblox", now: day0)
    #expect(rank("r", u, day0) == ["Roblox", "Calculator", "Reminders", "RobloxStudio"])
    #expect(rank("rem", u, day0) == ["Reminders"])      // nur passende Apps
}
@Test func gelerntesGiltAuchFuerWortanfang() {
    var u = AppUsage()
    for _ in 0..<3 { u.record("Modrinth App", now: day0) }
    #expect(rank("app", u, day0) == ["Modrinth App", "App Store"])
}
@Test func neueGewohnheitLoestAlteAb() {
    var u = AppUsage()
    for _ in 0..<5 { u.record("Roblox", now: day0) }
    let later = day0.addingTimeInterval(60 * 86_400)
    #expect(u.score("roblox", now: later) == 0)
    for _ in 0..<2 { u.record("Reminders", now: later) }
    #expect(rank("r", u, later).first == "Reminders")
}
@Test func speichernUndVergessen() {
    let d = UserDefaults(suiteName: "sidelight.test.usage")!
    defer { d.removePersistentDomain(forName: "sidelight.test.usage") }
    var u = AppUsage(); u.record("Roblox", now: day0); u.save(d)
    #expect(AppUsage.load(d) == u)
    AppUsage.forget(d)
    #expect(AppUsage.load(d) == AppUsage())
}
