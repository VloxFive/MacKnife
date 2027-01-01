import AppKit
import SidelightCore

/// Was gerade läuft. Musik und Spotify melden jeden Wechsel von selbst, dafür braucht es keine Berechtigung.
/// Alles andere, z. B. Videos im Browser, liest der mitgelieferte MediaRemoteAdapter, solange die Notch an ist. Nichts davon wird gespeichert.
@MainActor
final class NowPlaying: ObservableObject {
    struct Song: Equatable { var app: String, bundle: String, title: String, artist: String, playing: Bool }
    enum Key { case toggle, next, previous }
    @Published private(set) var song: Song?
    @Published private(set) var art: NSImage?
    @Published private(set) var note = ""
    var onChange: () -> Void = {}

    init() {
        let center = DistributedNotificationCenter.default()
        for (name, app, bundle) in [("com.apple.Music.playerInfo", "Music", "com.apple.Music"), ("com.spotify.client.PlaybackStateChanged", "Spotify", "com.spotify.client")] {
            center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] n in
                let info = n.userInfo ?? [:]
                let state = info["Player State"] as? String ?? "", title = info["Name"] as? String ?? "", artist = info["Artist"] as? String ?? ""
                MainActor.assumeIsolated { self?.changed(Song(app: app, bundle: bundle, title: title, artist: artist, playing: state == "Playing"), stopped: state == "Stopped" || title.isEmpty) }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let id = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { if let self, let song = self.song, id == song.bundle { self.changed(song, stopped: true) } }
        }
    }
    // MARK: Adapter

    private var reader: Process?
    private var restarts = 0
    private var artData: String?
    private static let script = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl")?.path
    private static let framework = Bundle.main.resourceURL?.appendingPathComponent("MediaRemoteAdapter.framework").path
    /// Liest eine Zeile nach der anderen aus der Pipe, auf deren eigener Warteschlange.
    private final class Lines: @unchecked Sendable {
        private var rest = Data()
        func add(_ data: Data) -> [Data] {
            rest.append(data)
            var found: [Data] = []
            while let i = rest.firstIndex(of: 0x0A) { found.append(Data(rest[rest.startIndex..<i])); rest = Data(rest[(i + 1)...]) }
            return found
        }
    }

    func start() {
        guard reader == nil, let script = Self.script, let framework = Self.framework else { return }
        let p = Process(), out = Pipe(), lines = Lines()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [script, framework, "stream", "--no-diff", "--debounce=150"]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else { h.readabilityHandler = nil; return }
            guard let last = lines.add(data).last else { return }
            Task { @MainActor in self?.read(last) }
        }
        p.terminationHandler = { [weak self] _ in Task { @MainActor in self?.ended(p) } }
        do { try p.run(); reader = p } catch { reader = nil }
    }
    func stop() {
        let p = reader
        reader = nil
        p?.terminate()
    }
    private func ended(_ p: Process) {
        guard reader === p else { return }
        reader = nil
        // Ein neues macOS kann den Adapter aussperren. Dann bleiben Musik und Spotify über ihre eigenen Meldungen.
        restarts += 1
        if restarts <= 3 { Task { try? await Task.sleep(for: .seconds(5)); if reader == nil { start() } } }
    }
    private func read(_ line: Data) {
        guard reader != nil, let all = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let info = all["payload"] as? [String: Any] else { return }
        defer { onChange() }
        guard let title = info["title"] as? String, !title.isEmpty, let id = info["bundleIdentifier"] as? String else { song = nil; art = nil; artData = nil; return }
        // Safari spielt über einen Hilfsprozess.
        let bundle = info["parentApplicationBundleIdentifier"] as? String ?? id
        let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
        song = Song(app: app?.deletingPathExtension().lastPathComponent ?? bundle, bundle: bundle, title: title, artist: info["artist"] as? String ?? "", playing: info["playing"] as? Bool ?? false)
        note = ""
        let picture = info["artworkData"] as? String
        if picture == nil || picture != artData {
            artData = picture
            art = picture.flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }.flatMap(NSImage.init(data:)) ?? app.map { NSWorkspace.shared.icon(forFile: $0.path) }
        }
    }

    private func changed(_ new: Song, stopped: Bool) {
        guard reader == nil else { return }
        if stopped { if song?.bundle == new.bundle { song = nil; art = nil } }
        else {
            // Pausiert das eine Programm, während das andere spielt, bleibt das spielende stehen.
            if let old = song, old.playing, old.bundle != new.bundle, !new.playing { return }
            song = new
            art = NSWorkspace.shared.urlForApplication(withBundleIdentifier: new.bundle).map { NSWorkspace.shared.icon(forFile: $0.path) }
        }
        note = ""
        onChange()
    }

    /// Über AppleScript, macOS fragt beim ersten Mal nach der Erlaubnis für diese App.
    func send(_ key: Key) {
        guard let song else { return }
        if reader != nil, let script = Self.script, let framework = Self.framework {
            // Nummern der Befehle aus MediaRemote: 2 Pause/Weiter, 4 nächster, 5 voriger Titel.
            Task { _ = await Shell.run("/usr/bin/perl", [script, framework, "send", key == .toggle ? "2" : key == .next ? "4" : "5"], timeout: 10) }
            return
        }
        let verb = key == .toggle ? "playpause" : key == .next ? "next track" : "previous track", id = song.bundle
        Task {
            let r = await Shell.run("/usr/bin/osascript", ["-e", "tell application id \"\(id)\" to \(verb)"], timeout: 30)
            note = r?.status == 0 ? "" : L("macOS did not allow controlling \(song.app): System Settings › Privacy & Security › Automation.", "macOS hat die Steuerung von \(song.app) nicht erlaubt: Systemeinstellungen › Datenschutz & Sicherheit › Automation.")
        }
    }
}
