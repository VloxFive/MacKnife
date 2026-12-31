import Foundation

/// Werte, die in der Menüleiste stehen können.
public enum Metric: String, CaseIterable, Codable, Sendable {
    case cpu, cpuTemperature, gpu, gpuTemperature, memory, battery, batteryTime, batteryTemperature
    case accessories, network, disk, diskActivity, devices, power, fan

    public var title: String {
        switch self {
        case .cpu: return "CPU"
        case .cpuTemperature: return L("CPU temperature", "CPU-Temperatur")
        case .gpu: return "GPU"
        case .gpuTemperature: return L("GPU temperature", "GPU-Temperatur")
        case .memory: return L("Memory", "Arbeitsspeicher")
        case .battery: return L("Battery", "Batterie")
        case .batteryTime: return L("Battery time remaining", "Batterie-Restzeit")
        case .batteryTemperature: return L("Battery temperature", "Batterie-Temperatur")
        case .accessories: return L("Accessory battery", "Batterie von Zubehör")
        case .network: return L("Network", "Netzwerk")
        case .disk: return L("Disk usage", "Speicherplatz")
        case .diskActivity: return L("Disk activity", "Festplatten-Aktivität")
        case .devices: return L("Connected devices", "Verbundene Geräte")
        case .power: return L("Power", "Stromverbrauch")
        case .fan: return L("Fan speed", "Lüfterdrehzahl")
        }
    }
    /// Kurz genug für die Menüleiste.
    public var short: String {
        switch self {
        case .cpu, .cpuTemperature: return "CPU"
        case .gpu, .gpuTemperature: return "GPU"
        case .memory: return "RAM"
        case .battery, .batteryTime, .batteryTemperature: return L("BAT", "AKKU")
        case .accessories: return L("ACC", "ZUB")
        case .network: return L("NET", "NETZ")
        case .disk: return "SSD"
        case .diskActivity: return "I/O"
        case .devices: return L("DEV", "GER")
        case .power: return L("PWR", "WATT")
        case .fan: return L("FAN", "LÜFT")
        }
    }
    public var symbol: String {
        switch self {
        case .cpu: return "cpu"
        case .cpuTemperature, .gpuTemperature, .batteryTemperature: return "thermometer.medium"
        case .gpu: return "display"
        case .memory: return "memorychip"
        case .battery: return "battery.75percent"
        case .batteryTime: return "clock"
        case .accessories: return "keyboard"
        case .network: return "network"
        case .disk: return "internaldrive"
        case .diskActivity: return "arrow.up.arrow.down"
        case .devices: return "cable.connector"
        case .power: return "powerplug"
        case .fan: return "fanblades"
        }
    }
    /// Nur Anteile von 0 bis 100 % lassen sich als Balken zeigen.
    public var hasBar: Bool { [.cpu, .gpu, .memory, .disk].contains(self) }
}

public struct MetricsConfig: Codable, Equatable, Sendable {
    public enum Style: String, Codable, Sendable { case values, bars }
    public enum Memory: String, Codable, CaseIterable, Sendable { case percent, used, available }
    public enum Disk: String, Codable, CaseIterable, Sendable { case percent, free }
    public enum Network: String, Codable, CaseIterable, Sendable { case both, down, up }

    public var shown: Set<Metric> = []
    public var style = Style.values
    public var normal = "#6CFA4B", medium = "#F9E24B", high = "#EB3323"
    public private(set) var mediumFrom = 65
    public private(set) var highFrom = 85
    public var compact = false
    public var hideIcon = false
    public var separate = false
    public var memory = Memory.percent
    public var disk = Disk.percent
    public var network = Network.both
    /// Optional, damit früher gespeicherte Einstellungen ohne diesen Wert lesbar bleiben.
    private var sizePercent: Int?
    /// Größe der Anzeige in Prozent. Wie viel davon Platz hat, entscheidet `fitting`.
    public var size: Int {
        get { sizePercent ?? 100 }
        set { sizePercent = min(Self.largest, max(100, newValue)) }
    }
    public static let largest = 160
    /// Höchste Größe, die in eine Menüleiste dieser Höhe passt, in Fünferschritten. Je ein Punkt Rand oben und unten.
    public static func fitting(barHeight: Double, imageHeight: Double) -> Int {
        min(largest, max(100, Int((barHeight - 2) / imageHeight * 20 + 0.0001) * 5))
    }
    public init() {}

    /// Immer in der Reihenfolge der Liste, nicht in der des Anklickens.
    public var ordered: [Metric] { Metric.allCases.filter(shown.contains) }

