import AppKit
import SidelightCore
import SwiftUI

/// Kurze Befehle in der Notch. Jeder läuft in einer eigenen zsh, der Ordner bleibt von Befehl zu Befehl erhalten.
/// Programme, die ein ganzes Terminalfenster brauchen (vim, sudo mit Passwort), gehören ins echte Terminal.
@MainActor
final class TerminalBox: ObservableObject {
    @Published var input = "" { didSet { if input != oldValue { touch() } } }
    @Published private(set) var output = TerminalText()
    @Published private(set) var running = false
    @Published private(set) var folder = FileManager.default.homeDirectoryForCurrentUser
    @Published private(set) var status: Int32?
    /// So lange bleibt die Notch nach der letzten Eingabe oder Ausgabe offen, wenn der Zeiger weg ist.
    @Published var stay = UserDefaults.standard.object(forKey: "terminalStay") as? Double ?? 30 { didSet { UserDefaults.standard.set(stay, forKey: "terminalStay") } }
    private(set) var history = CommandHistory()
    private var process: Process?, feed: FileHandle?, pending = Data(), flush: Task<Void, Never>?
    private var used: Date?

    /// Seit dem Aufklappen benutzt: Dann geht die Notch nicht sofort zu, sobald der Zeiger weg ist.
    var holds: Bool { used.map { Date().timeIntervalSince($0) < stay } ?? false }
    func touch() { used = Date() }
    func rest() { used = nil }
    var place: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path, p = folder.path
        return p == home ? "~" : p.hasPrefix(home + "/") ? "~" + p.dropFirst(home.count) : p
    }

    /// Nur die echte Tastatur oder Maus. Eine KI, die gerade den Mac steuert, käme sonst hier ohne Freigabe an eine Shell.
    private static var byHand: Bool {
        guard let e = NSApp.currentEvent, [.keyDown, .leftMouseUp].contains(e.type), let cg = e.cgEvent, ProcessInfo.processInfo.systemUptime - e.timestamp < 0.5 else { return false }
        return cg.getIntegerValueField(.eventSourceUnixProcessID) == 0 && cg.getIntegerValueField(.eventSourceStateID) == Int64(CGEventSourceStateID.hidSystemState.rawValue)
    }
    func submit() {
        guard Self.byHand else {
            output.append(L("Only your own keyboard can run commands here.\n", "Befehle startet hier nur deine eigene Tastatur.\n")); return
        }
        enter()
    }
    fileprivate func enter() {
        touch()
        // Läuft schon etwas, ist die Zeile die Antwort darauf.
        if running {
            output.append(input + "\n")
            try? feed?.write(contentsOf: Data((input + "\n").utf8))
            input = ""
            return
        }
        let command = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return }
        history.add(command)
        input = ""
        if command == "clear" { return clear() }
        start(command)
    }
    func up() { input = history.up(input) }
    func down() { input = history.down(input) }
    func clear() { output = TerminalText(); status = nil }

    private func start(_ command: String) {
        signal(SIGPIPE, SIG_IGN)
        if !output.isEmpty, output.lines.last != "" { output.append("\n") }
        output.append("❯ \(command)\n")
        status = nil
        let p = Process(), out = Pipe(), feed = Pipe()
        let note = FileManager.default.temporaryDirectory.appendingPathComponent("macknife-\(UUID().uuidString)")
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        // .zshrc dazu, damit Aliase und Pfade wie im Terminal gehen. Der Befehl kommt als Argument, nicht in die Zeile gebaut.
        p.arguments = ["-l", "-c", #"cmd=$1 note=$2; trap 'pwd >| "$note"' EXIT; [[ -r ${ZDOTDIR:-$HOME}/.zshrc ]] && source ${ZDOTDIR:-$HOME}/.zshrc >/dev/null 2>&1; eval "$cmd""#, "zsh", command, note.path]
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "dumb"; env["NO_COLOR"] = "1"; env["PAGER"] = "cat"; env["GIT_PAGER"] = "cat"
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        p.environment = env
        p.currentDirectoryURL = FileManager.default.fileExists(atPath: folder.path) ? folder : FileManager.default.homeDirectoryForCurrentUser
        p.standardOutput = out; p.standardError = out; p.standardInput = feed
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            // Erst weiterlesen, wenn die Anzeige das Stück hat: Eine endlose Ausgabe wartet so, statt den Speicher zu füllen.
            DispatchQueue.main.sync { MainActor.assumeIsolated { self?.receive(data, p) } }
            usleep(3000)
        }
        p.terminationHandler = { [weak self] p in
            // Kurz warten, bis der Rest da ist. Auf das Ende der Leitung nicht: „befehl &“ hielte sie offen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { MainActor.assumeIsolated {
                out.fileHandleForReading.readabilityHandler = nil
                let place = (try? String(contentsOf: note, encoding: .utf8))?.trimmingCharacters(in: .newlines)
                try? FileManager.default.removeItem(at: note)
                self?.ended(p, place)
            } }
        }
        do { try p.run() } catch { output.append(error.localizedDescription + "\n"); return }
        process = p; self.feed = feed.fileHandleForWriting; running = true
    }
    private func receive(_ data: Data, _ p: Process) {
        guard p === process else { return }
        pending.append(data); touch()
        if pending.count > 400_000 { pending = Data(pending.suffix(200_000)) }
        // Höchstens zwölfmal in der Sekunde zeichnen.
        flush = flush ?? Task { try? await Task.sleep(for: .milliseconds(80)); show() }
    }
    private func show() { flush = nil; if !pending.isEmpty { output.append(pending); pending = Data() } }
    private func ended(_ p: Process, _ place: String?) {
        guard p === process else { return }
        flush?.cancel(); show()
        try? feed?.close()
        process = nil; feed = nil; running = false; status = p.terminationStatus
        if let place, !place.isEmpty { folder = URL(fileURLWithPath: place, isDirectory: true) }
        touch()
    }
    /// Wie Ctrl+C, für alles, was der Befehl gestartet hat. Hilft das nicht, endet es hart.
    func stop() {
        guard let p = process, p.isRunning else { return }
        let pid = p.processIdentifier, group = getpgid(pid) == pid
        func send(_ s: Int32) { if group { kill(-pid, s) } else { for c in Self.children(pid) { kill(c, s) }; kill(pid, s) } }
        send(SIGINT)
        Task {
            for s in [SIGTERM, SIGKILL] { try? await Task.sleep(for: .seconds(1)); guard p.isRunning else { return }; send(s) }
        }
    }
    private static func children(_ pid: pid_t) -> [pid_t] {
        var list = [pid_t](repeating: 0, count: 512)
        let n = proc_listchildpids(pid, &list, Int32(list.count * MemoryLayout<pid_t>.size))
        return list.prefix(Int(max(0, n))).filter { $0 > 0 }.flatMap { children($0) + [$0] }
    }
    /// Der Ordner im richtigen Terminal, für alles Größere.
    func openTerminal() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        NSWorkspace.shared.open([folder], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
    func copy() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(output.text, forType: .string) }

    #if TESTLAUF
    func run(_ s: String) { input = s; enter() }
    func sample() { output = TerminalText(); output.append("❯ git status\nOn branch main\nnothing to commit, working tree clean\n❯ ls Projekte\nmacknife   webseite\n") }
    #endif
}

