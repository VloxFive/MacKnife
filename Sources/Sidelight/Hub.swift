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
    @Published var notchSeconds = UserDefaults.standard.object(forKey: "notchSeconds") as? Double ?? 5 { didSet { UserDefaults.standard.set(notchSeconds, forKey: "notchSeconds") } }
    /// Auch auf Bildschirmen ohne Notch, dann als kleine Insel oben in der Mitte.
    @Published var notchAnyScreen = UserDefaults.standard.object(forKey: "notchAnyScreen") as? Bool ?? true { didSet { UserDefaults.standard.set(notchAnyScreen, forKey: "notchAnyScreen"); onChange() } }
    var onChange: () -> Void = {}

    func toggle(_ key: String) { if open.contains(key) { open.remove(key) } else { open.insert(key) } }
    func reset() {
        menu = ModuleList(MenuModule.self, hidden: \.hiddenByDefault)
    }
    func resetNotch() {
        notch = ModuleList(NotchModule.self, hidden: \.hiddenByDefault)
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
    let speed = SpeedTest()
    let timers = Timers.shared
    @Published var style = PanelStyle.load()
    @Published var readings = Readings()
    @Published var metrics = MetricsConfig()
    /// Aus dem Menü heraus, schließt es vorher.
    var command: () -> Void = {}, fakeSleep: () -> Void = {}, clean: () -> Void = {}, log: () -> Void = {}, quit: () -> Void = {}
    var settings: (SettingsPage?) -> Void = { _ in }
    var openConverter: () -> Void = {}
}