    /// Mittel bleibt immer unter hoch; der andere Wert weicht aus.
    public mutating func setMedium(_ value: Int) {
        mediumFrom = min(95, max(5, value))
        highFrom = max(highFrom, mediumFrom + 5)
    }
    public mutating func setHigh(_ value: Int) {
        highFrom = min(100, max(10, value))
        mediumFrom = min(mediumFrom, highFrom - 5)
    }
    /// `share`: 0 bis 1.
    public func color(_ share: Double) -> String {
        let percent = Int((share * 100).rounded())
        return percent >= highFrom ? high : percent >= mediumFrom ? medium : normal
    }

    public static func load(_ defaults: UserDefaults = .standard) -> MetricsConfig {
        defaults.data(forKey: "metrics").flatMap { try? JSONDecoder().decode(MetricsConfig.self, from: $0) } ?? MetricsConfig()
    }
    public func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: "metrics") }
    }
}

/// Ein Messstand. nil heißt immer: auf diesem Mac nicht lesbar oder noch nicht gemessen, nie geschätzt.
public struct Readings: Equatable, Sendable {
    public struct Battery: Equatable, Sendable {
        public var level: Double, plugged: Bool, charging: Bool
        /// Minuten bis leer oder voll; nil, solange macOS noch rechnet.
        public var minutes: Int?
        public init(level: Double, plugged: Bool, charging: Bool, minutes: Int?) {
            self.level = level; self.plugged = plugged; self.charging = charging; self.minutes = minutes
        }
    }
    public struct Accessory: Equatable, Sendable {
        public var name: String, level: Double
        public init(name: String, level: Double) { self.name = name; self.level = level }
    }
    public var cpu: Double?, gpu: Double?
    public var cpuTemperature: Double?, gpuTemperature: Double?, batteryTemperature: Double?
    public var memoryUsed: Double?, memoryTotal: Double?
    public var battery: Battery?
    public var accessories: [Accessory] = []
    public var down: Double?, up: Double?
    public var diskFree: Double?, diskTotal: Double?
    public var read: Double?, write: Double?
    public var devices: [String]?
    public var watts: Double?
    public var fans: [Double] = []
    public init() {}

    public var memory: Double? { Self.share(memoryUsed, memoryTotal) }
    public var disk: Double? { Self.share(zip2(diskTotal, diskFree).map { $0 - $1 }, diskTotal) }
    private static func share(_ part: Double?, _ whole: Double?) -> Double? {
        guard let part, let whole, whole > 0 else { return nil }
        return min(1, max(0, part / whole))
    }
    private func zip2(_ a: Double?, _ b: Double?) -> (Double, Double)? { a.flatMap { a in b.map { (a, $0) } } }

    /// Anteil für den Balken.
    public func share(_ metric: Metric) -> Double? {
        switch metric {
        case .cpu: return cpu
        case .gpu: return gpu
        case .memory: return memory
        case .disk: return disk
        default: return nil
        }
    }

    public static let missing = "–"

    /// Text für die Menüleiste, je Zeile ein Eintrag.
    public func text(_ metric: Metric, _ config: MetricsConfig = MetricsConfig()) -> [String] {
        let none = Self.missing
        switch metric {
        case .cpu: return [cpu.map(Show.percent) ?? none]
        case .gpu: return [gpu.map(Show.percent) ?? none]
        case .cpuTemperature: return [cpuTemperature.map(Show.degrees) ?? none]
        case .gpuTemperature: return [gpuTemperature.map(Show.degrees) ?? none]
        case .batteryTemperature: return [batteryTemperature.map(Show.degrees) ?? none]
        case .memory:
            switch config.memory {
            case .percent: return [memory.map(Show.percent) ?? none]
            case .used: return [memoryUsed.map(Show.memory) ?? none]
            case .available: return [zip2(memoryTotal, memoryUsed).map { Show.memory($0 - $1) } ?? none]
            }
        case .disk:
            return [config.disk == .free ? diskFree.map(Show.size) ?? none : disk.map(Show.percent) ?? none]
        case .battery: return [battery.map { Show.percent($0.level) } ?? none]
        case .batteryTime:
            // Am Netz ohne Laden gibt es keine Restzeit.
            guard let battery, !battery.plugged || battery.charging else { return [none] }
            return [battery.minutes.map(Show.minutes) ?? "…"]
        // Das Gerät, das zuerst leer ist.
        case .accessories: return [accessories.map(\.level).min().map(Show.percent) ?? none]
        case .network:
            let d = "↓ " + (down.map(Show.rate) ?? none), u = "↑ " + (up.map(Show.rate) ?? none)
            return config.network == .both ? [u, d] : config.network == .down ? [d] : [u]
        case .diskActivity: return [L("R ", "L ") + (read.map(Show.rate) ?? none), L("W ", "S ") + (write.map(Show.rate) ?? none)]
        case .devices: return [devices.map { "\($0.count)" } ?? none]
        case .power: return [watts.map(Show.watts) ?? none]
        case .fan: return [fans.max().map(Show.rpm) ?? none]
        }
    }

