import AppKit
import SidelightCore

/// Was gerade läuft. Musik und Spotify melden jeden Wechsel von selbst, dafür braucht es keine Berechtigung.
/// Andere Programme (z. B. Videos im Browser) melden sich so nicht, seit macOS 15.4 gibt es dafür keinen offenen Weg mehr.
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
    private func changed(_ new: Song, stopped: Bool) {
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
        let verb = key == .toggle ? "playpause" : key == .next ? "next track" : "previous track", id = song.bundle
        Task {
            let r = await Shell.run("/usr/bin/osascript", ["-e", "tell application id \"\(id)\" to \(verb)"], timeout: 30)
            note = r?.status == 0 ? "" : L("macOS did not allow controlling \(song.app): System Settings › Privacy & Security › Automation.", "macOS hat die Steuerung von \(song.app) nicht erlaubt: Systemeinstellungen › Datenschutz & Sicherheit › Automation.")
        }
    }
}
