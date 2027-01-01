import AppKit
import AVFoundation
import ModelIO
import PDFKit
import SceneKit
import SceneKit.ModelIO
import SidelightCore
import UniformTypeIdentifiers
import WebKit

/// FFmpeg oder Pandoc: einmal laden, prüfen, auspacken. Quelle, Größe und Prüfsumme stehen fest im Code.
@MainActor
final class ConvertTool: ObservableObject {
    let engine: ConvertEngine, title: String, file: BuiltInAI.File, license: String, source: URL
    @Published private(set) var ready = false
    /// nil: lädt gerade nicht.
    @Published private(set) var progress: Double?
    @Published private(set) var error = ""
    private var task: Task<Void, Never>?
    private let folder: URL
    /// Erst nach dem Auspacken umbenannt, damit nie eine halbe Datei startet.
    var binary: URL { folder.appendingPathComponent(file.name.replacingOccurrences(of: ".zip", with: "")) }

    init(_ engine: ConvertEngine, _ title: String, _ file: BuiltInAI.File, license: String, source: String) {
        self.engine = engine; self.title = title; self.file = file; self.license = license; self.source = URL(string: source)!
        folder = AppHome.folder.appendingPathComponent("Werkzeuge", isDirectory: true)
        ready = FileManager.default.isExecutableFile(atPath: binary.path)
    }
    static let ffmpeg = ConvertTool(.ffmpeg, "FFmpeg 9.1", .init(name: "ffmpeg-9.1.zip", url: URL(string: "https://ffmpeg.martin-riedl.de/download/macos/arm64/1795207104_9.1/ffmpeg.zip")!,
                                                                size: 28_623_086, sha256: "1f66e9a690a7f1c9e60b012379f8869c11818d1797f45b21dbb2f2564ba61ae1"), license: "GPL 3", source: "https://ffmpeg.martin-riedl.de/")
    static let pandoc = ConvertTool(.pandoc, "Pandoc 3.15", .init(name: "pandoc-3.15.zip", url: URL(string: "https://github.com/jgm/pandoc/releases/download/3.15/pandoc-3.15-arm64-macOS.zip")!,
                                                                 size: 46_507_246, sha256: "71b87dae3a842e217588afcc2a263562eed7e97c262b15793721d7a687f17903"), license: "GPL 2", source: "https://github.com/jgm/pandoc")
    static func of(_ engine: ConvertEngine) -> ConvertTool? { engine == .ffmpeg ? ffmpeg : engine == .pandoc ? pandoc : nil }

