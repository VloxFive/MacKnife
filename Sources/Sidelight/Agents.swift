import AppKit
import SidelightCore
import SwiftUI

/// Liegt unsichtbar hinter einem Freigabe-Knopf und weiß, ob ein Klick wirklich auf ihm war.
struct ClickZone: NSViewRepresentable {
    let id: UUID
    final class Zone: NSView { var id = UUID() }
    private static let all = NSHashTable<Zone>.weakObjects()
    func makeNSView(context: Context) -> Zone { let z = Zone(); z.id = id; Self.all.add(z); return z }
    func updateNSView(_ z: Zone, context: Context) { z.id = id }
    @MainActor static func hit(_ id: UUID, _ e: NSEvent) -> Bool {
        all.allObjects.contains { $0.id == id && $0.window != nil && $0.window === e.window && $0.bounds.contains($0.convert(e.locationInWindow, from: nil)) }
    }
}

/// Zweiter Socket nur für die Hooks von Claude Code und Codex. Getrennt vom Plugin: Hier lässt sich nichts steuern, nur fragen.
enum AgentSocket {
    static let path = AppHome.folder.appendingPathComponent("hook.sock").path

    /// `Sidelight --agent-hook claude`: reicht ein Ereignis an die laufende App weiter und gibt deren Antwort aus.
    /// Läuft MacKnife nicht, endet der Hook still. Dann gilt die normale Nachfrage der KI.
    static func hook(_ service: String?) -> Never {
        signal(SIGPIPE, SIG_IGN)
        let data = FileHandle.standardInput.readDataToEndOfFile()
        guard let service, AgentService(rawValue: service) != nil, let event = (try? JSONSerialization.jsonObject(with: data)) as? JSON, let fd = MCPSocket.dial(path) else { exit(0) }
        let message: JSON = ["service": service, "event": AgentEvent.slim(event)]
        guard var line = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else { exit(0) }
        line.append(0x0A)
        MCPSocket.writeAll(fd, line)
        guard event["hook_event_name"] as? String == "PermissionRequest" else { exit(0) }
        // Wartet auf den Klick. Antwortet man in der KI selbst, beendet sie diesen Prozess, und die Frage verschwindet in MacKnife.
        var buffer = [UInt8](repeating: 0, count: 65536), answer = Data()
        while !answer.contains(0x0A) {
            let n = read(fd, &buffer, buffer.count)
            if n <= 0 { exit(0) }
            answer.append(contentsOf: buffer[0..<n])
        }
        MCPSocket.writeAll(1, answer)
        exit(0)
    }
}

/// Limits, Rückfragen und Freigaben der KI-Dienste.
@MainActor
final class Agents: ObservableObject {
    struct Session: Identifiable { let id: String, service: AgentService, project: String; var working: Bool, since: Date }
    /// Ein Dienst mit seinen Kontingenten. `note` erklärt, wenn es keine gibt.
    struct Usage: Identifiable { let id: String, title: String; var limits: [UsageLimit], at: Date?, note: String }

    #if TESTLAUF
    func sample(_ r: [AgentRequest], _ u: [Usage]) { requests = r; usage = u }
    #endif
    @Published private(set) var requests: [AgentRequest] = []
    @Published private(set) var sessions: [Session] = []
    @Published private(set) var usage: [Usage] = []
    @Published private(set) var loading = false
    @Published private(set) var connected: Set<AgentService> = []
    @Published var note = ""
    /// Gewählte Antworten, je Rückfrage und Frage.
    @Published var choices: [UUID: [String: [String]]] = [:]
    @Published var typed: [UUID: [String: String]] = [:]
    var onChange: () -> Void = {}
    var onNew: (AgentRequest) -> Void = { _ in }
    var onDone: (Session) -> Void = { _ in }
    var onEvent: (LogText) -> Void = { _ in }
    /// Ersatz für den echten Klick, z. B. bei VoiceOver oder Tastatur.
    var touchID: (String) async -> Bool = { _ in false }