struct TerminalView: View {
    @ObservedObject var m: TerminalBox
    @Environment(\.tile) private var tile
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Label("Terminal", systemImage: "terminal").font(.callout.weight(.medium))
                Text(m.place).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 0)
                if m.running { ProgressView().controlSize(.mini) }
                else if let s = m.status, s != 0 { Text(L("Error \(s)", "Fehler \(s)")).font(.caption).foregroundStyle(.orange) }
                if m.running { icon("stop.fill", L("Stop", "Stoppen"), m.stop).foregroundStyle(.red) }
                if !m.output.isEmpty { icon("doc.on.doc", L("Copy output", "Ausgabe kopieren"), m.copy); icon("trash", L("Clear", "Leeren"), m.clear) }
                icon("macwindow", L("Open this folder in Terminal", "Diesen Ordner im Terminal öffnen"), m.openTerminal)
            }
            if !m.output.isEmpty || tile {
                ScrollView {
                    Text(m.output.text.trimmingCharacters(in: .newlines)).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom).defaultScrollAnchor(.top, for: .alignment)
                .frame(height: tile ? nil : min(150, max(18, CGFloat(m.output.lines.count) * 14)))
                .frame(maxHeight: tile ? .infinity : nil)
            }
            HStack(spacing: 6) {
                Text("❯").foregroundStyle(m.running ? .orange : .green)
                TextField(m.running ? L("Answer the command", "Dem Befehl antworten") : L("Type a command", "Befehl eingeben"), text: $m.input)
                    .textFieldStyle(.plain).focused($focused).autocorrectionDisabled()
                    .onSubmit { m.submit(); focused = true }
                    .onKeyPress(.upArrow) { m.up(); return .handled }
                    .onKeyPress(.downArrow) { m.down(); return .handled }
                    .onKeyPress(characters: ["c"], phases: .down) { k in guard k.modifiers == .control else { return .ignored }; m.stop(); return .handled }
            }
            .font(.system(size: 12, design: .monospaced))
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle()).onTapGesture { focused = true }
        }
        .onChange(of: focused) { if focused { m.touch() } }
    }
    private func icon(_ symbol: String, _ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: symbol).font(.caption) }.buttonStyle(.borderless).help(title).accessibilityLabel(title)
    }
}

struct TerminalSettings: View {
    @ObservedObject var m: TerminalBox
    var body: some View {
        Section("Terminal") {
            LabeledContent(L("Stays open after typing for", "Bleibt nach der Eingabe offen")) { HStack { Slider(value: $m.stay, in: 5...120, step: 5).frame(width: 160).labelsHidden(); Text("\(Int(m.stay)) s").monospacedDigit() } }
            Text(L("For short commands. Programs that need a whole window or ask for your password, such as vim or sudo, belong in the Terminal app. Commands and output are never stored.",
                   "Für kurze Befehle. Programme, die ein ganzes Fenster brauchen oder nach deinem Passwort fragen, etwa vim oder sudo, gehören in die Terminal-App. Befehle und Ausgaben werden nie gespeichert.")).small()
        }
    }
}