    func install() {
        guard task == nil, !ready else { return }
        error = ""; progress = 0
        task = Task {
            defer { task = nil; progress = nil }
            do {
                let manager = FileManager.default
                try manager.createDirectory(at: folder, withIntermediateDirectories: true)
                var place = folder, values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? place.setResourceValues(values)
                let size = Double(file.size)
                let zip = try await Downloader.fetch(file, into: folder) { bytes in Task { @MainActor in if self.progress != nil { self.progress = min(1, Double(bytes) / size) } } }
                let fresh = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
                defer { try? manager.removeItem(at: fresh); try? manager.removeItem(at: zip) }
                try manager.createDirectory(at: fresh, withIntermediateDirectories: true)
                guard await Shell.run("/usr/bin/ditto", ["-x", "-k", zip.path, fresh.path])?.status == 0 else { throw Failure(L("The download could not be unpacked.", "Der Download ließ sich nicht entpacken.")) }
                let name = engine.rawValue
                let found = manager.enumerator(at: fresh, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.first { $0.lastPathComponent == name && manager.isExecutableFile(atPath: $0.path) && !$0.hasDirectoryPath }
                guard let found else { throw Failure(L("The download does not contain \(title).", "Der Download enthält \(title) nicht.")) }
                try? manager.removeItem(at: binary)
                try manager.moveItem(at: found, to: binary)
                ready = true
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
    func cancel() { task?.cancel() }
    func remove() {
        try? FileManager.default.removeItem(at: binary)
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(file.name + ".part"))
        ready = FileManager.default.isExecutableFile(atPath: binary.path)
    }
}

/// Wandelt Dateien um. Das Original bleibt immer, nichts wird überschrieben.
@MainActor
final class Converter: ObservableObject {
    struct Item: Identifiable {
        enum State: Equatable { case waiting, working, done(URL), failed(String) }
        let id = UUID()
        let url: URL
        var state = State.waiting
        /// nil: unbekannt, dann läuft nur ein Kreis.
        var progress: Double?
        var ext: String { ConvertPlan.ext(url.lastPathComponent) }
        init(url: URL) { self.url = url }
    }
    @Published private(set) var items: [Item] = []
    @Published var target = ""
    /// nil: neben das Original.
    @Published var folder: URL?
    @Published private(set) var running = false
    @Published var hint = ""
    var onChange: () -> Void = {}
    var onEvent: (LogText) -> Void = { _ in }
    private var task: Task<Void, Never>?

    var targets: [ConvertTarget] { ConvertPlan.common(Array(Set(items.map(\.ext)))) }
    private func chosen(_ item: Item) -> ConvertTarget? { ConvertPlan.targets(item.ext).first { $0.ext == target } }
    /// Was vor dem Start noch geladen werden muss.
    var missingTools: [ConvertTool] {
        var tools = Set(items.compactMap { chosen($0)?.engine })
        // Alles außer HTML braucht auch auf dem Weg zur PDF-Datei Pandoc.
        return [ConvertTool.ffmpeg, .pandoc].filter { tools.remove($0.engine) != nil && !$0.ready }
    }
    var total: Double {
        guard !items.isEmpty else { return 0 }
        return items.reduce(0) { sum, i in
            switch i.state { case .done, .failed: return sum + 1; case .working: return sum + (i.progress ?? 0); case .waiting: return sum }
        } / Double(items.count)
    }

    func add(_ urls: [URL]) {
        guard !running else { return }
        // Fertige Dateien machen Platz für neue.
        if !items.isEmpty, items.allSatisfy({ if case .waiting = $0.state { return false }; return true }) { items = [] }
        var refused: [String] = []
        for url in urls where !items.contains(where: { $0.url == url }) {
            if ConvertPlan.targets(ConvertPlan.ext(url.lastPathComponent)).isEmpty { refused.append(url.lastPathComponent) } else { items.append(Item(url: url)) }
        }
        hint = refused.isEmpty ? "" : L("Not supported: ", "Nicht unterstützt: ") + refused.prefix(3).joined(separator: ", ") + (refused.count > 3 ? " …" : "")
        let possible = targets
        if !possible.contains(where: { $0.ext == target }) { target = possible.first?.ext ?? "" }
        if possible.isEmpty, items.count > 1 { hint = L("These files have no target format in common. Convert them separately.", "Diese Dateien haben kein gemeinsames Zielformat. Bitte getrennt umwandeln.") }
        onChange()
    }
    func remove(_ item: Item) { guard !running else { return }; items.removeAll { $0.id == item.id }; if !targets.contains(where: { $0.ext == target }) { target = targets.first?.ext ?? "" } }
    func clear() { guard !running else { return }; items = []; hint = "" }
    func choose() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true; p.canChooseDirectories = false
        NSApp.activate()
        if p.runModal() == .OK { add(p.urls) }
    }
    func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        NSApp.activate()
        if p.runModal() == .OK { folder = p.url }
    }
    func cancel() { task?.cancel() }

    func start() {
        guard !running, missingTools.isEmpty, !items.isEmpty else { return }
        running = true; hint = ""
        for i in items.indices { if case .done = items[i].state { continue }; items[i].state = .waiting; items[i].progress = nil }
        onChange()
        task = Task {
            for item in items where item.state == .waiting {
                if Task.isCancelled { break }
                guard let goal = chosen(item) else { continue }
                set(item.id) { $0.state = .working }
                do {
                    let made = try await convert(item, goal)
                    set(item.id) { $0.state = .done(made); $0.progress = 1 }
                    onEvent("file converted")
                } catch {
                    set(item.id) { $0.state = .failed(Task.isCancelled ? L("Canceled", "Abgebrochen") : error.localizedDescription) }
                    onEvent("conversion failed")
                }
                onChange()
            }
            running = false
            task = nil
            onChange()
        }
    }
    private func set(_ id: UUID, _ change: (inout Item) -> Void) { if let i = items.firstIndex(where: { $0.id == id }) { change(&items[i]) } }

    /// Schreibt erst in einen eigenen Ordner und verschiebt dann: Ein Abbruch hinterlässt keine halbe Datei.
    private func convert(_ item: Item, _ goal: ConvertTarget) async throws -> URL {
        let manager = FileManager.default
        let work = manager.temporaryDirectory.appendingPathComponent("macknife-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: work) }
        let base = ConvertPlan.base(item.url.lastPathComponent), to = folder ?? item.url.deletingLastPathComponent()
        let out = work.appendingPathComponent("out." + goal.ext)
        let made = try await ConvertEngines.run(item.url, item.ext, goal, out, work) { [weak self] p in Task { @MainActor in self?.set(item.id) { $0.progress = p } } }
        try Task.checkCancellation()
        // Mehrseitige PDF: ein Ordner voller Bilder.
        let isFolder = made.hasDirectoryPath && goal.ext != "rtfd"
        let final = isFolder ? ConvertPlan.freeFolder("\(base) \(goal.ext.uppercased())", in: to) : ConvertPlan.freeName(base, goal.ext, in: to)
        do { try manager.moveItem(at: made, to: final) } catch {
            throw Failure(L("Could not save to “\(to.lastPathComponent)”. Choose another folder.", "In „\(to.lastPathComponent)“ ließ sich nichts speichern. Bitte einen anderen Ordner wählen."))
        }
        return final
    }
}

/// Die Arbeit selbst. Gibt zurück, was entstanden ist: eine Datei oder einen Ordner.
enum ConvertEngines {
    typealias Progress = @Sendable (Double?) -> Void

    static func run(_ input: URL, _ ext: String, _ goal: ConvertTarget, _ out: URL, _ work: URL, _ progress: @escaping Progress) async throws -> URL {
        switch goal.engine {
        case .image: try await detached { try image(input, ext, goal.ext, out) }
        case .pdf: return try await pdf(input, goal.ext, out, work, progress)
        case .text: try await text(input, ext, goal.ext, out)
        case .audio: try await audio(input, goal.ext, out)
        case .video: try await video(input, goal.ext, out, progress)
        case .table: try await table(input, ext, goal.ext, out, work)
        case .data: try await detached { try data(input, ext, goal.ext, out) }
        case .archive: try await archive(input, ext, goal.ext, out, work)
        case .model: try await detached { try model(input, goal.ext, out) }
        case .subtitle:
            let all = try read(input)
            try (goal.ext == "vtt" ? Tables.vtt(fromSRT: all) : Tables.srt(fromVTT: all)).write(to: out, atomically: true, encoding: .utf8)
        case .ffmpeg: try await ffmpeg(input, ext, goal.ext, out, work, progress)
        case .pandoc: try await pandoc(input, ext, goal.ext, out, work)
        }
        guard FileManager.default.fileExists(atPath: out.path) else { throw failed }
        return out
    }
    private static var failed: Failure { Failure(L("This file could not be converted. It may be damaged or protected.", "Diese Datei ließ sich nicht umwandeln. Vielleicht ist sie beschädigt oder geschützt.")) }
    private static func detached(_ work: @escaping @Sendable () throws -> Void) async throws { try await Task.detached(priority: .userInitiated, operation: work).value }
    private static func check(_ r: Shell.Result?) throws {
        try Task.checkCancellation()
        guard let r, r.status == 0 else { throw failed }
    }
    private static func read(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        if let s = String(data: data, encoding: .utf8) { return s }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]), let s = String(data: data, encoding: .utf16) { return s }
        return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    // MARK: Bilder

    private static func type(_ ext: String) -> CFString {
        ["jpg": "public.jpeg", "ico": "com.microsoft.ico", "icns": "com.apple.icns", "psd": "com.adobe.photoshop-image", "avif": "public.avif", "tga": "com.truevision.tga-image", "exr": "com.ilm.openexr-image",
         "jp2": "public.jpeg-2000", "bmp": "com.microsoft.bmp", "heic": "public.heic"][ext].map { $0 as CFString } ?? (UTType(filenameExtension: ext)?.identifier ?? "public.png") as CFString
    }
    private static func image(_ input: URL, _ ext: String, _ to: String, _ out: URL) throws {
        var pages: [(CGImage, [CFString: Any])] = []
        if ext == "svg" {
            guard let svg = NSImage(contentsOf: input), svg.size.width > 0 else { throw failed }
            // Vektoren haben keine Pixel: groß genug zeichnen.
            let scale = max(1, 2048 / max(svg.size.width, svg.size.height)), size = NSSize(width: svg.size.width * scale, height: svg.size.height * scale)
            guard let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw failed }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            svg.draw(in: NSRect(origin: .zero, size: size))
            NSGraphicsContext.restoreGraphicsState()
            if let i = c.makeImage() { pages = [(i, [:])] }
        } else {
            guard let source = CGImageSourceCreateWithURL(input as CFURL, nil) else { throw failed }
            // Mehrere Bilder behalten nur Formate, die das können. Sonst zählt das größte (z. B. bei Icons).
            let count = CGImageSourceGetCount(source), all = ["gif", "tiff", "pdf"].contains(to) && !["icns", "ico"].contains(ext)
            let indexes = all ? Array(0..<count) : [(0..<count).max { width(source, $0) < width(source, $1) } ?? 0]
            for i in indexes {
                let about = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any] ?? [:]
                let side = max(about[kCGImagePropertyPixelWidth] as? Int ?? 0, about[kCGImagePropertyPixelHeight] as? Int ?? 0)
                // Über die Vorschau-Funktion, weil sie Drehung und RAW gleich mit erledigt.
                guard side > 0, let image = CGImageSourceCreateThumbnailAtIndex(source, i, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                                            kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary) else { throw failed }
                var keep: [CFString: Any] = [:]
                if to == "gif" {
                    let gif = about[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                    keep[kCGImagePropertyGIFDictionary] = [kCGImagePropertyGIFDelayTime: gif?[kCGImagePropertyGIFUnclampedDelayTime] ?? gif?[kCGImagePropertyGIFDelayTime] ?? 0.1]
                }
                pages.append((image, keep))
            }
        }
        guard !pages.isEmpty else { throw failed }
        if to == "pdf" {
            guard let c = CGContext(out as CFURL, mediaBox: nil, nil) else { throw failed }
            for (image, _) in pages {
                var box = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                // Höchstens doppelt so groß wie A4, sonst sind Fotos im PDF meterbreit.
                let scale = min(1, 1684 / max(box.width, box.height))
                box = box.applying(CGAffineTransform(scaleX: scale, y: scale))
                c.beginPage(mediaBox: &box); c.draw(image, in: box); c.endPage()
            }
            c.closePDF()
            return
        }
        if to == "ico" || to == "icns" { pages = try icons(pages[0].0, to == "ico" ? [16, 32, 48, 256] : [16, 32, 128, 256, 512, 1024]).map { ($0, [:]) } }
        if ["jpg", "bmp", "heic"].contains(to), to != "heic" { pages = try pages.map { (try flat($0.0), $0.1) } }
        guard let d = CGImageDestinationCreateWithURL(out as CFURL, type(to), pages.count, nil) else { throw failed }
        if to == "gif" { CGImageDestinationSetProperties(d, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary) }
        for (image, keep) in pages { CGImageDestinationAddImage(d, image, keep.merging([kCGImageDestinationLossyCompressionQuality: 0.9]) { a, _ in a } as CFDictionary) }
        guard CGImageDestinationFinalize(d) else { throw failed }
    }
    private static func width(_ s: CGImageSource, _ i: Int) -> Int { (CGImageSourceCopyPropertiesAtIndex(s, i, nil) as? [CFString: Any])?[kCGImagePropertyPixelWidth] as? Int ?? 0 }
    /// Ohne Durchsichtigkeit: Was durchsichtig war, wird weiß statt schwarz.
    private static func flat(_ image: CGImage) throws -> CGImage {
        guard let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw failed }
        let box = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); c.fill(box); c.draw(image, in: box)
        guard let r = c.makeImage() else { throw failed }
        return r
    }
    /// Icons sind quadratisch und haben feste Größen.
    private static func icons(_ image: CGImage, _ sizes: [Int]) throws -> [CGImage] {
        let side = max(image.width, image.height)
        return try sizes.filter { $0 <= max(side, sizes[0]) }.map { s in
            guard let c = CGContext(data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw failed }
            c.interpolationQuality = .high
            let f = CGFloat(s) / CGFloat(side), w = CGFloat(image.width) * f, h = CGFloat(image.height) * f
            c.draw(image, in: CGRect(x: (CGFloat(s) - w) / 2, y: (CGFloat(s) - h) / 2, width: w, height: h))
            guard let r = c.makeImage() else { throw failed }
            return r
        }
    }

    // MARK: PDF und Text

    private static func pdf(_ input: URL, _ to: String, _ out: URL, _ work: URL, _ progress: @escaping Progress) async throws -> URL {
        guard let doc = PDFDocument(url: input) else { throw failed }
        guard !doc.isLocked else { throw Failure(L("This PDF is protected with a password.", "Diese PDF-Datei ist mit einem Passwort geschützt.")) }
        if ["png", "jpg", "tiff", "heic"].contains(to) {
            let folder = work.appendingPathComponent("seiten", isDirectory: true), name = ConvertPlan.base(input.lastPathComponent)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let count = doc.pageCount
            guard count > 0 else { throw failed }
            for i in 0..<count {
                try Task.checkCancellation()
                guard let page = doc.page(at: i)?.pageRef else { continue }
                let box = page.getBoxRect(.cropBox), turned = page.rotationAngle % 180 != 0
                // 200 dpi, bei sehr großen Seiten weniger.
                let scale = min(200 / 72, 8000 / max(box.width, box.height)), w = Int((turned ? box.height : box.width) * scale), h = Int((turned ? box.width : box.height) * scale)
                guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw failed }
                c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
                c.scaleBy(x: scale, y: scale)
                c.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(x: 0, y: 0, width: CGFloat(w) / scale, height: CGFloat(h) / scale), rotate: 0, preserveAspectRatio: true))
                c.drawPDFPage(page)
                let file = count == 1 ? out : folder.appendingPathComponent("\(name) \(String(format: "%0\(String(count).count)d", i + 1)).\(to)")
                guard let image = c.makeImage(), let d = CGImageDestinationCreateWithURL(file as CFURL, type(to), 1, nil) else { throw failed }
                CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.9, kCGImagePropertyDPIWidth: 200, kCGImagePropertyDPIHeight: 200] as CFDictionary)
                guard CGImageDestinationFinalize(d) else { throw failed }
                progress(Double(i + 1) / Double(count))
                await Task.yield()
            }
            return count == 1 ? out : folder
        }
        // Eine PDF-Datei kennt nur Buchstaben an Positionen. Übernommen wird der Text, nicht das Layout.
        let all = NSMutableAttributedString()
        for i in 0..<doc.pageCount { if let s = doc.page(at: i)?.attributedString { all.append(s); all.append(NSAttributedString(string: "\n")) } }
        guard all.string.contains(where: { !$0.isWhitespace }) else { throw Failure(L("This PDF contains no text, only images (for example a scan).", "Diese PDF-Datei enthält keinen Text, nur Bilder (z. B. ein Scan).")) }
        if to == "txt" { try all.string.write(to: out, atomically: true, encoding: .utf8); return out }
        let rtf = work.appendingPathComponent("text.rtf")
        try all.data(from: NSRange(location: 0, length: all.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]).write(to: rtf)
        if to == "rtf" { return rtf }
        try check(await Shell.run("/usr/bin/textutil", ["-convert", to, "-output", out.path, rtf.path]))
        return out
    }

    private static func text(_ input: URL, _ ext: String, _ to: String, _ out: URL) async throws {
        // Ohne Angabe liest macOS Text als Latin-1, aus Umlauten würde Zeichensalat.
        let isUTF8 = ["html", "htm", "txt"].contains(ext) && (try? Data(contentsOf: input)).flatMap { String(data: $0, encoding: .utf8) } != nil
        guard to == "pdf" else { return try check(await Shell.run("/usr/bin/textutil", ["-convert", to] + (isUTF8 ? ["-inputencoding", "UTF-8"] : []) + ["-output", out.path, input.path])) }
        if ["html", "htm"].contains(ext) { return try await PagePrinter.pdf(from: input, to: out) }
        guard let text = try? NSAttributedString(url: input, options: isUTF8 ? [.characterEncoding: String.Encoding.utf8.rawValue] : [:], documentAttributes: nil) else { throw failed }
        try await printText(text, out)
    }
    @MainActor private static func printText(_ text: NSAttributedString, _ out: URL) throws {
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 595, height: 842)
        info.leftMargin = 56; info.rightMargin = 56; info.topMargin = 56; info.bottomMargin = 56
        info.isHorizontallyCentered = false; info.isVerticallyCentered = false
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = out
        // Niedrig anfangen: Die Ansicht wächst mit dem Text. Genau seitenhoch gäbe eine leere zweite Seite.
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 595 - 112, height: 10))
        view.textContainerInset = .zero
        view.appearance = NSAppearance(named: .aqua)
        view.textStorage?.setAttributedString(text)
        view.sizeToFit()
        let job = NSPrintOperation(view: view, printInfo: info)
        job.showsPrintPanel = false; job.showsProgressPanel = false
        guard job.run() else { throw failed }
    }

    // MARK: Ton und Video

    private static func audio(_ input: URL, _ to: String, _ out: URL) async throws {
        let how = ["m4a": ["-f", "m4af", "-d", "aac", "-b", "256000", "-q", "127"], "wav": ["-f", "WAVE", "-d", "LEI16"], "aiff": ["-f", "AIFF", "-d", "BEI16"],
                   "flac": ["-f", "flac", "-d", "flac"], "caf": ["-f", "caff", "-d", "LEI16"]][to] ?? []
        if await Shell.run("/usr/bin/afconvert", how + [input.path, out.path])?.status == 0 { return }
        try Task.checkCancellation()
        // Die hohe Datenrate passt nicht zu jeder Aufnahme, z. B. nicht zu Sprache in Mono. Dann wählt macOS selbst.
        try check(await Shell.run("/usr/bin/afconvert", Array(how.prefix(4)) + [input.path, out.path]))
    }
    private static func video(_ input: URL, _ to: String, _ out: URL, _ progress: @escaping Progress) async throws {
        let asset = AVURLAsset(url: input)
        let preset = to == "m4a" ? AVAssetExportPresetAppleM4A : AVAssetExportPresetHighestQuality
        guard let export = AVAssetExportSession(asset: asset, presetName: preset) else { throw failed }
        let watch = Task { for await state in export.states(updateInterval: 0.5) { if case .exporting(let p) = state { progress(p.fractionCompleted) } } }
        defer { watch.cancel() }
        do { try await export.export(to: out, as: to == "m4a" ? .m4a : to == "mov" ? .mov : .mp4) } catch { try Task.checkCancellation(); throw failed }
    }
    private static func ffmpeg(_ input: URL, _ ext: String, _ to: String, _ out: URL, _ work: URL, _ progress: @escaping Progress) async throws {
        let binary = await ConvertTool.ffmpeg.binary.path
        var source = input
        // HEIC, RAW und SVG liest FFmpeg nicht oder falsch: erst mit macOS zu PNG.
        if ConvertPlan.group(ext) == .image, !["png", "jpg", "jpeg", "gif"].contains(ext) {
            source = work.appendingPathComponent("quelle.png")
            try await detached { [source] in try image(input, ext, "png", source) }
        }
        final class Length: @unchecked Sendable { var seconds = 0.0 }
        let length = Length()
        if let d = try? await AVURLAsset(url: input).load(.duration).seconds, d.isFinite, d > 0 { length.seconds = d }
        else if let about = await Shell.run(binary, ["-hide_banner", "-nostdin", "-protocol_whitelist", "file,pipe", "-i", source.path], timeout: 20) { length.seconds = ConvertPlan.duration(about.errors) ?? 0 }
        let r = await Shell.run(binary, ConvertPlan.ffmpeg(source.path, out.path, ext: to, hasVideo: ConvertPlan.group(ext) == .video), onLine: { line in
            if length.seconds > 0, let s = ConvertPlan.seconds(progress: line) { progress(max(0, min(1, s / length.seconds))) }
        })
        try check(r)
    }
    private static func pandoc(_ input: URL, _ ext: String, _ to: String, _ out: URL, _ work: URL) async throws {
        let binary = await ConvertTool.pandoc.binary.path
        guard to == "pdf" else { return try check(await Shell.run(binary, ConvertPlan.pandoc(input.path, out.path, from: ext, to: to))) }
        // Für PDF bräuchte Pandoc ein ganzes LaTeX. Über HTML geht es mit dem, was macOS kann.
        let page = work.appendingPathComponent("seite.html")
        try check(await Shell.run(binary, ConvertPlan.pandoc(input.path, page.path, from: ext, to: "html")))
        try await PagePrinter.pdf(from: page, to: out)
    }

    // MARK: Tabellen, Daten, Archive, 3D

    private static func table(_ input: URL, _ ext: String, _ to: String, _ out: URL, _ work: URL) async throws {
        let rows: [[String]]
        if ext == "xlsx" {
            let parts = await Shell.run("/usr/bin/unzip", ["-Z1", input.path])
            let names = String(decoding: parts?.output ?? Data(), as: UTF8.self).components(separatedBy: "\n")
            guard let first = names.filter({ $0.hasPrefix("xl/worksheets/sheet") }).sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }).first,
                  let sheet = await Shell.run("/usr/bin/unzip", ["-p", input.path, first]), sheet.status == 0 else { throw failed }
            let strings = names.contains("xl/sharedStrings.xml") ? await Shell.run("/usr/bin/unzip", ["-p", input.path, "xl/sharedStrings.xml"])?.output : nil
            rows = Tables.readXLSX(sheet: sheet.output, strings: strings)
        } else {
            let all = try read(input)
            rows = Tables.parse(all, separator: ext == "tsv" ? "\t" : Tables.separator(all))
        }
        guard !rows.isEmpty else { throw failed }
        switch to {
        case "xlsx": try await writeXLSX(rows, out, work)
        case "json": try Tables.json(rows).write(to: out, atomically: true, encoding: .utf8)
        case "html": try Tables.html(rows, title: ConvertPlan.base(input.lastPathComponent)).write(to: out, atomically: true, encoding: .utf8)
        default: try Tables.write(rows, separator: to == "tsv" ? "\t" : ",").write(to: out, atomically: true, encoding: .utf8)
        }
    }
    private static func writeXLSX(_ rows: [[String]], _ out: URL, _ work: URL) async throws {
        let folder = work.appendingPathComponent("xlsx", isDirectory: true)
        let parts = Tables.xlsx(rows)
        for part in parts {
            let url = folder.appendingPathComponent(part.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try part.text.write(to: url, atomically: true, encoding: .utf8)
        }
        // „-X“: ohne Zusatzdaten von macOS. Die Liste der Inhalte muss zuerst stehen.
        try check(await Shell.run("/usr/bin/zip", ["-X", "-q", out.path] + parts.map { $0.path.replacingOccurrences(of: "[", with: "\\[") }, folder: folder))
    }
    private static func data(_ input: URL, _ ext: String, _ to: String, _ out: URL) throws {
        let raw = try Data(contentsOf: input)
        let value: Any
        do { value = ext == "plist" ? try PropertyListSerialization.propertyList(from: raw, format: nil) : try JSONSerialization.jsonObject(with: raw, options: [.fragmentsAllowed, .json5Allowed]) } catch { throw failed }
        switch to {
        case "json": try JSONSerialization.data(withJSONObject: Tables.plain(value), options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]).write(to: out)
        case "plist":
            let clean = Tables.withoutNull(value)
            guard PropertyListSerialization.propertyList(clean, isValidFor: .xml) else { throw failed }
            try PropertyListSerialization.data(fromPropertyList: clean, format: .xml, options: 0).write(to: out)
        case "yaml": try Tables.yaml(value).write(to: out, atomically: true, encoding: .utf8)
        default:
            guard let rows = Tables.rows(Tables.plain(value)) else { throw Failure(L("Only a list of entries can become a table.", "Nur eine Liste von Einträgen lässt sich als Tabelle speichern.")) }
            try Tables.write(rows, separator: ",").write(to: out, atomically: true, encoding: .utf8)
        }
    }
    private static func archive(_ input: URL, _ ext: String, _ to: String, _ out: URL, _ work: URL) async throws {
        let folder = work.appendingPathComponent("inhalt", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // bsdtar lehnt beim Auspacken Pfade nach draußen und Umwege über Verknüpfungen ab. Eigene Rechte zählen, nicht die aus dem Archiv.
        let r = await Shell.run("/usr/bin/tar", ["-xf", input.path, "-C", folder.path, "--no-same-owner", "--no-same-permissions"])
        try Task.checkCancellation()
        if r?.status != 0 {
            // Eine einzelne gepackte Datei, z. B. „notizen.txt.gz“.
            guard let tool = ["gz": "/usr/bin/gunzip", "bz2": "/usr/bin/bunzip2"][ext], let one = await Shell.run(tool, ["-c", input.path]), one.status == 0 else {
                throw Failure(L("This archive could not be opened. It may be damaged or need a password.", "Dieses Archiv ließ sich nicht öffnen. Vielleicht ist es beschädigt oder braucht ein Passwort."))
            }
            try one.output.write(to: folder.appendingPathComponent(ConvertPlan.base(input.lastPathComponent)))
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        guard !names.isEmpty else { throw failed }
        let how = ["zip": ["--format", "zip"], "7z": ["--format", "7zip"], "tar": [], "tar.gz": ["-z"], "tar.xz": ["-J"], "tar.bz2": ["-j"]][to] ?? []
        // COPYFILE_DISABLE: keine „._“-Dateien für andere Systeme.
        try check(await Shell.run("/usr/bin/tar", ["-c"] + how + ["-f", out.path, "-C", folder.path, "--"] + names, environment: ["COPYFILE_DISABLE": "1", "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]))
    }
    private static func model(_ input: URL, _ to: String, _ out: URL) throws {
        let asset = MDLAsset(url: input)
        guard asset.count > 0 else { throw failed }
        if to == "usdz" {
            asset.loadTextures()
            guard SCNScene(mdlAsset: asset).write(to: out, options: nil, delegate: nil, progressHandler: nil) else { throw failed }
        } else { do { try asset.export(to: out) } catch { throw failed } }
    }
}

/// Druckt eine HTML-Datei in eine PDF-Datei. Ohne Skripte und ohne Internet: Ein Dokument darf nichts nachladen.
@MainActor
private final class PagePrinter: NSObject, WKNavigationDelegate {
    private var wait: CheckedContinuation<Bool, Never>?
    static func pdf(from page: URL, to out: URL) async throws {
        let printer = PagePrinter()
        let block = "[" + ["^https?://", "^wss?://", "^ftp://"].map { "{\"trigger\":{\"url-filter\":\"\($0)\"},\"action\":{\"type\":\"block\"}}" }.joined(separator: ",") + "]"
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        setup.defaultWebpagePreferences.allowsContentJavaScript = false
        guard let rules = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "offline", encodedContentRuleList: block) else { throw Failure("") }
        setup.userContentController.add(rules)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 595, height: 842), configuration: setup)
        web.appearance = NSAppearance(named: .aqua)
        web.navigationDelegate = printer
        // Der Druck braucht ein Fenster, sichtbar muss es nicht sein.
        let window = NSWindow(contentRect: web.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        let ok = await withCheckedContinuation { c in
            printer.wait = c
            if let data = try? Data(contentsOf: page), let text = String(data: data, encoding: .utf8), !text.prefix(4000).localizedCaseInsensitiveContains("charset") {
                web.load(data, mimeType: "text/html", characterEncodingName: "utf-8", baseURL: page.deletingLastPathComponent())
            } else { web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent()) }
        }
        guard ok else { throw Failure(L("The page could not be loaded.", "Die Seite ließ sich nicht laden.")) }
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 595, height: 842)
        info.leftMargin = 42; info.rightMargin = 42; info.topMargin = 42; info.bottomMargin = 42
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = out
        let job = web.printOperation(with: info)
        job.showsPrintPanel = false; job.showsProgressPanel = false
        job.view?.frame = web.bounds
        // `run()` hängt bei WebKit, deshalb über das Fenster.
        let printed = await withCheckedContinuation { c in
            printer.wait = c
            job.runModal(for: window, delegate: printer, didRun: #selector(done(_:success:context:)), contextInfo: nil)
        }
        window.close()
        guard printed else { throw Failure(L("The PDF could not be created.", "Die PDF-Datei ließ sich nicht erstellen.")) }
    }
    private func finish(_ ok: Bool) { wait?.resume(returning: ok); wait = nil }
    @objc private func done(_ job: NSPrintOperation, success: Bool, context: UnsafeMutableRawPointer?) { finish(success) }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { finish(true) }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { finish(false) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { finish(false) }
}
