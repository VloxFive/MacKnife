import AppKit
import AudioToolbox
import CoreAudio
import EventKit
import IOKit.ps
import Network
import SidelightCore

/// Eine Live-Aktivität neben der Notch.
struct Activity: Identifiable {
    let id: String, kind: ActivityKind
    var title: String
    var detail = ""
    /// Kurz genug für den Platz rechts neben der Notch.
    var value = ""
    var symbol: String
    var icon: NSImage?
    var tint = NSColor.white
    var progress: Double?
    /// Läuft rückwärts bis dahin.
    var countdown: Date?
    /// Verschwindet dann von selbst. nil: bleibt, bis es vorbei ist.
    var until: Date?
    var open: (() -> Void)?
    /// Beschriftung des Knopfs, sonst „Öffnen“.
    var action: String?
}

/// Sammelt, was gerade läuft. Ausgeblendete Arten werden gar nicht erst beobachtet, soweit das etwas kostet.
@MainActor
final class Activities: ObservableObject {
    @Published private(set) var all: [Activity] = []
    /// Neue Meldung, die kurz aufklappen soll.
    var onPeek: (Activity) -> Void = { _ in }
    private let hub: Hub, engine: LocalEngine
    private var expiry: Timer?, tick: Timer?
    private var started = false
    private let network = NWPathMonitor()
    private var online: Bool?
    private var plugged: Bool?, warned = false
    private var output = AudioObjectID(0)
    private let calendar = EKEventStore()
    private var calendarAt = Date.distantPast

    init(hub: Hub, engine: LocalEngine) { self.hub = hub; self.engine = engine }

    private func wants(_ k: ActivityKind) -> Bool { hub.layout.activities.isVisible(k) }
    /// In der gewählten Reihenfolge: Was oben steht, gewinnt den Platz neben der Notch.
    var visible: [Activity] {
        let order = hub.layout.activities.visible(ActivityKind.self)
        return all.filter { wants($0.kind) }.sorted { (order.firstIndex(of: $0.kind) ?? 99) < (order.firstIndex(of: $1.kind) ?? 99) }
    }

