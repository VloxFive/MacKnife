import Foundation
import IOKit
import IOKit.ps
import SidelightCore

/// Liest Temperaturen, Lüfter und Leistung aus dem SMC. Die Namen der Fühler sind nicht dokumentiert:
/// Auf einem M5 steigen unter CPU-Last die mit „Tp“ und unter GPU-Last die mit „Tg“ am stärksten.
private final class SMC {
    private typealias Bytes = (UInt64, UInt64, UInt64, UInt64)
    /// Aufbau wie im Treiber, 80 Bytes.
    private struct Packet {
        var key: UInt32 = 0
        var version: (UInt8, UInt8, UInt8, UInt8, UInt16) = (0, 0, 0, 0, 0)
        var limits: (UInt16, UInt16, UInt32, UInt32, UInt32) = (0, 0, 0, 0, 0)
        var size: UInt32 = 0, type: UInt32 = 0, attributes: UInt8 = 0
        var padding: (UInt8, UInt8, UInt8) = (0, 0, 0)
        var result: UInt8 = 0, status: UInt8 = 0, command: UInt8 = 0
        var index: UInt32 = 0
        var bytes: (UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32) = (0, 0, 0, 0, 0, 0, 0, 0)
    }
    private var connection: io_connect_t = 0
    private(set) var cpu: [UInt32] = [], gpu: [UInt32] = [], battery: [UInt32] = [], fans: [UInt32] = []
    private var sizes: [UInt32: UInt32] = [:]

    init?() {
        guard MemoryLayout<Packet>.stride == 80 else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else { return nil }
        // Einmal alle Namen durchgehen (einige Tausend, wenige Millisekunden), danach nur noch die nötigen lesen.
        guard let count = raw(Self.code("#KEY"))?.reduce(0, { $0 << 8 | Int($1) }) else { return }
        for i in 0..<min(count, 10_000) {
            var ask = Packet(); ask.command = 8; ask.index = UInt32(i)
            guard let key = call(ask)?.key else { continue }
            switch Self.name(key).prefix(2) {
            case "Tp": cpu.append(key)
            case "Tg": gpu.append(key)
            case "TB" where Self.name(key).hasSuffix("T"): battery.append(key)
            default: break
            }
        }
        let number = raw(Self.code("FNum"))?.first ?? 0
        fans = (0..<min(number, 10)).map { Self.code("F\($0)Ac") }
    }
    deinit { if connection != 0 { IOServiceClose(connection) } }

