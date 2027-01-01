import AppKit
import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import SidelightCore

/// Zugeklappt wach bleiben. Ohne Adminrechte über denselben Dienst, den auch der Energiesparmodus von macOS benutzt.
/// Der Schalter gilt für den ganzen Mac und bleibt nach einem Absturz stehen, deshalb passt ein kleiner Helfer auf.
enum LidSleep {
    /// kPMSetClamshellSleepState aus IOPMLibDefs.h
    private static let selector: UInt32 = 12

    @discardableResult
    static func disable(_ on: Bool) -> Bool {
        let port = IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))
        guard port != 0 else { return false }
        defer { IOServiceClose(port) }
        var value: UInt64 = on ? 1 : 0
        return IOConnectCallScalarMethod(port, selector, &value, 1, nil, nil) == kIOReturnSuccess
    }

    static var isClosed: Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, nil, 0)?.takeRetainedValue() as? Bool ?? false
    }
    /// Nur MacBooks haben einen Deckel.
    static let hasLid: Bool = {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, nil, 0) != nil
    }()

    /// `Sidelight --lid-guard PID`: wartet, bis MacKnife endet, und stellt dann das normale Verhalten wieder her.
    static func guardProcess(_ pid: pid_t) -> Never {
        signal(SIGHUP, SIG_IGN)
        while kill(pid, 0) == 0 { sleep(2) }
        disable(false)
        exit(0)
    }
}

@MainActor
final class KeepAwake: ObservableObject {
    @Published private(set) var active = false
    /// nil: bis man es ausschaltet.
    @Published private(set) var end: Date?
    @Published private(set) var chosen: AwakeDuration?
    /// Warum es von selbst aufgehört hat oder zugeklappt nicht klappte.
    @Published var note = ""
    @Published var lid = UserDefaults.standard.bool(forKey: "awakeLid") { didSet { UserDefaults.standard.set(lid, forKey: "awakeLid"); applyLid() } }
    @Published var display = UserDefaults.standard.object(forKey: "awakeDisplay") as? Bool ?? true {
        didSet { UserDefaults.standard.set(display, forKey: "awakeDisplay"); if active { assert() } }
    }
    /// Uhrzeit für „Until …“.
    @Published var until = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()
    @Published var pickingTime = false
    var onChange: () -> Void = {}
    var onEvent: (LogText) -> Void = { _ in }

    private var assertions: [IOPMAssertionID] = []
    private var timer: Timer?
    private var helper: Process?
    private var lidOn = false
    /// Uhr, die im Ruhezustand stehen bleibt: So fällt auf, wenn der Mac trotzdem geschlafen hat.
    private var awakeClock = SuspendingClock.now, wallClock = ContinuousClock.now
    private var wasClosed = false

    init() {
        // Von einem Absturz übrig? Andere Programme können denselben Schalter nutzen, deshalb nur, wenn er von uns war.
        if UserDefaults.standard.bool(forKey: "awakeLidSet") { LidSleep.disable(false); UserDefaults.standard.set(false, forKey: "awakeLidSet") }
    }

    func start(_ duration: AwakeDuration) { start(until: duration.end(from: Date()), chosen: duration) }
    func startUntilTime() {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: until)
        pickingTime = false
        start(until: KeepAwakePlan.next(hour: parts.hour ?? 8, minute: parts.minute ?? 0, after: Date()), chosen: nil)
    }
    private func start(until end: Date?, chosen: AwakeDuration?) {
        note = ""
        self.end = end; self.chosen = chosen
        active = true
        assert()
        applyLid()
        awakeClock = .now; wallClock = .now
        timer?.invalidate()
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
        onEvent("on")
        onChange()
    }
    func toggle() { active ? stop() : start(.forever) }

    func stop(_ reason: KeepAwakePlan.Stop? = nil) {
        guard active else { return }
        active = false; end = nil; chosen = nil
        timer?.invalidate(); timer = nil
        release()
        applyLid()
        switch reason {
        case .battery: note = L("Stopped at \(Int(KeepAwakePlan.lowBattery * 100))% battery.", "Bei \(Int(KeepAwakePlan.lowBattery * 100)) % Akku beendet.")
        case .heat: note = L("Stopped because the Mac got too warm.", "Beendet, weil der Mac zu warm wurde.")
        default: break
        }
        onEvent(reason == .battery ? "off, low battery" : reason == .heat ? "off, too warm" : "off")
        onChange()
    }

    private func assert() {
        release()
        for type in [kIOPMAssertionTypePreventUserIdleSystemSleep] + (display ? [kIOPMAssertionTypePreventUserIdleDisplaySleep] : []) {
            var id: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "MacKnife: Keep Awake" as CFString, &id) == kIOReturnSuccess { assertions.append(id) }
        }
    }
    private func release() { assertions.forEach { IOPMAssertionRelease($0) }; assertions = [] }

    private func applyLid() {
        let want = active && lid && LidSleep.hasLid
        guard want != lidOn else { return }
        if want {
            startHelper()
            // Ohne Helfer bliebe der Mac nach einem Absturz zugeklappt wach, im Rucksack wäre das gefährlich.
            guard helper?.isRunning == true, LidSleep.disable(true) else {
                stopHelper()
                note = L("macOS did not allow staying awake with the lid closed.", "macOS hat das Wachbleiben bei geschlossenem Deckel nicht erlaubt.")
                return
            }
        } else {
            LidSleep.disable(false)
            stopHelper()
            // Schon zugeklappt: macOS fragt den Deckel nicht noch einmal ab, also selbst schlafen legen.
            if LidSleep.isClosed, NSScreen.screens.allSatisfy({ CGDisplayIsBuiltin(Self.id($0)) != 0 }) { Self.sleepNow() }
        }
        lidOn = want
        UserDefaults.standard.set(want, forKey: "awakeLidSet")
    }
    private static func id(_ s: NSScreen) -> CGDirectDisplayID { s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0 }
    private static func sleepNow() {
        let port = IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))
        guard port != 0 else { return }
        IOPMSleepSystem(port)
        IOServiceClose(port)
    }

    private func startHelper() {
        guard helper?.isRunning != true, let binary = Bundle.main.executableURL else { return }
        let p = Process()
        p.executableURL = binary
        p.arguments = ["--lid-guard", "\(getpid())"]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run()
        helper = p
    }
    private func stopHelper() { helper?.terminate(); helper = nil }

    private func check() {
        let closed = LidSleep.isClosed
        let slept = wallClock.duration(to: .now) - awakeClock.duration(to: .now)
        awakeClock = .now; wallClock = .now
        if lidOn, closed || wasClosed, slept > .seconds(3) {
            note = L("The Mac slept anyway while the lid was closed.", "Der Mac hat zugeklappt trotzdem geschlafen.")
            onEvent("slept with lid closed")
        }
        wasClosed = closed
        // macOS setzt den Schalter z. B. beim Wechsel des Netzteils zurück.
        if lidOn { LidSleep.disable(true) }
        let power = Self.power()
        if let reason = KeepAwakePlan.stop(now: Date(), end: end, lidClosed: closed, battery: power.level, plugged: power.plugged, heat: ProcessInfo.processInfo.thermalState) { stop(reason) }
    }

    static func power() -> (level: Double?, plugged: Bool) {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let plugged = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? != kIOPSBatteryPowerValue
        for source in IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef] {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any], d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = d[kIOPSCurrentCapacityKey] as? Double, let max = d[kIOPSMaxCapacityKey] as? Double, max > 0 else { continue }
            return (now / max, plugged)
        }
        return (nil, plugged)
    }
}
