import Foundation
import Testing
@testable import SidelightCore

private func defaults() -> UserDefaults { UserDefaults(suiteName: "macknife-test-\(UUID().uuidString)")! }

@Test func bausteineBleibenNachUpdateErhalten() {
    let d = defaults()
    // Gespeichert von einer Version ohne „ai“, mit einem Baustein, den es nicht mehr gibt.
    d.set(Data(#"{"order":["speed","stats","alt","clipboard"],"hidden":["speed"]}"#.utf8), forKey: "menu")
    var list = ModuleList.load("menu", MenuModule.self, hidden: \.hiddenByDefault, d)
    #expect(Set(list.all(MenuModule.self)) == Set(MenuModule.allCases))
    #expect(!list.isVisible(MenuModule.speed) && list.isVisible(MenuModule.ai) && !list.isVisible(MenuModule.timers))
    #expect(list.all(MenuModule.self).first == .speed)
    list.move(MenuModule.self, from: [0], to: 2)
    list.show(MenuModule.ai, false)
    list.save("menu", MenuModule.self, d)
    let again = ModuleList.load("menu", MenuModule.self, hidden: \.hiddenByDefault, d)
    #expect(again.all(MenuModule.self) == list.all(MenuModule.self))
    #expect(!again.isVisible(MenuModule.ai) && again.order.contains("alt"))
}

@Test func bausteineVerschieben() {
    var list = ModuleList(MenuModule.self, hidden: { _ in false })
    let start = list.all(MenuModule.self)
    list.move(MenuModule.self, from: [0], to: start.count)
    #expect(list.all(MenuModule.self) == Array(start.dropFirst()) + [start[0]])
    list.move(MenuModule.self, from: [start.count - 1], to: 0)
    #expect(list.all(MenuModule.self) == start)
}

@Test func wachbleibenHoertRechtzeitigAuf() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    func stop(_ end: Date?, _ lid: Bool, _ battery: Double?, _ plugged: Bool, _ heat: ProcessInfo.ThermalState) -> KeepAwakePlan.Stop? {
        KeepAwakePlan.stop(now: now, end: end, lidClosed: lid, battery: battery, plugged: plugged, heat: heat)
    }
    #expect(stop(nil, true, 0.5, false, .nominal) == nil)
    #expect(stop(now, false, 1, true, .nominal) == .time)
    #expect(stop(nil, false, 0.1, false, .nominal) == .battery)
    #expect(stop(nil, false, 0.05, true, .nominal) == nil)
    #expect(stop(nil, true, nil, true, .serious) == .heat)
    #expect(stop(nil, false, nil, true, .serious) == nil)
    #expect(AwakeDuration.choices.map(\.title) == ["15m", "30m", "1h", "2h", "4h", "8h", "∞"])
    #expect(KeepAwakePlan.left(3900) == "1:05 h" && KeepAwakePlan.left(270) == "4:30")
}

@Test func bisUhrzeitMeintDieNaechste() {
    var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Vienna")!
    let now = c.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 22))!
    #expect(KeepAwakePlan.next(hour: 23, minute: 30, after: now, calendar: c).timeIntervalSince(now) == 5400)
    #expect(KeepAwakePlan.next(hour: 8, minute: 0, after: now, calendar: c).timeIntervalSince(now) == 36_000)
}

@Test func kopierverlaufRegeln() {
    let t = Date(timeIntervalSince1970: 1_000_000)
    var h = ClipHistory(limit: 2, days: 1)
    h.add(Clip(date: t, kind: .text, text: "a"))
    h.pin(h.clips[0].id)
    h.add(Clip(date: t, kind: .text, text: "b"))
    h.add(Clip(date: t, kind: .text, text: "c"))
    h.add(Clip(date: t, kind: .text, text: "b"))
    #expect(h.clips.map(\.text) == ["b", "c", "a"])
    h.add(Clip(date: t + 90_000, kind: .text, text: "d"))
    #expect(h.clips.map(\.text) == ["d", "a"])
    #expect(h.search("").map(\.text) == ["a", "d"])
    h.clear(keepPinned: true)
    #expect(h.clips.map(\.text) == ["a"])
}