    private static func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    private static func name(_ key: UInt32) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: key >> $0) }, as: UTF8.self)
    }
    private func call(_ packet: Packet) -> Packet? {
        var input = packet, output = Packet(), size = MemoryLayout<Packet>.stride
        guard IOConnectCallStructMethod(connection, 2, &input, size, &output, &size) == kIOReturnSuccess, output.result == 0 else { return nil }
        return output
    }
    private func raw(_ key: UInt32) -> [UInt8]? {
        var packet = Packet(); packet.key = key
        if sizes[key] == nil {
            packet.command = 9
            guard let info = call(packet) else { return nil }
            sizes[key] = info.size
        }
        packet.size = sizes[key]!
        packet.command = 5
        guard packet.size <= 32, let answer = call(packet) else { return nil }
        return withUnsafeBytes(of: answer.bytes) { Array($0.prefix(Int(packet.size))) }
    }
    func float(_ key: UInt32) -> Double? {
        guard let b = raw(key), b.count == 4 else { return nil }
        let value = Double(b.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
        return value.isFinite ? value : nil
    }
    func float(_ name: String) -> Double? { float(Self.code(name)) }
    /// Nicht belegte Fühler melden 0 oder Unsinn.
    func average(_ keys: [UInt32]) -> Double? {
        let values = keys.compactMap(float).filter { (5...130).contains($0) }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

/// Misst nur, was gerade gezeigt wird. Läuft komplett auf einer eigenen Warteschlange.
final class Sensors: @unchecked Sendable {
    private let queue = DispatchQueue(label: AppHome.id + ".sensors", qos: .utility)
    private lazy var smc = SMC()
    private var cpu = LoadMeter()
    private var down = RateMeter(), up = RateMeter(), read = RateMeter(), write = RateMeter()
    /// Ändert sich langsam oder ist teuer: seltener lesen.
    private var slow: [Metric: (at: Double, apply: (inout Readings) -> Void)] = [:]

    func measure(_ wanted: Set<Metric>, done: @escaping @MainActor (Readings) -> Void) {
        queue.async {
            let result = self.sample(wanted)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(result) } }
        }
    }

    private func sample(_ wanted: Set<Metric>) -> Readings {
        var r = Readings()
        let now = ProcessInfo.processInfo.systemUptime
        func every(_ seconds: Double, _ metric: Metric, _ get: () -> (inout Readings) -> Void) {
            guard wanted.contains(metric) else { return }
            if slow[metric].map({ now - $0.at >= seconds }) ?? true { slow[metric] = (now, get()) }
            slow[metric]?.apply(&r)
        }
        if wanted.contains(.cpu), let t = Self.cpuTicks() { r.cpu = cpu.feed(busy: t.busy, idle: t.idle) }
        if wanted.contains(.gpu) { r.gpu = Self.gpu() }
        if wanted.contains(.memory) {
            r.memoryTotal = Double(ProcessInfo.processInfo.physicalMemory)
            r.memoryUsed = Self.memoryUsed()
        }
        if wanted.contains(.cpuTemperature) { r.cpuTemperature = smc.flatMap { $0.average($0.cpu) } }
        if wanted.contains(.gpuTemperature) { r.gpuTemperature = smc.flatMap { $0.average($0.gpu) } }
        if wanted.contains(.fan), let smc { r.fans = smc.fans.compactMap(smc.float) }
        if wanted.contains(.power) { r.watts = smc?.float("PSTR").flatMap { $0 > 0 ? $0 : nil } }
        if wanted.contains(.network), let n = Self.network() {
            r.down = down.feed(n.down, at: now); r.up = up.feed(n.up, at: now)
        }
        if wanted.contains(.diskActivity), let d = Self.diskBytes() {
            r.read = read.feed(d.read, at: now); r.write = write.feed(d.write, at: now)
        }
        if !wanted.isDisjoint(with: [.battery, .batteryTime]) { r.battery = Self.battery() }
        every(20, .batteryTemperature) { let t = smc.flatMap { $0.average($0.battery) }; return { $0.batteryTemperature = t } }
        every(30, .accessories) { let a = Self.accessories(); return { $0.accessories = a } }
        every(60, .disk) {
            let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
            return { $0.diskTotal = v?.volumeTotalCapacity.map(Double.init); $0.diskFree = v?.volumeAvailableCapacityForImportantUsage.map(Double.init) }
        }
        every(30, .devices) { let d = Self.devices(); return { $0.devices = d } }
        return r
    }

    // MARK: - Einzelne Quellen

    private static func cpuTicks() -> (busy: UInt64, idle: UInt64)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard ok == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks
        return (UInt64(t.0) + UInt64(t.1) + UInt64(t.3), UInt64(t.2))
    }
    private static let host = mach_host_self()

    /// Wie „Verwendeter Speicher“ in der Aktivitätsanzeige: Apps + reserviert + komprimiert, ohne Dateicache.
    private static func memoryUsed() -> Double? {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard ok == KERN_SUCCESS else { return nil }
        let pages = Double(info.internal_page_count) - Double(info.purgeable_count) + Double(info.wire_count) + Double(info.compressor_page_count)
        return pages * Double(sysconf(_SC_PAGESIZE))
    }

    private static func services(_ name: String, _ body: (io_registry_entry_t) -> Void) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let entry = IOIteratorNext(iterator), entry != 0 { body(entry); IOObjectRelease(entry) }
    }
    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func gpu() -> Double? {
        var best: Double?
        services("IOAccelerator") {
            if let use = (property($0, "PerformanceStatistics") as? [String: Any])?["Device Utilization %"] as? Int { best = max(best ?? 0, Double(use) / 100) }
        }
        return best
    }

    /// Nur echte Anschlüsse (WLAN, Kabel). Der Verkehr eines VPN läuft ohnehin über sie und zählte sonst doppelt.
    private static func network() -> (down: UInt64, up: UInt64)? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0], size = 0
        guard sysctl(&mib, 6, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        size += 4096
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 6, &buffer, &size, nil, 0) == 0 else { return nil }
        var down: UInt64 = 0, up: UInt64 = 0
        buffer.withUnsafeBytes { raw in
            var at = 0
            while at + MemoryLayout<if_msghdr>.size <= size {
                let header = raw.loadUnaligned(fromByteOffset: at, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, at + MemoryLayout<if_msghdr2>.size <= size {
                    let info = raw.loadUnaligned(fromByteOffset: at, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(info.ifm_index), &name) != nil, String(cString: name).hasPrefix("en") {
                        down += info.ifm_data.ifi_ibytes
                        up += info.ifm_data.ifi_obytes
                    }
                }
                at += Int(header.ifm_msglen)
            }
        }
        return (down, up)
    }

    private static func diskBytes() -> (read: UInt64, write: UInt64)? {
        var read: UInt64 = 0, write: UInt64 = 0, found = false
        services("IOBlockStorageDriver") { entry in
            // Geöffnete DMG-Dateien liegen auf einer echten Platte und zählten sonst doppelt.
            let place = IORegistryEntrySearchCFProperty(entry, kIOServicePlane, "Protocol Characteristics" as CFString, kCFAllocatorDefault,
                                                        IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as? [String: Any]
            guard place?["Physical Interconnect"] as? String != "Virtual Interface", let s = property(entry, "Statistics") as? [String: Any] else { return }
            found = true
            read += (s["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            write += (s["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
        return found ? (read, write) : nil
    }

    private static func battery() -> Readings.Battery? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = d[kIOPSCurrentCapacityKey] as? Int, let full = d[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            let charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let minutes = d[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int ?? -1
            return .init(level: Double(now) / Double(full), plugged: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                         charging: charging, minutes: minutes > 0 ? minutes : nil)
        }
        return nil
    }

    /// Tastatur, Trackpad, Kopfhörer usw., wie im Batterie-Widget. `pmset` liest sie ohne Bluetooth-Berechtigung.
    private static func accessories() -> [Readings.Accessory] {
        guard let text = output("/usr/bin/pmset", ["-g", "accps"]) else { return [] }
        return AccessoryList.parse(String(decoding: text, as: UTF8.self))
    }

    /// USB-Geräte und verbundene Bluetooth-Geräte, ohne Hubs.
    private static func devices() -> [String]? {
        var names: [String] = []
        services("IOUSBHostDevice") {
            // Klasse 9: Hub.
            guard property($0, "bDeviceClass") as? Int != 9 else { return }
            names.append((property($0, "USB Product Name") as? String) ?? "USB")
        }
        guard let data = output("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"]),
              let root = try? JSONSerialization.jsonObject(with: data) as? JSON else { return names.isEmpty ? nil : names }
        for controller in root["SPBluetoothDataType"] as? [JSON] ?? [] {
            for device in controller["device_connected"] as? [JSON] ?? [] { names += device.keys }
        }
        return names
    }

    private static func output(_ path: String, _ arguments: [String]) -> Data? {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? data : nil
    }
}

/// Internet-Speedtest mit dem in macOS eingebauten `networkQuality` (misst gegen Server von Apple). Läuft nur auf Knopfdruck.
@MainActor
final class SpeedTest: ObservableObject {
    enum State: Equatable { case idle, running, done(SpeedResult), failed }
    @Published private(set) var state = State.idle
    private var process: Process?
    static let seconds = 12

    func start() {
        guard process == nil else { return }
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/networkQuality")
        p.arguments = ["-c", "-M", "\(Self.seconds)"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { state = .failed; return }
        process = p
        state = .running
        Task {
            let data = await Task.detached { pipe.fileHandleForReading.readDataToEndOfFile() }.value
            // Abgebrochen oder schon ein neuer Test.
            guard process === p else { return }
            process = nil
            state = SpeedResult(json: data).map(State.done) ?? .failed
        }
    }
    func cancel() {
        guard let p = process else { return }
        process = nil
        p.terminate()
        state = .idle
    }
}
