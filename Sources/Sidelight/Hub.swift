import AppKit
import SidelightCore
import SwiftUI

/// Aussehen und Auswahl von Menü und Notch.
@MainActor
final class Layout: ObservableObject {
    @Published var menu = ModuleList.load("menuModules", MenuModule.self, hidden: \.hiddenByDefault) { didSet { menu.save("menuModules", MenuModule.self); onChange() } }
    @Published var notch = ModuleList.load("notchModules", NotchModule.self, hidden: \.hiddenByDefault) { didSet { notch.save("notchModules", NotchModule.self); onChange() } }
    @Published var activities = ModuleList.load("activityKinds", ActivityKind.self, hidden: \.hiddenByDefault) { didSet { activities.save("activityKinds", ActivityKind.self); onChange() } }
    /// Aufgeklappte Untermenüs.
    @Published var open = Set(UserDefaults.standard.stringArray(forKey: "menuOpen") ?? []) { didSet { UserDefaults.standard.set(Array(open), forKey: "menuOpen") } }

    @Published var notchOn = UserDefaults.standard.bool(forKey: "notchOn") { didSet { UserDefaults.standard.set(notchOn, forKey: "notchOn"); onChange() } }
    @Published var takeNotifications = UserDefaults.standard.bool(forKey: "notchNotifications") { didSet { UserDefaults.standard.set(takeNotifications, forKey: "notchNotifications"); onChange() } }
    /// Sonst öffnet sie erst ein Klick.
    @Published var notchHover = UserDefaults.standard.object(forKey: "notchHover") as? Bool ?? true { didSet { UserDefaults.standard.set(notchHover, forKey: "notchHover") } }
    @Published var notchWidth = UserDefaults.standard.object(forKey: "notchWidth") as? Double ?? 460 { didSet { UserDefaults.standard.set(notchWidth, forKey: "notchWidth"); onChange() } }
    /// Größte Breite, wenn alles nebeneinander steht.
    @Published var notchWide = UserDefaults.standard.object(forKey: "notchWide") as? Double ?? 900 { didSet { UserDefaults.standard.set(notchWide, forKey: "notchWide"); onChange() } }
    /// Höher wird sie nicht, dann lässt sie sich blättern.
    @Published var notchHeight = UserDefaults.standard.object(forKey: "notchHeight") as? Double ?? 440 { didSet { UserDefaults.standard.set(notchHeight, forKey: "notchHeight"); onChange() } }
    /// Höhe der Kacheln, wenn alles nebeneinander steht.
    @Published var notchTile = UserDefaults.standard.object(forKey: "notchTile") as? Double ?? 170 { didSet { UserDefaults.standard.set(notchTile, forKey: "notchTile"); onChange() } }
    @Published var notchHorizontal = UserDefaults.standard.bool(forKey: "notchHorizontal") { didSet { UserDefaults.standard.set(notchHorizontal, forKey: "notchHorizontal"); onChange() } }
    /// Bausteine, die sich eine Zeile teilen oder nur eine schmale Spalte bekommen.
    @Published var notchSmall = Set(UserDefaults.standard.stringArray(forKey: "notchSmall") ?? []) { didSet { UserDefaults.standard.set(Array(notchSmall), forKey: "notchSmall"); onChange() } }
    func isSmall(_ m: NotchModule) -> Bool { notchSmall.contains(m.rawValue) }
    @Published var notchSeconds = UserDefaults.standard.object(forKey: "notchSeconds") as? Double ?? 5 { didSet { UserDefaults.standard.set(notchSeconds, forKey: "notchSeconds") } }
    /// Aussehen auf externen Bildschirmen und Macs ohne Notch.
    @Published var notchElsewhere = UserDefaults.standard.string(forKey: "notchElsewhere").flatMap(NotchElsewhere.init) ?? .island { didSet { UserDefaults.standard.set(notchElsewhere.rawValue, forKey: "notchElsewhere"); onChange() } }
    var onChange: () -> Void = {}

    func toggle(_ key: String) { if open.contains(key) { open.remove(key) } else { open.insert(key) } }
    func reset() {
        menu = ModuleList(MenuModule.self, hidden: \.hiddenByDefault)
    }
    func tileWidth(_ n: NotchModule) -> Double { NotchPlan.tile(n, small: isSmall(n)) }
    func resetNotch() {
        notch = ModuleList(NotchModule.self, hidden: \.hiddenByDefault)
        notchSmall = []; notchWidth = 460; notchWide = 900; notchHeight = 440; notchTile = 170; notchHorizontal = false
        activities = ModuleList(ActivityKind.self, hidden: \.hiddenByDefault)
    }
}

/// Alles, was Menü, Notch und Einstellungen gemeinsam zeigen.
@MainActor
final class Hub: ObservableObject {
    let layout = Layout()
    let awake = KeepAwake()
    let cleaning = CleaningMode()
    let clips = ClipStore()
    let mixer = Mixer()
    let agents = Agents()
    let converter = Converter()
    let media = NowPlaying()
    let agenda = Agenda()
    let terminal = TerminalBox()
    let speed = SpeedTest()
    let timers = Timers.shared
    var previews: Previews?
    var edges: Edges?
    var lid: LidFold?
    @Published var style = PanelStyle.load()
    @Published var readings = Readings()
    @Published var metrics = MetricsConfig()
    /// Aus dem Menü heraus, schließt es vorher.
    var command: () -> Void = {}, fakeSleep: () -> Void = {}, clean: () -> Void = {}, log: () -> Void = {}, quit: () -> Void = {}
    var settings: (SettingsPage?) -> Void = { _ in }
    var openConverter: () -> Void = {}
    /// Aus den Einstellungen: zeigen, wie die Notch gerade aussieht.
    var showNotch: () -> Void = {}
}