@Test func passwoerterKommenNichtInDenVerlauf() {
    #expect(ClipHistory.isSecret(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"], app: "com.example"))
    #expect(ClipHistory.isSecret(types: ["public.utf8-plain-text"], app: "com.apple.Passwords"))
    #expect(!ClipHistory.isSecret(types: ["public.utf8-plain-text"], app: "com.apple.Safari"))
}

@Test func freigabeVonClaude() throws {
    let event: JSON = ["session_id": "s", "cwd": "/a/projekt", "hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": ["command": "rm -rf x", "description": "harmlos"]]
    let r = try #require(AgentRequest(service: .claude, event))
    // Gezeigt wird der Befehl, nicht die Beschreibung der KI.
    #expect(r.kind == .permission(tool: "Bash", detail: "rm -rf x") && r.project == "projekt")
    let out = try #require((r.allow()["hookSpecificOutput"] as? JSON)?["decision"] as? JSON)
    #expect(out["behavior"] as? String == "allow" && out["updatedInput"] == nil)
    #expect(((r.deny()["hookSpecificOutput"] as? JSON)?["decision"] as? JSON)?["behavior"] as? String == "deny")
    #expect(AgentRequest(service: .claude, ["hook_event_name": "Stop"]) == nil)
}

@Test func fragenVonClaudeBeantworten() throws {
    let q: JSON = ["question": "Welche Farbe?", "header": "Farbe", "multiSelect": true, "options": [["label": "Rot", "description": "x"], ["label": "Blau", "description": "y"]]]
    let r = try #require(AgentRequest(service: .claude, ["hook_event_name": "PermissionRequest", "tool_name": "AskUserQuestion", "tool_input": ["questions": [q]]]))
    #expect(r.reply([:]) == nil)
    let d = try #require((r.reply(["Welche Farbe?": ["Rot", "Blau"]])?["hookSpecificOutput"] as? JSON)?["decision"] as? JSON)
    let input = try #require(d["updatedInput"] as? JSON)
    #expect((input["answers"] as? [String: String]) == ["Welche Farbe?": "Rot, Blau"] && (input["questions"] as? [JSON])?.count == 1)
}

@Test func hookReichtKeineTexteWeiter() {
    let slim = AgentEvent.slim(["hook_event_name": "UserPromptSubmit", "prompt": "geheim", "session_id": "s", "cwd": "/a/b", "transcript_path": "/x"])
    #expect(slim["prompt"] == nil && slim["transcript_path"] == nil)
    #expect(AgentEvent(slim) == .working(session: "s", project: "b"))
}

@Test func hooksEintragenUndAustragen() throws {
    let other: JSON = ["hooks": [["type": "command", "command": "fremd"]]]
    let before: JSON = ["model": "x", "hooks": ["PermissionRequest": [other], "PreToolUse": [other]]]
    let once = HookSetup.install(.claude, binary: "/Mein Ordner/it's/Sidelight", into: before)
    let twice = HookSetup.install(.claude, binary: "/Mein Ordner/it's/Sidelight", into: once)
    #expect(HookSetup.isInstalled(twice) && !HookSetup.isInstalled(before))
    #expect(((twice["hooks"] as? JSON)?["PermissionRequest"] as? [JSON])?.count == 2)
    #expect(NSDictionary(dictionary: HookSetup.remove(from: twice)) == NSDictionary(dictionary: before))
    #expect(HookSetup.remove(from: HookSetup.install(.codex, binary: "/x", into: [:])).isEmpty)
}