    private var links: [UUID: MCPSocket.Connection] = [:]
    private var loaded = Date.distantPast
    private var usedClick: TimeInterval = 0
    static let refreshAfter = 300.0

    func start() {
        refreshConnected()
        let ok = MCPSocket.serve(AgentSocket.path, onLine: { [weak self] in self?.receive($1, from: $0) }, onClose: { [weak self] in self?.closed($0) })
        if !ok { onEvent("hook interface could not start") }
    }

    private func receive(_ line: Data, from connection: MCPSocket.Connection) {
        guard let message = (try? JSONSerialization.jsonObject(with: line)) as? JSON, let event = message["event"] as? JSON,
              let service = (message["service"] as? String).flatMap(AgentService.init(rawValue:)) else { return }
        if let request = AgentRequest(service: service, event) {
            links[request.id] = connection
            requests.append(request)
            onEvent("question received")
            onNew(request)
            onChange()
        } else if event["hook_event_name"] as? String == "PermissionRequest" {
            // Unbekannte Form: Die KI fragt selbst.
            connection.send([:])
        } else if let event = AgentEvent(event) {
            switch event {
            case .working(let id, let project): set(Session(id: id, service: service, project: project, working: true, since: Date()))
            case .done(let id, let project):
                let was = sessions.first { $0.id == id }
                let now = Session(id: id, service: service, project: project, working: false, since: Date())
                set(now)
                if was?.working == true { onDone(now) }
            case .ended(let id): sessions.removeAll { $0.id == id }
            }
            onChange()
        }
    }
    private func set(_ s: Session) {
        sessions.removeAll { $0.id == s.id || Date().timeIntervalSince($0.since) > 6 * 3600 }
        sessions.insert(s, at: 0)
    }
    private func closed(_ connection: MCPSocket.Connection) {
        let gone = links.filter { $0.value === connection }.map(\.key)
        gone.forEach(drop)
        if !gone.isEmpty { onChange() }
    }
    private func drop(_ id: UUID) {
        links[id] = nil; choices[id] = nil; typed[id] = nil
        requests.removeAll { $0.id == id }
    }

    // MARK: Antworten

    /// Nur ein Klick der echten Maus zählt. Programme können Klicks nachmachen, auch eine KI, die gerade den Mac steuert.
    /// `currentEvent` ist nur das letzte Ereignis der App und bleibt nach einem Klick stehen. Löst ein Programm den Knopf über die
    /// Bedienungshilfen aus, steht dort noch der alte Klick. Er muss deshalb frisch sein, auf diesem Knopf liegen und gilt nur einmal.
    private func isRealClick(_ id: UUID) -> Bool {
        guard let e = NSApp.currentEvent, e.type == .leftMouseUp, let cg = e.cgEvent,
              e.timestamp != usedClick, ProcessInfo.processInfo.systemUptime - e.timestamp < 0.5, ClickZone.hit(id, e) else { return false }
        usedClick = e.timestamp
        return cg.getIntegerValueField(.eventSourceUnixProcessID) == 0 && cg.getIntegerValueField(.eventSourceStateID) == Int64(CGEventSourceStateID.hidSystemState.rawValue)
    }
    func allow(_ r: AgentRequest) { approve(r, r.allow()) }
    func reply(_ r: AgentRequest) { if let answer = r.reply(answers(r)) { approve(r, answer) } }
    func deny(_ r: AgentRequest) { send(r, r.deny(), "declined") }
    /// Nur hier ausblenden. Die Nachfrage der KI bleibt offen.
    func later(_ r: AgentRequest) { links[r.id]?.finish(); drop(r.id); onChange() }

