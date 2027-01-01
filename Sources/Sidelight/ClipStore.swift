import AppKit
import CryptoKit
import SidelightCore

/// Merkt sich, was kopiert wurde. Nur auf diesem Mac, nur nach dem Einschalten, nur für diesen Benutzer lesbar.
@MainActor
final class ClipStore: ObservableObject {
    @Published private(set) var history: ClipHistory
    @Published var query = ""
    @Published var on = UserDefaults.standard.bool(forKey: "clipsOn") {
        didSet {
            guard on != oldValue else { return }
            UserDefaults.standard.set(on, forKey: "clipsOn")
            watch()
        }
    }
    @Published var days = UserDefaults.standard.object(forKey: "clipsDays") as? Int ?? 7 {
        didSet { UserDefaults.standard.set(days, forKey: "clipsDays"); history.days = days; history.trim(now: Date()); save() }
    }
    @Published var limit = UserDefaults.standard.object(forKey: "clipsLimit") as? Int ?? 50 {
        didSet { UserDefaults.standard.set(limit, forKey: "clipsLimit"); history.limit = limit; history.trim(now: Date()); save() }
    }
    /// Kurz nach dem Klick: Häkchen an diesem Eintrag.
    @Published private(set) var copied: UUID?
    @Published var askClear = false
    @Published private(set) var problem = ""
    var onChange: () -> Void = {}
    /// Während Fake Sleep und Cleaning Mode nichts mitlesen.
    var paused = false

    private let folder: URL
    private var file: URL { folder.appendingPathComponent("verlauf.json") }
    private var timer: Timer?
    private var seen = NSPasteboard.general.changeCount
    private var thumbs: [String: NSImage] = [:]

    init(folder: URL = AppHome.folder.appendingPathComponent("Kopiert", isDirectory: true)) {
        self.folder = folder
        let d = UserDefaults.standard
        let clips = (try? Data(contentsOf: folder.appendingPathComponent("verlauf.json"))).flatMap { try? JSONDecoder().decode([Clip].self, from: $0) } ?? []
        history = ClipHistory(clips, limit: d.object(forKey: "clipsLimit") as? Int ?? 50, days: d.object(forKey: "clipsDays") as? Int ?? 7)
        history.trim(now: Date())
        if history.clips.count != clips.count { save() }
        watch()
    }

    private func watch() {
        timer?.invalidate(); timer = nil
        guard on else { return }
        // Was vor dem Einschalten kopiert wurde, bleibt draußen.
        seen = NSPasteboard.general.changeCount
        // macOS meldet Änderungen nicht von selbst. Der Zähler kostet fast nichts.
        let t = Timer(timeInterval: 0.6, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func check() {
        let board = NSPasteboard.general
        guard board.changeCount != seen else { return }
        seen = board.changeCount
        guard !paused else { return }
        let app = NSWorkspace.shared.frontmostApplication
        let types = board.types?.map(\.rawValue) ?? []
        guard !types.isEmpty, !ClipHistory.isSecret(types: types, app: app?.bundleIdentifier) else { return }
        if board.accessBehavior == .alwaysDeny { problem = L("macOS does not let MacKnife read the clipboard: System Settings › Privacy & Security.", "macOS lässt MacKnife die Zwischenablage nicht lesen: Systemeinstellungen › Datenschutz & Sicherheit."); return }
        problem = ""
        guard let clip = read(board, app?.localizedName) else { return }
        history.add(clip)
        save()
        onChange()
    }

    private func read(_ board: NSPasteboard, _ app: String?) -> Clip? {
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return Clip(date: Date(), kind: .files, text: urls.prefix(200).map(\.path).joined(separator: "\n"), app: app)
        }
        if let text = board.string(forType: .string), !text.isEmpty {
            guard text.utf8.count <= ClipHistory.maxText, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return Clip(date: Date(), kind: .text, text: text, app: app)
        }
        var png = board.data(forType: .png)
        if png == nil, let tiff = board.data(forType: .tiff), tiff.count < 100_000_000 { png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) }
        guard let png, png.count <= ClipHistory.maxImage else { return nil }
        let name = UUID().uuidString + ".png"
        prepareFolder()
        guard write(png, to: folder.appendingPathComponent(name)) else { return nil }
        return Clip(date: Date(), kind: .image, image: name, hash: SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined(), app: app)
    }

    // MARK: Benutzen

    func copy(_ clip: Clip) {
        let board = NSPasteboard.general
        switch clip.kind {
        case .text: board.clearContents(); board.setString(clip.text, forType: .string)
        case .files:
            let urls = clip.files.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
            guard !urls.isEmpty else { problem = L("These files no longer exist.", "Diese Dateien gibt es nicht mehr."); return }
            board.clearContents(); board.writeObjects(urls as [NSURL])
        case .image:
            guard let image = clip.image, let data = try? Data(contentsOf: folder.appendingPathComponent(image)) else { return }
            board.clearContents(); board.setData(data, forType: .png)
        }
        seen = board.changeCount
        problem = ""
        copied = clip.id
        Task { try? await Task.sleep(for: .seconds(1.2)); if copied == clip.id { copied = nil } }
    }
    func pin(_ c: Clip) { history.pin(c.id); save() }
    func remove(_ c: Clip) { history.remove(c.id); save() }
    func clear(keepPinned: Bool) { history.clear(keepPinned: keepPinned); save() }
    func thumbnail(_ clip: Clip) -> NSImage? {
        guard let name = clip.image else { return nil }
        if let t = thumbs[name] { return t }
        guard let source = CGImageSourceCreateWithURL(folder.appendingPathComponent(name) as CFURL, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 240] as CFDictionary) else { return nil }
        let image = NSImage(cgImage: small, size: NSSize(width: small.width / 2, height: small.height / 2))
        thumbs[name] = image
        return image
    }

    // MARK: Speichern

    private func prepareFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var place = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? place.setResourceValues(values)
    }
    private func write(_ data: Data, to url: URL) -> Bool {
        guard (try? data.write(to: url, options: .atomic)) != nil else { return false }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return true
    }
    private func save() {
        prepareFolder()
        if let data = try? JSONEncoder().encode(history.clips) { _ = write(data, to: file) }
        // Bilder, die zu keinem Eintrag mehr gehören, auch wirklich löschen.
        let used = Set(history.clips.compactMap(\.image))
        thumbs = thumbs.filter { used.contains($0.key) }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(".png") && !used.contains(name) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