    func put(_ a: Activity, peek: Bool = false, stays: Bool = false) {
        guard wants(a.kind) else { return }
        var a = a
        if peek, !stays, a.until == nil { a.until = Date().addingTimeInterval(hub.layout.notchSeconds) }
        if let i = all.firstIndex(where: { $0.id == a.id }) { all[i] = a } else { all.append(a) }
        if peek { onPeek(a) }
        schedule()
    }
    func remove(_ id: String) { if all.contains(where: { $0.id == id }) { all.removeAll { $0.id == id } } }
    private func schedule() {
        expiry?.invalidate(); expiry = nil
        guard let next = all.compactMap(\.until).min() else { return }
        let t = Timer(timeInterval: max(0.05, next.timeIntervalSinceNow), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.all.removeAll { $0.until.map { $0 <= Date() } == true }; self?.schedule() }
        }
        RunLoop.main.add(t, forMode: .common)
        expiry = t
    }

    func stop() { tick?.invalidate(); tick = nil; all = [] }
    func start() {
        tick?.invalidate()
        // Für Dinge ohne eigene Meldung: Downloads, Speedtest, Umwandlung, Mikrofon, Termine.
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.poll() } }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        tick = t
        refresh()
        poll()
        guard !started else { return }
        started = true
        network.pathUpdateHandler = { [weak self] path in
            let ok = path.status == .satisfied
            Task { @MainActor in
                guard let self, self.online != ok else { return }
                let first = self.online == nil
                self.online = ok
                if !first { self.put(Activity(id: "network", kind: .network, title: ok ? L("Internet is back", "Internet ist wieder da") : L("No internet", "Kein Internet"), symbol: ok ? "wifi" : "wifi.slash", tint: ok ? .systemGreen : .systemRed), peek: self.tick != nil) }
            }
        }
        network.start(queue: .global(qos: .utility))
        output = AudioInfo.output
        AudioInfo.listen(AudioInfo.system, kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in self?.outputChanged() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] n in
            let url = n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL, name = n.userInfo?[NSWorkspace.localizedVolumeNameUserInfoKey] as? String
            MainActor.assumeIsolated {
                guard let self, self.tick != nil, let url, let name else { return }
                self.put(Activity(id: "drive", kind: .drive, title: name, detail: L("Connected. Click to open.", "Verbunden. Klick öffnet es."), symbol: "externaldrive.fill", tint: .systemBlue, open: { NSWorkspace.shared.open(url) }), peek: true)
            }
        }
        let source = IOPSNotificationCreateRunLoopSource({ ref in
            let me = Unmanaged<Activities>.fromOpaque(ref!).takeUnretainedValue()
            MainActor.assumeIsolated { me.power() }
        }, Unmanaged.passUnretained(self).toOpaque()).takeRetainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        plugged = KeepAwake.power().plugged
    }

    private func power() {
        let p = KeepAwake.power()
        guard let level = p.level, tick != nil else { return }
        if p.plugged != plugged {
            plugged = p.plugged
            put(Activity(id: "battery", kind: .battery, title: p.plugged ? L("Charging", "Lädt") : L("On battery", "Akkubetrieb"), value: Show.percent(level), symbol: p.plugged ? "bolt.fill" : "battery.75percent", tint: p.plugged ? .systemGreen : .white, progress: level), peek: true)
        }
        if p.plugged || level > 0.25 { warned = false }
        else if level <= 0.2, !warned {
            warned = true
            put(Activity(id: "battery", kind: .battery, title: L("Battery is low", "Akku ist schwach"), value: Show.percent(level), symbol: "battery.25percent", tint: .systemRed, progress: level), peek: true)
        }
    }
    private func outputChanged() {
        let now = AudioInfo.output
        guard now != output, tick != nil else { return }
        output = now
        let kind = AudioInfo.transport(now), name = AudioInfo.name(now)
        // Eigene, unsichtbare Geräte des Mixers nicht melden.
        guard !name.isEmpty, kind != kAudioDeviceTransportTypeAggregate else { return }
        put(Activity(id: "device", kind: .device, title: name, detail: L("Sound now plays here", "Ton kommt jetzt von hier"), symbol: [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(kind) ? "headphones" : "hifispeaker.fill", tint: .systemTeal), peek: true)
    }

    /// Alles, was sich von selbst meldet: Keep Awake, Musik, Timer, KI.
    func refresh() {
        guard tick != nil else { return }
        set("keepAwake", hub.awake.active) { Activity(id: "keepAwake", kind: .keepAwake, title: "Keep Awake", value: hub.awake.end == nil ? "∞" : "", symbol: "cup.and.saucer.fill", tint: .systemOrange, countdown: hub.awake.end) }
        set("media", hub.media.song?.playing == true) {
            let s = hub.media.song!
            return Activity(id: "media", kind: .media, title: s.title, detail: s.artist, symbol: "music.note", icon: hub.media.art, tint: .systemPink)
        }
        let timer = hub.timers.entries.first
        set("timer", timer != nil) { Activity(id: "timer", kind: .timer, title: L("Timer", "Timer"), symbol: "timer", tint: .systemOrange, countdown: timer!.end) }
        let rings = !hub.timers.ringing.isEmpty, was = all.contains { $0.id == "ring" }
        set("ring", rings) { Activity(id: "ring", kind: .timerDone, title: L("Time’s up", "Timer abgelaufen"), detail: Action.duration(hub.timers.ringing[0]), symbol: "bell.fill", tint: .systemOrange, open: { Timers.shared.silenceAlarm() }, action: L("Stop", "Stopp")) }
        if rings, !was, let a = all.first(where: { $0.id == "ring" }) { onPeek(a) }
        let request = hub.agents.requests.first
        set("approval", request != nil) { Activity(id: "approval", kind: .approval, title: L("\(request!.service.title) needs you", "\(request!.service.title) braucht dich"), detail: request!.project, value: hub.agents.requests.count > 1 ? "\(hub.agents.requests.count)" : "", symbol: "hand.raised.fill", tint: .systemOrange) }
        let busy = hub.agents.sessions.filter(\.working)
        set("aiWorking", !busy.isEmpty) { Activity(id: "aiWorking", kind: .aiWorking, title: L("\(busy[0].service.title) is working", "\(busy[0].service.title) arbeitet"), detail: busy[0].project, value: busy.count > 1 ? "\(busy.count)" : "", symbol: "sparkles", tint: .systemPurple) }
        poll()
    }
    private func set(_ id: String, _ on: Bool, _ make: () -> Activity) { if on { put(make()) } else { remove(id) } }

    private func poll() {
        guard tick != nil else { return }
        set("convert", hub.converter.running) { Activity(id: "convert", kind: .convert, title: L("Converting files", "Wandle Dateien um"), value: Show.percent(hub.converter.total), symbol: "arrow.triangle.2.circlepath", tint: .systemIndigo, progress: hub.converter.total) }
        set("speed", hub.speed.state == .running) { Activity(id: "speed", kind: .speed, title: L("Speed test", "Speedtest"), symbol: "gauge.with.needle", tint: .systemBlue) }
        let tool = [ConvertTool.ffmpeg, .pandoc].first { $0.progress != nil }
        set("download", tool != nil || engine.state == .loading) {
            let p = tool?.progress ?? Double(engine.loaded) / Double(max(1, engine.ai.downloadSize))
            return Activity(id: "download", kind: .download, title: tool?.title ?? L("Local AI", "Lokale KI"), value: Show.percent(p), symbol: "arrow.down.circle.fill", tint: .systemBlue, progress: p)
        }
        if wants(.recording) { set("recording", AudioInfo.isRunning(AudioInfo.input)) { Activity(id: "recording", kind: .recording, title: L("Microphone in use", "Mikrofon in Benutzung"), symbol: "mic.fill", tint: .systemOrange) } }
        if !wants(.calendar) { remove("calendar") }
        else if Date().timeIntervalSince(calendarAt) > 30, EKEventStore.authorizationStatus(for: .event) == .fullAccess {
            calendarAt = Date()
            let now = calendarAt, found = calendar.events(matching: calendar.predicateForEvents(withStart: now, end: now.addingTimeInterval(1800), calendars: nil)).filter { !$0.isAllDay && $0.startDate > now }.min { $0.startDate < $1.startDate }
            set("calendar", found != nil) { Activity(id: "calendar", kind: .calendar, title: found!.title ?? L("Event", "Termin"), detail: L("at \(AppLanguage.time(found!.startDate))", "um \(AppLanguage.time(found!.startDate))"), symbol: "calendar", tint: .systemRed, countdown: found!.startDate) }
        }
    }
}