    private func approve(_ r: AgentRequest, _ answer: JSON) {
        if isRealClick(r.id) { return send(r, answer, "approved") }
        Task { if await touchID(Self.text(r)) { send(r, answer, "approved with Touch ID") } }
    }
    private func send(_ r: AgentRequest, _ answer: JSON, _ what: LogText) {
        // Inzwischen in der KI beantwortet: dann nichts mehr schicken.
        guard let link = links[r.id] else { return }
        link.send(answer)
        onEvent(what)
        drop(r.id)
        onChange()
    }
    func answers(_ r: AgentRequest) -> [String: [String]] {
        guard case .questions(let list) = r.kind else { return [:] }
        return Dictionary(list.map { q in
            let own = (typed[r.id]?[q.text] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let chosen = choices[r.id]?[q.text] ?? []
            return (q.text, own.isEmpty ? chosen : q.multiple ? chosen + [own] : [own])
        }, uniquingKeysWith: { $1 })
    }
    func choose(_ r: AgentRequest, _ q: AgentRequest.Question, _ label: String) {
        var list = choices[r.id]?[q.text] ?? []
        if let i = list.firstIndex(of: label) { list.remove(at: i) } else { list = q.multiple ? list + [label] : [label] }
        choices[r.id, default: [:]][q.text] = list
        if !q.multiple { typed[r.id]?[q.text] = nil }
    }
    static func text(_ r: AgentRequest) -> String {
        switch r.kind {
        case .permission(let tool, let detail): return tool + "\n" + detail
        case .plan(let plan): return plan
        case .questions(let q): return q.map(\.text).joined(separator: "\n")
        }
    }

    // MARK: Verbinden

    static func file(_ service: AgentService) -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent(service == .claude ? ".claude/settings.json" : ".codex/hooks.json")
    }
    static func isInstalled(_ service: AgentService) -> Bool { binary(service) != nil || FileManager.default.fileExists(atPath: file(service).deletingLastPathComponent().path) }

    private static func read(_ url: URL) throws -> JSON {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        guard let all = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? JSON else {
            throw Failure(L("\(url.lastPathComponent) has an unknown format. Nothing changed.", "\(url.lastPathComponent) hat ein unbekanntes Format. Nichts geändert."))
        }
        return all
    }
    func refreshConnected() {
        connected = Set(AgentService.allCases.filter { (try? HookSetup.isInstalled(Self.read(Self.file($0)))) == true })
    }
    /// Nur auf Knopfdruck. Die alte Datei bleibt als Sicherung daneben liegen.
    func connect(_ service: AgentService, _ on: Bool) {
        let url = Self.file(service).resolvingSymlinksInPath()
        do {
            let old = try Self.read(url)
            guard let binary = Bundle.main.executablePath else { return }
            let new = on ? HookSetup.install(service, binary: binary, into: old) : HookSetup.remove(from: old)
            let manager = FileManager.default
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Nur vor dem Verbinden: So bleibt die Datei ohne unseren Hook erhalten.
            if on, manager.fileExists(atPath: url.path) {
                let backup = url.appendingPathExtension("macknife-backup")
                try? manager.removeItem(at: backup)
                try manager.copyItem(at: url, to: backup)
            }
            let rights = (try? manager.attributesOfItem(atPath: url.path)[.posixPermissions]) ?? 0o600
            try JSONSerialization.data(withJSONObject: new, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: url, options: .atomic)
            try? manager.setAttributes([.posixPermissions: rights], ofItemAtPath: url.path)
            note = !on ? L("Disconnected.", "Getrennt.") : service == .claude ? L("Connected. Sessions that are already open need a restart.", "Verbunden. Schon offene Sitzungen einmal neu starten.")
                : L("Connected. Codex asks once whether it may use the hook: type /hooks there.", "Verbunden. Codex fragt einmal, ob es den Hook benutzen darf: dort /hooks eingeben.")
            onEvent(on ? "hooks added" : "hooks removed")
        } catch { note = error.localizedDescription }
        refreshConnected()
    }

    // MARK: Limits

