import Foundation
import Testing
@testable import SidelightCore

@Test func ampelUndGrenzen() {
    var c = MetricsConfig()
    #expect(c.color(0.64) == c.normal && c.color(0.65) == c.medium && c.color(0.849) == c.high && c.color(0.84) == c.medium)
    c.setMedium(90)
    #expect(c.mediumFrom == 90 && c.highFrom == 95)
    c.setHigh(20)
    #expect(c.mediumFrom == 15 && c.highFrom == 20)
    c.setMedium(500); #expect(c.mediumFrom < c.highFrom && c.highFrom <= 100)
    c.setHigh(-3); #expect(c.mediumFrom < c.highFrom && c.mediumFrom > 0)
}
@Test func einstellungenBleiben() {
    let d = UserDefaults(suiteName: "test.metrics")!
    d.removePersistentDomain(forName: "test.metrics")
    #expect(MetricsConfig.load(d) == MetricsConfig())
    var c = MetricsConfig(); c.shown = [.fan, .cpu]; c.style = .bars; c.setHigh(70)
    c.save(d)
    #expect(MetricsConfig.load(d) == c && c.ordered == [.cpu, .fan])
    d.removePersistentDomain(forName: "test.metrics")
}
@Test func nurAnteileHabenBalken() {
    #expect(Metric.allCases.filter(\.hasBar) == [.cpu, .gpu, .memory, .disk])
}
@Test func ohneMesswertStehtEinStrich() {
    for m in Metric.allCases { for line in Readings().text(m) { #expect(line.hasSuffix("–"), "\(m)") } }
}
@Test func werteAlsText() {
    AppLanguage.$override.withValue(.de) {
        var r = Readings()
        r.cpu = 0.424; r.memoryUsed = 12 * 1_073_741_824; r.memoryTotal = 24 * 1_073_741_824
        r.diskTotal = 1e12; r.diskFree = 0.25e12; r.fans = [0]; r.watts = 7.16; r.down = 1_540_000; r.up = 2_000
        r.accessories = [.init(name: "A", level: 0.84), .init(name: "B", level: 0.46)]
        #expect(r.text(.cpu) == ["42%"] && r.text(.memory) == ["50%"] && r.text(.disk) == ["75%"])
        // Ein stehender Lüfter ist ein echter Wert.
        #expect(r.text(.fan) == ["0"] && r.text(.power) == ["7,2 W"])
        #expect(r.text(.network) == ["↑ 2 KB/s", "↓ 1,5 MB/s"] && r.text(.accessories) == ["46%"])
        var c = MetricsConfig(); c.memory = .available; c.disk = .free; c.network = .down
        #expect(r.text(.memory, c) == ["12,0 GB"] && r.text(.disk, c) == ["250 GB"] && r.text(.network, c) == ["↓ 1,5 MB/s"])
        r.battery = .init(level: 0.36, plugged: false, charging: false, minutes: 198)
        #expect(r.text(.batteryTime) == ["3:18"])
        r.battery?.minutes = nil; #expect(r.text(.batteryTime) == ["…"])
        r.battery?.plugged = true; #expect(r.text(.batteryTime) == ["–"])
    }
}
@Test func ratenAnDenGrenzen() {
    #expect(Show.rate(999_400) == "999 KB/s" && Show.rate(999_600) == "1.0 MB/s" && Show.rate(9_960_000) == "10 MB/s" && Show.rate(1.2e9) == "1.2 GB/s")
}
@Test func zaehler() {
    var rate = RateMeter()
    #expect(rate.feed(100, at: 1) == nil && rate.feed(300, at: 3) == 100)
    // Zähler zurückgesetzt, z. B. Netzwerk neu verbunden.
    #expect(rate.feed(50, at: 4) == nil && rate.feed(60, at: 5) == 10)
    var load = LoadMeter()
    #expect(load.feed(busy: 10, idle: 90) == nil && load.feed(busy: 35, idle: 165) == 0.25 && load.feed(busy: 35, idle: 165) == nil)
}
@Test func speedtestLesen() {
    let ok = Data(#"{"base_rtt":69.16,"dl_throughput":133484424,"ul_throughput":20000000,"dl_bytes_transferred":700,"ul_bytes_transferred":300}"#.utf8)
    let r = SpeedResult(json: ok)
    #expect(r.map { Int($0.down) } == 133 && r?.up == 20 && r?.bytes == 1000 && r?.ping == 69.16)
    #expect(SpeedResult(json: Data("{}".utf8)) == nil && SpeedResult(json: Data(#"{"dl_throughput":0,"ul_throughput":0}"#.utf8)) == nil && SpeedResult(json: Data()) == nil)
}
@Test func zubehoerLesen() {
    let text = "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=36372579)\t36%; discharging; 3:16 remaining present: true\n -Magic Trackpad (id=-178)\t84%; discharging present: true\n -Kopfhörer (2) (id=5)\t46%; discharging present: true\n"
    #expect(AccessoryList.parse(text) == [.init(name: "Magic Trackpad", level: 0.84), .init(name: "Kopfhörer (2)", level: 0.46)])
}

@Test func groesseDerAnzeige() throws {
    #expect(MetricsConfig.fitting(barHeight: 38, imageHeight: 22) == 160 && MetricsConfig.fitting(barHeight: 24, imageHeight: 22) == 100 && MetricsConfig.fitting(barHeight: 30, imageHeight: 22) == 125)
    var c = MetricsConfig()
    #expect(c.size == 100)
    // Früher gespeicherte Einstellungen kennen die Größe noch nicht.
    let old = try JSONEncoder().encode(c)
    #expect(!String(decoding: old, as: UTF8.self).contains("sizePercent"))
    #expect(try JSONDecoder().decode(MetricsConfig.self, from: old) == c)
    c.size = 500; #expect(c.size == MetricsConfig.largest)
    c.size = 10; #expect(c.size == 100)
}
