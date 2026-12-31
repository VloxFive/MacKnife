import AppKit
import SidelightCore

/// Lädt, startet und beendet die eigene lokale KI (llama.cpp mit einem festen Modell).
@MainActor
final class LocalEngine: ObservableObject {
    enum State: Equatable { case missing, loading, checking, ready }

    let ai: BuiltInAI
    let folder: URL
    @Published private(set) var state: State = .missing
    @Published private(set) var loaded: Int64 = 0
    @Published private(set) var error = ""
    @Published private(set) var running = false
    /// Arbeitsspeicher des laufenden Programms.
    @Published private(set) var memory: Int64 = 0
    @Published var askDelete = false
    /// Solange ein Auftrag läuft, wird nicht wegen Leerlauf beendet.
    var isBusy: () -> Bool = { false }

    private var download: Task<Void, Never>?
    private var process: Process?
    private var address: (base: String, key: String)?
    private var lastUse = Date()
    private var idle: Timer?
    static let idleMinutes = 10

    init(ai: BuiltInAI = .standard, folder: URL = BuiltInAI.folder) {
        self.ai = ai
        self.folder = folder
        state = isInstalled ? .ready : .missing
        loaded = onDisk
        stopLeftover()
    }

    private var binary: URL { folder.appendingPathComponent("llama-\(ai.engineVersion)/llama-server") }
    private var pidFile: URL { folder.appendingPathComponent("pid") }
    private var isInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: binary.path) && [ai.model, ai.vision].allSatisfy { Downloader.size(folder.appendingPathComponent($0.name)) == $0.size }
    }
    /// Schon geladene Teile zählen mit, auch nach einem Neustart.
    private var onDisk: Int64 {
        ai.files.reduce(0) { $0 + max(Downloader.size(folder.appendingPathComponent($1.name)), Downloader.size(folder.appendingPathComponent($1.name + ".part"))) }
    }
    var diskUse: Int64 {
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])?.compactMap { $0 as? URL } ?? []
        return all.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
    var freeSpace: Int64 {
        (try? FileManager.default.homeDirectoryForCurrentUser.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0
    }

    // MARK: - Laden und Löschen

    func install(then finished: @escaping () -> Void = {}) {
        guard download == nil, state != .ready else { return }
        error = ""
        // Etwas Luft, damit der Mac nicht vollläuft.
        let needed = ai.downloadSize - onDisk + 2_000_000_000
        guard freeSpace > needed else {
            error = L("Not enough space: \(BuiltInAI.gigabytes(needed)) needed, \(BuiltInAI.gigabytes(freeSpace)) free.", "Zu wenig Platz: \(BuiltInAI.gigabytes(needed)) nötig, \(BuiltInAI.gigabytes(freeSpace)) frei.")
            return
        }
        state = .loading
        download = Task {
            defer { download = nil }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                // Große Dateien, die man neu laden kann, gehören nicht ins Backup.
                var place = folder, values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? place.setResourceValues(values)
                var before: Int64 = 0
                for file in ai.files {
                    let start = before
                    if file.name == ai.engine.name, FileManager.default.isExecutableFile(atPath: binary.path) { before += file.size; continue }
                    let url = try await Downloader.fetch(file, into: folder) { bytes in
                        Task { @MainActor [weak self] in self?.report(start + bytes, end: start + file.size) }
                    }
                    if file.name == ai.engine.name { try await unpack(url) }
                    before += file.size
                }
                try Task.checkCancellation()
                guard isInstalled else { throw LocalAIError(L("Files are missing. Please download again.", "Es fehlen Dateien. Bitte noch einmal laden.")) }
                state = .ready
                finished()
            } catch {
                state = .missing
                loaded = onDisk
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private func report(_ bytes: Int64, end: Int64) {
        guard download != nil, state == .loading || state == .checking else { return }
        // Höchstens alle 10 MB neu zeichnen.
        if bytes >= end { loaded = end; state = .checking }
        else if abs(bytes - loaded) > 10_000_000 { loaded = bytes; state = .loading }
    }

    private func unpack(_ archive: URL) async throws {
        let target = folder
        let ok = await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            p.arguments = ["-xzf", archive.path, "-C", target.path]
            guard (try? p.run()) != nil else { return false }
            p.waitUntilExit()
            return p.terminationStatus == 0
        }.value
        guard ok else { throw LocalAIError(L("The AI program could not be unpacked.", "Das KI-Programm ließ sich nicht entpacken.")) }
        try? FileManager.default.removeItem(at: archive)
    }

    func cancelInstall() { download?.cancel() }

    /// Löscht nur den eigenen Ordner. Alles darin lässt sich neu laden.
    func remove() {
        let pending = download
        pending?.cancel()
        stop()
        Task {
            await pending?.value
            do {
                if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
                error = ""
            } catch { self.error = L("Deleting failed: \(error.localizedDescription)", "Löschen fehlgeschlagen: \(error.localizedDescription)") }
            loaded = onDisk
            state = isInstalled ? .ready : .missing
        }
    }

    // MARK: - Starten und Beenden

    func start() async throws -> (base: String, key: String) {
        lastUse = Date()
        guard state == .ready, isInstalled else { throw LocalAIError(L("The local AI is not downloaded yet. You can do that in the settings under “AI”.", "Die lokale KI ist noch nicht geladen. Das geht in den Einstellungen unter „KI“.")) }
        if process?.isRunning != true { try launch() }
        guard let address, let process else { throw LocalAIError(L("The local AI could not be started.", "Die lokale KI ließ sich nicht starten.")) }
        var r = URLRequest(url: URL(string: address.base + "/health")!)
        r.timeoutInterval = 2
        for _ in 0..<600 {
            if ((try? await URLSession.shared.data(for: r))?.1 as? HTTPURLResponse)?.statusCode == 200 { lastUse = Date(); return address }
            guard process.isRunning else { throw LocalAIError(L("The local AI crashed on launch. There may not be enough free memory.", "Die lokale KI ist beim Start abgestürzt. Vielleicht ist zu wenig Arbeitsspeicher frei.")) }
            try await Task.sleep(for: .milliseconds(200))
        }
        stop()
        throw LocalAIError(L("The local AI does not start. Please try again.", "Die lokale KI startet nicht. Bitte noch einmal versuchen."))
    }

    private func launch() throws {
        let port = try Self.freePort()
        // Nur Sidelight kennt den Schlüssel. Als Umgebungsvariable steht er nicht in der Prozessliste.
        let key = UUID().uuidString
        let p = Process()
        p.executableURL = binary
        p.arguments = ["-m", folder.appendingPathComponent(ai.model.name).path, "--mmproj", folder.appendingPathComponent(ai.vision.name).path,
                       "--host", "127.0.0.1", "--port", "\(port)", "--no-ui", "--offline", "--log-disable"] + ai.arguments
        p.environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "LLAMA_API_KEY": key]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        p.terminationHandler = { ended in
            Task { @MainActor [weak self] in if self?.process === ended { self?.ended() } }
        }
        try p.run()
        try? "\(p.processIdentifier)".write(to: pidFile, atomically: true, encoding: .utf8)
        process = p
        address = ("http://127.0.0.1:\(port)", key)
        running = true
        idle?.invalidate()
        idle = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIdle() }
        }
    }

    private func checkIdle() {
        if isBusy() { lastUse = Date() }
        if Date().timeIntervalSince(lastUse) > Double(Self.idleMinutes) * 60 { stop() }
    }

    func stop() {
        guard let p = process else { return }
        ended()
        p.terminate()
    }

    private func ended() {
        process = nil; address = nil; running = false; memory = 0
        idle?.invalidate()
        try? FileManager.default.removeItem(at: pidFile)
    }

    func refresh() {
        guard let p = process else { return }
        memory = Self.footprint(p.processIdentifier)
    }

    /// Nach einem Absturz von Sidelight läuft das Programm sonst weiter und belegt Speicher.
    private func stopLeftover() {
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8), let pid = pid_t(text) else { return }
        try? FileManager.default.removeItem(at: pidFile)
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        // Die Nummer kann längst einem anderen Programm gehören.
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0, String(cString: path).hasSuffix("/\(AppHome.folder.lastPathComponent)/KI/llama-\(ai.engineVersion)/llama-server") else { return }
        kill(pid, SIGTERM)
    }

    static func footprint(_ pid: pid_t) -> Int64 {
        var info = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        // Das eingeblendete Modell zählt mal hier, mal dort.
        return ok == 0 ? Int64(max(info.ri_phys_footprint, info.ri_resident_size)) : 0
    }

    private static func freePort() throws -> UInt16 {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(s) }
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, size) == 0 && getsockname(s, $0, &size) == 0 }
        }
        guard ok else { throw LocalAIError(L("No free port for the local AI.", "Kein freier Anschluss für die lokale KI.")) }
        return UInt16(bigEndian: a.sin_port)
    }
}