    /// Programme aus dem Terminal stehen nicht im Suchpfad einer App.
    static func binary(_ service: AgentService) -> String? {
        let home = NSHomeDirectory(), name = service.rawValue
        return ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.claude/local", "\(home)/.npm-global/bin", "\(home)/.bun/bin"].map { "\($0)/\(name)" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Nur solange Menü oder Notch sichtbar sind, höchstens alle fünf Minuten.
    func refreshUsage(force: Bool = false) {
        guard !loading, force || Date().timeIntervalSince(loaded) > Self.refreshAfter else { return }
        loading = true
        Task {
            async let claude = Self.claudeUsage(), codex = Self.codexUsage()
            var list = [await claude, await codex].compactMap { $0 }
            for p in Provider.allCases where p != .local && Keychain.hasKey(p) {
                let last = APILimits.shared.last(p)
                list.append(Usage(id: "api-" + p.rawValue, title: p.company + " API", limits: last?.limits ?? [], at: last?.at,
                                  note: last == nil ? L("Appears after the next request, if the provider reports it.", "Erscheint nach der nächsten Anfrage, falls der Anbieter es meldet.") : ""))
            }
            usage = list
            loaded = Date()
            loading = false
        }
    }

    private static func environment(_ binary: String) -> [String: String] {
        let folder = (binary as NSString).deletingLastPathComponent
        return ["HOME": NSHomeDirectory(), "USER": NSUserName(), "PATH": "\(folder):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "LANG": "en_US.UTF-8", "TMPDIR": NSTemporaryDirectory()]
    }

    /// Der Befehl /usage kostet selbst nichts vom Kontingent. `--safe-mode`: ohne fremde Hooks und Erweiterungen.
    private static func claudeUsage() async -> Usage? {
        guard let binary = binary(.claude) else { return nil }
        let failed = Usage(id: "claude", title: "Claude Code", limits: [], at: nil, note: L("No limits available. Is Claude Code signed in with a subscription?", "Keine Limits abrufbar. Ist Claude Code mit einem Abo angemeldet?"))
        guard let out = await Shell.run(binary, ["--safe-mode", "--no-session-persistence", "-p", "/usage", "--output-format", "json"], environment: environment(binary), timeout: 20),
              let all = (try? JSONSerialization.jsonObject(with: out.output)) as? JSON, let text = all["result"] as? String else { return failed }
        let limits = UsageParser.claude(text)
        return limits.isEmpty ? failed : Usage(id: "claude", title: "Claude Code", limits: limits, at: Date(), note: "")
    }

    private static func codexUsage() async -> Usage? {
        guard let binary = binary(.codex) else { return nil }
        let asks: [JSON] = [["id": 1, "method": "initialize", "params": ["clientInfo": ["name": "macknife", "title": "MacKnife", "version": AppHome.version]]],
                            ["method": "initialized"], ["id": 2, "method": "account/rateLimits/read"]]
        let input = asks.compactMap { try? JSONSerialization.data(withJSONObject: $0) }.reduce(Data()) { $0 + $1 + Data([0x0A]) }
        let out = await Shell.run(binary, ["app-server"], environment: environment(binary), input: input, timeout: 15, until: { line in
            ((try? JSONSerialization.jsonObject(with: line)) as? JSON)?["id"] as? Int == 2
        })
        let answer = (out?.output ?? Data()).split(separator: 0x0A).compactMap { (try? JSONSerialization.jsonObject(with: Data($0))) as? JSON }.first { $0["id"] as? Int == 2 }
        let limits = (answer?["result"] as? JSON).map(UsageParser.codex) ?? []
        return Usage(id: "codex", title: "Codex", limits: limits, at: limits.isEmpty ? nil : Date(), note: limits.isEmpty ? L("No limits available. Is Codex signed in?", "Keine Limits abrufbar. Ist Codex angemeldet?") : "")
    }
}