    /// Breitester üblicher Text: So springt die Menüleiste nicht bei jedem neuen Wert.
    public static func widest(_ metric: Metric, _ config: MetricsConfig = MetricsConfig()) -> String {
        switch metric {
        case .cpu, .gpu, .battery, .accessories: return "100%"
        case .cpuTemperature, .gpuTemperature, .batteryTemperature: return "100°"
        case .memory: return config.memory == .percent ? "100%" : "88.8 GB"
        case .disk: return config.disk == .percent ? "100%" : "888 GB"
        case .batteryTime: return "88:88"
        case .network, .diskActivity: return "W 888 MB/s"
        case .devices: return "88"
        case .power: return "88.8 W"
        case .fan: return "8888"
        }
    }
}

/// Zahlen in der Schreibweise der gewählten Sprache.
public enum Show {
    static var locale: Locale { Locale(identifier: L("en_US", "de_DE")) }
    public static func number(_ value: Double, _ digits: Int) -> String { String(format: "%.\(digits)f", locale: locale, value) }

    public static func percent(_ share: Double) -> String { "\(Int((min(1, max(0, share)) * 100).rounded()))%" }
    public static func degrees(_ celsius: Double) -> String { "\(Int(celsius.rounded()))°" }
    public static func watts(_ watts: Double) -> String { number(watts, 1) + " W" }
    public static func rpm(_ rpm: Double) -> String { "\(Int(rpm.rounded()))" }
    public static func minutes(_ minutes: Int) -> String { "\(minutes / 60):" + String(format: "%02d", minutes % 60) }
    /// Arbeitsspeicher zählt macOS in 1024er-Schritten, Festplatten in 1000ern.
    public static func memory(_ bytes: Double) -> String { number(bytes / 1_073_741_824, 1) + " GB" }
    public static func size(_ bytes: Double) -> String {
        bytes >= 1e12 ? number(bytes / 1e12, 2) + " TB" : number(bytes / 1e9, 0) + " GB"
    }
    public static func rate(_ bytes: Double) -> String {
        if bytes < 999.5e3 { return number(max(0, bytes) / 1e3, 0) + " KB/s" }
        let mega = bytes / 1e6
        return mega < 999.5 ? number(mega, mega < 9.95 ? 1 : 0) + " MB/s" : number(mega / 1e3, 1) + " GB/s"
    }
}

/// Macht aus fortlaufenden Zählern Werte pro Sekunde.
public struct RateMeter: Sendable {
    private var last: (value: UInt64, at: Double)?
    public init() {}
    /// nil bei der ersten Messung und wenn der Zähler zurückgesetzt wurde.
    public mutating func feed(_ value: UInt64, at time: Double) -> Double? {
        defer { last = (value, time) }
        guard let last, time > last.at, value >= last.value else { return nil }
        return Double(value - last.value) / (time - last.at)
    }
}

/// CPU-Auslastung aus den Zählern von macOS.
public struct LoadMeter: Sendable {
    private var last: (busy: UInt64, idle: UInt64)?
    public init() {}
    public mutating func feed(busy: UInt64, idle: UInt64) -> Double? {
        defer { last = (busy, idle) }
        guard let last, busy >= last.busy, idle >= last.idle else { return nil }
        let used = busy - last.busy, all = used + idle - last.idle
        return all == 0 ? nil : Double(used) / Double(all)
    }
}

public struct SpeedResult: Equatable, Sendable {
    /// Megabit pro Sekunde, wie in Internetverträgen.
    public var down: Double, up: Double
    /// Millisekunden im Leerlauf.
    public var ping: Double?
    public var bytes: Double

    /// Ausgabe von `networkQuality -c`.
    public init?(json: Data) {
        guard let o = try? JSONSerialization.jsonObject(with: json) as? JSON,
              let down = o["dl_throughput"] as? Double, let up = o["ul_throughput"] as? Double, down > 0 || up > 0 else { return nil }
        self.down = down / 1e6
        self.up = up / 1e6
        ping = o["base_rtt"] as? Double
        bytes = (o["dl_bytes_transferred"] as? Double ?? 0) + (o["ul_bytes_transferred"] as? Double ?? 0)
    }
}

/// Ausgabe von `pmset -g accps`: je Zeile „ -Name (id=…)	84%; discharging present: true“.
public enum AccessoryList {
    public static func parse(_ text: String) -> [Readings.Accessory] {
        text.split(separator: "\n").compactMap { line in
            let s = String(line)
            guard let m = s.firstMatch(of: #/^\s*-(.+?) \(id=-?\d+\)\s+(\d{1,3})%/#), !m.1.hasPrefix("InternalBattery"), let level = Double(m.2) else { return nil }
            return .init(name: String(m.1), level: level / 100)
        }
    }
}