@Test func limitsLesen() {
    let text = "You are currently using your subscription\n\nCurrent session: 49% used · 4h 42m of 5h · resets Jan 1 at 4:20am (Europe/Vienna)\nCurrent week (all models): 35% used · day 3 of 7 · resets Jan 5 at 7am (Europe/Vienna)\n\n  93%  Start fresh"
    let limits = UsageParser.claude(text)
    #expect(limits.map(\.used) == [0.49, 0.35])
    // 1. Januar 2027, 0 Uhr UTC, also 1 Uhr in Wien.
    let now = Date(timeIntervalSince1970: 1_798_761_600)
    #expect(UsageParser.date("Jan 1 at 4:20am", zone: "Europe/Vienna", now: now) == now.addingTimeInterval(3 * 3600 + 20 * 60))
    #expect(UsageParser.date("Jan 5 at 7am", zone: "Europe/Vienna", now: now) == now.addingTimeInterval(4 * 86400 + 6 * 3600))
    #expect(UsageParser.date("4:20am", zone: "Europe/Vienna", now: now) == now.addingTimeInterval(3 * 3600 + 20 * 60))
    #expect(limits.allSatisfy { $0.reset != nil && !$0.reset!.contains(" at ") || AppLanguage.current == .en })
    #expect(UsageParser.claude("Current session: 1% used · resets soon").first?.reset == "soon")
    #expect(UsageParser.claude("Not logged in").isEmpty)
    let codex = UsageParser.codex(["rateLimits": ["primary": ["usedPercent": 25, "windowDurationMins": 300, "resetsAt": 1_800_000_000], "secondary": NSNull()]])
    #expect(codex.count == 1 && codex[0].used == 0.25)
    let h = ["anthropic-ratelimit-requests-limit": "50", "anthropic-ratelimit-requests-remaining": "40"]
    #expect(UsageParser.headers { h[$0] }.map { Int(($0.used * 100).rounded()) } == [20])
}

