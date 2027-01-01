import AppKit
import SidelightCore

/// Liest die Finger auf dem Trackpad. Dafür hat macOS keinen offiziellen Weg, deshalb wird alles einzeln nachgesehen und fehlt im Zweifel einfach.
/// Die Bilder kommen auf einem eigenen Thread von macOS. Zum Hauptthread geht nur, was daraus folgt.
final class Trackpad: @unchecked Sendable {
    private typealias Device = UnsafeMutableRawPointer
    private typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeRawPointer?, Int32, Double, Int32) -> Int32
    private static let lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW)
    private static func f<T>(_ name: String, _ type: T.Type) -> T? { lib.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: type) } }
    private static let list = f("MTDeviceCreateList", (@convention(c) () -> Unmanaged<CFArray>?).self)
    private static let register = f("MTRegisterContactFrameCallback", (@convention(c) (Device, Callback) -> Void).self)
    private static let unregister = f("MTUnregisterContactFrameCallback", (@convention(c) (Device, Callback) -> Void).self)
    private static let begin = f("MTDeviceStart", (@convention(c) (Device, Int32) -> Int32).self)
    private static let halt = f("MTDeviceStop", (@convention(c) (Device) -> Int32).self)
    private static let running = f("MTDeviceIsRunning", (@convention(c) (Device) -> Bool).self)
    private static let surface = f("MTDeviceGetSensorSurfaceDimensions", (@convention(c) (Device, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32).self)

    static let shared = Trackpad()
    private let lock = NSLock()
    private var trackers: [Device: EdgeTracker] = [:]
    private var zones: [PadEdge: EdgeZone] = [:]
    private var edges = false, live = false, shown = 0.0, frames = 0, spot = CGPoint.zero, seen = 0.0
    /// Nie freigeben: macOS greift nach dem Anhalten manchmal noch einmal darauf zu.
    private var kept: [CFArray] = []
    private var devices: [Device] = []
    /// Auf dem Hauptthread, mit dem Ort des Zeigers beim Aufsetzen.
    var onEdge: @MainActor @Sendable (EdgeTracker.Event, CGPoint) -> Void = { _, _ in }
    /// Nur solange die Einstellungen offen sind: Finger von 0 bis 1.
    var onTouches: @MainActor @Sendable ([CGPoint]) -> Void = { _ in }

    /// Maße des ersten Trackpads in Millimetern.
    private(set) var pad = CGSize(width: 125, height: 77)
    var count: Int { lock.withLock { frames } }
    var found: Bool { !devices.isEmpty }
    var healthy: Bool { !devices.isEmpty && devices.allSatisfy { Self.running?($0) ?? true } }
    /// Zeit des letzten Bildes.
    var last: Double { lock.withLock { seen } }

    func set(zones: [PadEdge: EdgeZone], edges: Bool, live: Bool) {
        lock.withLock {
            self.zones = zones; self.edges = edges; self.live = live
            for d in trackers.keys { trackers[d]?.zones = zones }
        }
    }

    /// Nach dem Aufwachen gibt es das alte Gerät manchmal nicht mehr. Deshalb jedes Mal neu suchen.
    @discardableResult func start() -> Bool {
        stop()
        guard let list = Self.list, let register = Self.register, let begin = Self.begin, let all = list()?.takeRetainedValue() else { return false }
        kept.append(all)
        for i in 0..<CFArrayGetCount(all) {
            guard let p = CFArrayGetValueAtIndex(all, i) else { continue }
            let d = Device(mutating: p)
            var w: Int32 = 0, h: Int32 = 0
            _ = Self.surface?(d, &w, &h)
            // Hundertstel Millimeter. Die Magic Mouse ist höher als breit und hat keine Ränder zum Wischen.
            guard w > h, h > 2000 else { continue }
            let size = CGSize(width: Double(w) / 100, height: Double(h) / 100)
            lock.withLock { trackers[d] = EdgeTracker(zones: zones, pad: size) }
            register(d, Self.callback)
            guard begin(d, 0) == 0 else { Self.unregister?(d, Self.callback); lock.withLock { trackers[d] = nil }; continue }
            if devices.isEmpty { pad = size }
            devices.append(d)
        }
        return !devices.isEmpty
    }
    func stop() {
        for d in devices { Self.unregister?(d, Self.callback); _ = Self.halt?(d) }
        devices = []
        lock.withLock { trackers = [:] }
    }
    /// Was gerade läuft, zählt nicht mehr, bis alle Finger weg sind.
    func cancel() { lock.withLock { for d in trackers.keys { _ = trackers[d]?.cancel() } } }

    private static let callback: Callback = { device, data, n, _, _ in
        if let device { Trackpad.shared.take(device, data, Int(n)) }
        return 0
    }
    /// Ein Finger belegt 96 Bytes: Kennung bei 16, Zustand bei 20, Ort von 0 bis 1 bei 32 und 36.
    private func take(_ device: UnsafeMutableRawPointer, _ data: UnsafeRawPointer?, _ n: Int) {
        var raw: [(Int, Double, Double)] = []
        if let data, n > 0, n < 20 {
            for i in 0..<n {
                let p = data + i * 96, state = p.loadUnaligned(fromByteOffset: 20, as: Int32.self)
                // 3 setzt auf, 4 liegt. Alles andere schwebt nur oder hebt gerade ab.
                guard state == 3 || state == 4 else { continue }
                let x = p.loadUnaligned(fromByteOffset: 32, as: Float.self), y = p.loadUnaligned(fromByteOffset: 36, as: Float.self)
                guard x.isFinite, y.isFinite, (-0.2...1.2).contains(x), (-0.2...1.2).contains(y) else { continue }
                raw.append((Int(p.loadUnaligned(fromByteOffset: 16, as: Int32.self)), Double(min(1, max(0, x))), Double(min(1, max(0, y)))))
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        frames += 1; seen = now
        var events: [EdgeTracker.Event] = []
        if edges, var t = trackers[device] {
            let busy = t.open && !raw.isEmpty && (CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < 0.35 || CGEventSource.buttonState(.combinedSessionState, button: .left))
            events = t.frame(raw.map { PadTouch(id: $0.0, x: $0.1 * t.pad.width, y: $0.2 * t.pad.height) }, busy: busy)
            trackers[device] = t
            if events.contains(.near) { spot = CGEvent(source: nil)?.location ?? .zero }
        }
        let at = spot, show = live && (raw.isEmpty || now - shown > 0.03)
        if show { shown = now }
        lock.unlock()
        let edge = onEdge, touches = onTouches
        for e in events where e != .near { DispatchQueue.main.async { MainActor.assumeIsolated { edge(e, at) } } }
        if show { let p = raw.map { CGPoint(x: $0.1, y: $0.2) }; DispatchQueue.main.async { MainActor.assumeIsolated { touches(p) } } }
    }
    #if TESTLAUF
    /// Denselben Weg gehen wie macOS, mit erfundenen Fingern.
    func fake(_ fingers: [(id: Int32, x: Float, y: Float)]) {
        guard let d = devices.first else { return }
        let b = UnsafeMutableRawPointer.allocate(byteCount: 96 * max(1, fingers.count), alignment: 8); defer { b.deallocate() }
        b.initializeMemory(as: UInt8.self, repeating: 0, count: 96 * max(1, fingers.count))
        for (i, f) in fingers.enumerated() { let p = b + i * 96; p.storeBytes(of: f.id, toByteOffset: 16, as: Int32.self); p.storeBytes(of: 4, toByteOffset: 20, as: Int32.self); p.storeBytes(of: f.x, toByteOffset: 32, as: Float.self); p.storeBytes(of: f.y, toByteOffset: 36, as: Float.self) }
        take(d, b, fingers.count)
    }
    #endif
}

/// Hält den Zeiger an, solange am Rand gewischt wird.
@MainActor
enum PointerHold {
    private static var spot: CGPoint?
    /// Ohne diese Erlaubnis gilt das Anhalten nur, solange MacKnife vorne ist.
    private static let allow: Void = {
        typealias Main = @convention(c) () -> Int32
        typealias Set = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let all = UnsafeMutableRawPointer(bitPattern: -2)
        guard let m = dlsym(all, "CGSMainConnectionID"), let s = dlsym(all, "CGSSetConnectionProperty") else { return }
        let id = unsafeBitCast(m, to: Main.self)()
        _ = unsafeBitCast(s, to: Set.self)(id, id, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }()
    static func hold(_ p: CGPoint) {
        _ = allow
        spot = p
        CGAssociateMouseAndMouseCursorPosition(0)
        CGWarpMouseCursorPosition(p)
    }
    /// Falls er sich doch bewegt hat.
    static func keep() {
        guard let spot, let now = CGEvent(source: nil)?.location, hypot(now.x - spot.x, now.y - spot.y) > 0.5 else { return }
        CGWarpMouseCursorPosition(spot)
    }
    static func release() {
        guard spot != nil else { return }
        keep(); spot = nil
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}