@Test func konverterTabelle() {
    #expect(ConvertPlan.targets("MKV").first?.engine == .ffmpeg && ConvertPlan.targets("mov").first == ConvertTarget("mp4", .video))
    #expect(!ConvertPlan.targets("jpeg").contains { $0.ext == "jpg" })
    #expect(ConvertPlan.targets("unbekannt").isEmpty)
    #expect(ConvertPlan.common(["png", "mp3"]).isEmpty && ConvertPlan.common(["png", "heic"]).contains { $0.ext == "pdf" })
    // Jede Eingabe hat mindestens ein Ziel.
    for ext in ConvertPlan.inputs { #expect(!ConvertPlan.targets(ext).isEmpty, "\(ext)") }
}

@Test func konverterUeberschreibtNichts() {
    let folder = URL(fileURLWithPath: "/x")
    #expect(ConvertPlan.freeName("Bild", "png", in: folder) { ["Bild.png", "Bild 2.png"].contains($0.lastPathComponent) }.lastPathComponent == "Bild 3.png")
    #expect(ConvertPlan.ffmpeg("/a", "/b.mp4", ext: "mp4", hasVideo: true).contains("-n"))
    #expect(ConvertPlan.seconds(progress: "out_time_us=1500000") == 1.5)
    #expect(ConvertPlan.duration("  Duration: 00:01:02.50, start") == 62.5)
}

@Test func tabellenLesenUndSchreiben() {
    let text = "Name;Nr\r\n\"Müller; Anna\";007\r\n\"sagt \"\"hi\"\"\";\"a\nb\"\r\n"
    #expect(Tables.separator(text) == ";")
    let rows = Tables.parse(text, separator: ";")
    #expect(rows == [["Name", "Nr"], ["Müller; Anna", "007"], ["sagt \"hi\"", "a\nb"]])
    #expect(Tables.parse(Tables.write(rows, separator: ","), separator: ",") == rows)
    #expect(Tables.json(rows).contains("\"Nr\": \"007\""))
    #expect(Tables.html([["<b>"]], title: "&").contains("&lt;b&gt;"))
    // Einmal nach Excel und zurück, auch mit führenden Nullen.
    let sheet = Tables.xlsx(rows).first { $0.path.hasSuffix("sheet1.xml") }!
    #expect(Tables.readXLSX(sheet: Data(sheet.text.utf8), strings: nil) == rows)
}

@Test func datenUndUntertitel() {
    #expect(Tables.yaml(["a": [1, true], "b": NSNull()] as [String: Any]) == "\"a\":\n  - 1\n  - true\n\"b\": null\n")
    #expect(Tables.rows([["x": 1], ["y": "z"]]) == [["x", "y"], ["1", ""], ["", "z"]])
    #expect(Tables.rows(["x": 1]) == nil)
    let srt = "1\n00:00:01,500 --> 00:00:02,000\nHallo\n"
    let vtt = Tables.vtt(fromSRT: srt)
    #expect(vtt.hasPrefix("WEBVTT") && vtt.contains("00:00:01.500 --> 00:00:02.000"))
    #expect(Tables.srt(fromVTT: vtt) == srt)
    #expect(Tables.srt(fromVTT: "WEBVTT\n\n01:02.003 --> 01:03.000 align:start\n<i>A</i>\n") == "1\n00:01:02,003 --> 00:01:03,000\nA\n")
}

@Test func notchRowsPairSmallModules() {
    let small: Set<String> = ["b", "c", "d", "f"]
    #expect(NotchPlan.rows(["a", "b", "c", "d", "e", "f"], small: small.contains) == [["a"], ["b", "c"], ["d"], ["e"], ["f"]])
    #expect(NotchPlan.rows([String](), small: small.contains).isEmpty)
}
@Test func notchWidthRespectsTheLimit() {
    #expect(NotchPlan.width([220, 340], limit: 1760) == 220 + 340 + 10 + 28)
    #expect(NotchPlan.width([220], limit: 1760) == 380)
    #expect(NotchPlan.width(Array(repeating: 340, count: 9), limit: 1400) == 1400)
    #expect(NotchModule.allCases.allSatisfy { NotchPlan.tile($0, small: true) < NotchPlan.tile($0, small: false) })
}
@Test func modulesMoveOntoEachOther() {
    var list = ModuleList(NotchModule.self, hidden: { _ in false })
    list.move(NotchModule.self, .media, onto: .ai)
    #expect(Array(list.all(NotchModule.self).prefix(4)) == [.activities, .calendar, .ai, .media])
    list.move(NotchModule.self, .media, onto: .activities)
    #expect(Array(list.all(NotchModule.self).prefix(3)) == [.media, .activities, .calendar])
}

@Test func kalenderblatt() {
    var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Vienna")!; c.firstWeekday = 2
    func day(_ y: Int, _ m: Int, _ d: Int) -> Date { c.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
    // 1. Januar 2027 ist ein Freitag.
    let january = MonthGrid.weeks(of: day(2027, 1, 20), c)
    #expect(january.count == 5 && january.allSatisfy { $0.count == 7 })
    #expect(january[0].prefix(4).allSatisfy { $0 == nil } && c.component(.day, from: january[0][4]!) == 1)
    // Zeitumstellung im März: Jeder Tag kommt genau einmal vor.
    #expect(MonthGrid.weeks(of: day(2027, 3, 5), c).flatMap { $0 }.compactMap { $0.map { c.component(.day, from: $0) } } == Array(1...31))
    #expect(MonthGrid.order(["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"], c).first == "Mo")
    c.firstWeekday = 1
    #expect(MonthGrid.weeks(of: day(2027, 8, 1), c)[0][0] != nil)
}

@Test func terminalAusgabe() {
    var t = TerminalText()
    t.append("\u{1B}[31mrot\u{1B}[0m\n\u{1B}]0;Titel\u{07}10%\r20%\rfertig\r\nab\u{08}c")
    #expect(t.lines == ["rot", "fertig", "ac"])
    // Ein Umlaut, der auf zwei Stücke verteilt ankommt.
    let bytes = Array("für".utf8)
    var u = TerminalText(); u.append(Data(bytes[..<2])); u.append(Data(bytes[2...]))
    #expect(u.text == "für")
    var many = TerminalText(); many.append(String(repeating: "y\n", count: 5000))
    #expect(many.lines.count == TerminalText.maxLines)
}
@Test func terminalVerlauf() {
    var h = CommandHistory(); h.add("ls"); h.add("pwd"); h.add("pwd")
    #expect(h.items == ["ls", "pwd"])
    #expect(h.up("ent") == "pwd" && h.up("pwd") == "ls" && h.up("ls") == "ls")
    #expect(h.down("ls") == "pwd" && h.down("pwd") == "ent")
}

@Test func umschalterTasten() {
    var k = SwitchKeys()
    #expect(k.down(48, cmd: false, shift: false, other: false).swallow == false)
    #expect(k.down(48, cmd: true, shift: false, other: true).swallow == false)
    #expect(k.down(0, cmd: true, shift: false, other: false).swallow == false && !k.active)
    #expect(k.down(48, cmd: true, shift: true, other: false).action == .start(back: true))
    #expect(k.down(48, cmd: true, shift: false, other: false).action == .step(1))
    #expect(k.down(12, cmd: true, shift: false, other: false).action == .press(.quit))
    // Gehalten zählt Q nur einmal, Tab läuft weiter.
    let held = k.down(12, cmd: true, shift: false, other: false, again: true)
    #expect(held.swallow && held.action == nil)
    #expect(k.down(48, cmd: true, shift: false, other: false, again: true).action == .step(1))
    // Andere Tasten dürfen nicht in der App darunter landen.
    let other = k.down(8, cmd: true, shift: false, other: false)
    #expect(other.swallow && other.action == nil)
    #expect(k.flags(cmd: true) == nil && k.flags(cmd: false) == .commit && !k.active && k.flags(cmd: false) == nil)
    _ = k.down(48, cmd: true, shift: false, other: false)
    #expect(k.down(53, cmd: true, shift: false, other: false).action == .cancel && !k.active)
}
@Test func vorschauRaster() {
    let screen = CGSize(width: 1800, height: 1169)
    for n in 1...60 {
        let g = WindowPlan.grid(count: n, card: 260, screen: screen)
        #expect(g.card >= 130 && Double(g.columns) * (g.card + WindowPlan.gap) - WindowPlan.gap + WindowPlan.margin * 2 <= screen.width * 0.92 + 1)
    }
    #expect(WindowPlan.grid(count: 3, card: 260, screen: screen) == (3, 260))
    #expect(WindowPlan.row(1, by: 1, count: 5, columns: 3) == 4 && WindowPlan.row(2, by: 1, count: 5, columns: 3) == 4)
    #expect(WindowPlan.row(4, by: 1, count: 5, columns: 3) == 4 && WindowPlan.row(4, by: -1, count: 5, columns: 3) == 1)
}
@Test func fensterAufAnderemBildschirm() {
    let big = CGRect(x: 0, y: 0, width: 2560, height: 1440), small = CGRect(x: -1440, y: 200, width: 1440, height: 900)
    #expect(WindowPlan.screen(of: CGRect(x: -300, y: 300, width: 800, height: 400), in: [big, small]) == 0)
    #expect(WindowPlan.screen(of: CGRect(x: 9000, y: 0, width: 10, height: 10), in: [big, small]) == nil)
    let m = WindowPlan.moved(CGRect(x: 1560, y: 1040, width: 1000, height: 400), from: big, to: small)
    #expect(m == CGRect(x: -1000, y: 700, width: 1000, height: 400))
    #expect(small.contains(WindowPlan.moved(big, from: big, to: small)))
}
@Test func fensterReihenfolge() {
    // Zahl: App. Apps ohne Fenster kommen nach ihrer letzten Benutzung dazu, aber nie vor das aktive Fenster.
    let rank = [1: 0, 2: 1, 3: 2, 4: 3]
    #expect(WindowPlan.merge([1, 3, 1], [2, 4], rank: { rank[$0]! }) == [1, 2, 3, 1, 4])
    #expect(WindowPlan.merge([3], [1], rank: { rank[$0]! }) == [3, 1])
}

@Test func knopfzeichenSitzenMittig() {
    for b in PreviewButton.allCases {
        let r = b.mark.boundingBoxOfPath
        #expect(abs(r.midX - 7) < 0.06 && abs(r.midY - 7) < 0.06, "\(b) \(r)")
        #expect(r.width <= 9 && r.height <= 9)
    }
}

private func wisch(_ t: inout EdgeTracker, _ a: (Double, Double), _ b: (Double, Double), n: Int = 20) -> [EdgeTracker.Event] {
    var all = t.frame([])
    for i in 0...n { let f = Double(i) / Double(n); all += t.frame([PadTouch(id: 1, x: a.0 + (b.0 - a.0) * f, y: a.1 + (b.1 - a.1) * f)]) }
    return all
}
private func weg(_ e: [EdgeTracker.Event]) -> Double { e.reduce(0) { if case .move(_, let d) = $1 { return $0 + d }; return $0 } }

@Test func randWischen() {
    let pad = CGSize(width: 125, height: 77)
    var z = EdgeZone.standard; z[.bottom]?.action = .volume
    var t = EdgeTracker(zones: z, pad: pad)
    // Hoch am rechten Rand, runter am linken, seitlich oben und unten.
    var e = wisch(&t, (122, 10), (122, 60)); #expect(t.active == .right && weg(e) > 40); #expect(t.frame([]) == [.end(.right)])
    e = wisch(&t, (3, 60), (3, 10)); #expect(t.active == .left && weg(e) < -40)
    e = wisch(&t, (30, 74), (90, 74)); #expect(t.active == .top && weg(e) > 50)
    e = wisch(&t, (90, 3), (30, 3)); #expect(t.active == .bottom && weg(e) < -50)
    // Nach innen, aus der Mitte zum Rand und schräg bewegt nur den Zeiger.
    #expect(wisch(&t, (122, 40), (60, 42)) == [.end(.bottom), .near] && t.active == nil)
    #expect(wisch(&t, (60, 40), (123, 40)).isEmpty)
    _ = wisch(&t, (122, 30), (100, 50)); #expect(t.active == nil)
    // Einmal erkannt, bleibt es dabei, auch wenn der Finger abrutscht.
    _ = wisch(&t, (122, 10), (122, 30)); #expect(t.frame([PadTouch(id: 1, x: 90, y: 40)]) == [.move(.right, 10)])
    // Noch ein Finger danach stört nicht, der eigene Finger weg beendet es.
    #expect(t.frame([PadTouch(id: 1, x: 90, y: 41), PadTouch(id: 2, x: 40, y: 40)]) == [.move(.right, 1)])
    #expect(t.frame([PadTouch(id: 2, x: 40, y: 40)]) == [.end(.right)])
    #expect(t.frame([PadTouch(id: 2, x: 2, y: 40)]).isEmpty)
    // In der Ecke entscheidet die Richtung.
    _ = wisch(&t, (122, 75), (122, 50)); #expect(t.active == .right)
    _ = wisch(&t, (122, 75), (90, 75)); #expect(t.active == .top)
}
@Test func randSperren() {
    var t = EdgeTracker(zones: EdgeZone.standard, pad: CGSize(width: 125, height: 77))
    func f(_ y: Double) -> PadTouch { PadTouch(id: 1, x: 122, y: y) }
    // Lag schon da, als es losging.
    #expect(t.frame([f(10)]).isEmpty && t.frame([f(40)]).isEmpty && t.active == nil)
    // Beim Tippen und beim Klicken nicht.
    _ = t.frame([]); _ = t.frame([f(10)], busy: true); #expect(t.frame([f(40)]).isEmpty)
    _ = t.frame([]); _ = t.frame([f(10)]); _ = t.frame([f(11)], busy: true); #expect(t.frame([f(40)]).isEmpty)
    // Zwei Finger blättern.
    _ = t.frame([]); _ = t.frame([f(10)]); _ = t.frame([f(11), PadTouch(id: 2, x: 100, y: 11)]); #expect(t.frame([f(40)]).isEmpty)
    // Verkleinerte Fläche: außerhalb passiert nichts.
    t.zones[.right] = EdgeZone(.volume, width: 5, from: 0.5, to: 1)
    _ = wisch(&t, (122, 10), (122, 30)); #expect(t.active == nil)
    _ = wisch(&t, (118, 50), (118, 70)); #expect(t.active == nil)
    _ = wisch(&t, (122, 50), (122, 70)); #expect(t.active == .right)
    #expect(t.cancel() == [.end(.right)] && t.frame([f(60)]).isEmpty)
    t.zones[.right]?.action = .off
    _ = wisch(&t, (122, 50), (122, 70)); #expect(t.active == nil)
}

@Test func deckelWinkel() {
    var p = LidPlan(start: 75)
    func w(_ t: Double) -> Bool { p.wants(at: t) }
    p.read(110, at: 0); #expect(!w(0) && !p.near(at: 0) && p.amount(110) == 0)
    p.read(85, at: 1); #expect(!w(1) && p.near(at: 1) && !p.near(at: 9))
    p.read(60, at: 1.2); #expect(w(1.3) && p.amount(60) > 0.2)
    p.read(12, at: 1.6); #expect(p.amount(12) == 1)
    // Ruht er halb offen, wird alles normal, bis er sich wieder bewegt. Ein Grad Zittern zählt nicht.
    p.read(50, at: 2); #expect(w(3.9) && !w(4.1))
    p.read(51, at: 5); #expect(!w(5) && !p.near(at: 5))
    p.read(45, at: 6); #expect(w(6.1))
    // Halb offen geruht und dann ganz geöffnet: nichts klappt weg.
    #expect(!w(9)); p.read(60, at: 10); #expect(!w(10)); p.read(100, at: 10.5); #expect(!w(10.5))
    // Danach gilt Zuklappen wieder. Fast zu und wieder auf kommt auch nach langer Pause zurück.
    p.read(60, at: 11); #expect(w(11)); p.read(5, at: 11.5); #expect(!w(500)); p.read(20, at: 501); #expect(w(501))
    #expect(p.opened(at: 502) && !p.opened(at: 600)); p.forget(); #expect(!p.opened(at: 502))
    // Mit flachem Deckel gestartet: erst einmal nichts.
    var q = LidPlan(start: 75); q.read(50, at: 0); let still = q.wants(at: 0.1); #expect(!still)
}
@Test func deckelGleiten() {
    var g = Glide(110), high = 110.0
    for _ in 0..<120 { g.step(20, pace: 14, 1.0 / 120); #expect(g.value <= high + 1e-9 && g.value >= 20 - 1e-9); high = g.value }
    #expect(g.rests(at: 20, 0.2))
    // Ein langer Ruckler schießt nicht übers Ziel hinaus.
    var h = Glide(110); h.step(20, pace: 14, 3); #expect(abs(h.value - 20) < 0.01)
}

@Test func jederStartwinkelZeigtEtwas() {
    for s in [LidPlan.starts.lowerBound, LidPlan.starts.upperBound] {
        let p = LidPlan(start: s)
        #expect(p.amount(s) == 0 && p.amount(p.half) == 0.5 && p.amount(LidPlan.end + 8) > 0.7)
    }
}
