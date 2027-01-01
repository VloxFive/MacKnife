import Foundation

/// Womit umgewandelt wird. Die ersten sind Teil von macOS, die letzten beiden lädt man bei Bedarf.
public enum ConvertEngine: String, Sendable {
    case image, pdf, text, audio, video, table, data, archive, model, subtitle
    case ffmpeg, pandoc
    public var isDownload: Bool { self == .ffmpeg || self == .pandoc }
}

public struct ConvertTarget: Equatable, Sendable, Identifiable {
    public let ext: String, engine: ConvertEngine
    public var id: String { ext }
    public init(_ ext: String, _ engine: ConvertEngine) { self.ext = ext; self.engine = engine }
}

/// Welches Format in welches geht. Reine Tabelle: Was hier steht, muss `Converter` auch können.
public enum ConvertPlan {
    public enum Group: String, CaseIterable, Sendable {
        case image, audio, video, document, table, data, archive, model, subtitle
        public var title: String {
            switch self {
            case .image: return L("Images", "Bilder")
            case .audio: return "Audio"
            case .video: return "Video"
            case .document: return L("Documents and e-books", "Dokumente und E-Books")
            case .table: return L("Tables", "Tabellen")
            case .data: return L("Data", "Daten")
            case .archive: return L("Archives", "Archive")
            case .model: return L("3D models", "3D-Modelle")
            case .subtitle: return L("Subtitles", "Untertitel")
            }
        }
        public var symbol: String {
            switch self {
            case .image: return "photo"
            case .audio: return "waveform"
            case .video: return "film"
            case .document: return "doc.text"
            case .table: return "tablecells"
            case .data: return "curlybraces"
            case .archive: return "archivebox"
            case .model: return "cube"
            case .subtitle: return "captions.bubble"
            }
        }
    }

    // MARK: Eingabe

    static let raw: Set<String> = ["dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "sr2", "srf", "raf", "orf", "rw2", "pef", "raw", "rwl", "srw", "3fr", "fff", "iiq", "erf", "mos", "dcr", "mrw"]
    static let images: Set<String> = raw.union(["png", "jpg", "jpeg", "heic", "heif", "avif", "webp", "gif", "tiff", "tif", "bmp", "ico", "icns", "psd", "svg", "jp2", "jxl", "tga", "exr", "hdr", "dds", "ktx", "pbm", "pgm", "ppm"])
    /// Liest und schreibt macOS selbst.
    static let nativeAudio: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac", "ac3", "au", "m4b"]
    static let otherAudio: Set<String> = ["ogg", "oga", "opus", "wma", "amr", "ape", "wv", "mka", "dts", "mp2", "tta", "spx", "ra"]
    static let nativeVideo: Set<String> = ["mp4", "mov", "m4v"]
    static let otherVideo: Set<String> = ["mkv", "webm", "avi", "flv", "wmv", "mpg", "mpeg", "ts", "mts", "m2ts", "3gp", "ogv", "vob", "asf", "rm", "rmvb", "mxf", "f4v", "divx"]
    /// Öffnet `textutil`.
    static let nativeText: Set<String> = ["txt", "rtf", "rtfd", "html", "htm", "doc", "docx", "odt", "webarchive"]
    static let pandocText: Set<String> = ["md", "markdown", "epub", "tex", "latex", "rst", "org", "fb2", "ipynb", "pptx", "textile", "mediawiki", "wiki", "opml", "typ", "adoc", "man", "docbook"]
    static let tables: Set<String> = ["csv", "tsv", "xlsx"]
    static let dataFiles: Set<String> = ["json", "plist"]
    static let archives: Set<String> = ["zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "zst", "iso", "cab", "cpio", "lzh", "xar", "jar"]
    static let models: Set<String> = ["obj", "stl", "ply", "usd", "usda", "usdc", "usdz", "abc"]
    static let subtitles: Set<String> = ["srt", "vtt", "ass", "ssa", "sub"]

    public static func group(_ ext: String) -> Group? {
        switch ext.lowercased() {
        case let e where images.contains(e): return .image
        case let e where nativeAudio.contains(e) || otherAudio.contains(e): return .audio
        case let e where nativeVideo.contains(e) || otherVideo.contains(e): return .video
        case let e where nativeText.contains(e) || pandocText.contains(e) || e == "pdf": return .document
        case let e where tables.contains(e): return .table
        case let e where dataFiles.contains(e): return .data
        case let e where archives.contains(e): return .archive
        case let e where models.contains(e): return .model
        case let e where subtitles.contains(e): return .subtitle
        default: return nil
        }
    }
    public static var inputs: [String] {
        Array(images.union(nativeAudio).union(otherAudio).union(nativeVideo).union(otherVideo).union(nativeText).union(pandocText)
            .union(tables).union(dataFiles).union(archives).union(models).union(subtitles)).sorted() + ["pdf"]
    }

    // MARK: Ausgabe

    public static let imageOut = ["png", "jpg", "heic", "avif", "webp", "gif", "tiff", "bmp", "pdf", "ico", "icns", "jp2", "psd", "tga", "exr"]

    public static func targets(_ ext: String) -> [ConvertTarget] {
        let e = ext.lowercased()
        guard let group = group(e) else { return [] }
        let all: [ConvertTarget]
        switch group {
        case .image:
            all = imageOut.map { ConvertTarget($0, $0 == "webp" ? .ffmpeg : .image) }
        case .audio:
            let native = nativeAudio.contains(e)
            all = ["mp3"].map { ConvertTarget($0, .ffmpeg) } + ["m4a", "wav", "aiff", "flac", "caf"].map { ConvertTarget($0, native ? .audio : .ffmpeg) }
                + ["ogg", "opus", "aac", "ac3", "wma", "mka"].map { ConvertTarget($0, .ffmpeg) }
        case .video:
            let native = nativeVideo.contains(e)
            all = ["mp4", "mov"].map { ConvertTarget($0, native ? .video : .ffmpeg) } + ["mkv", "webm", "avi", "gif", "m4v", "mpg", "wmv", "flv", "ts", "ogv"].map { ConvertTarget($0, .ffmpeg) }
                + [ConvertTarget("m4a", native ? .video : .ffmpeg)] + ["mp3", "wav", "flac", "ogg"].map { ConvertTarget($0, .ffmpeg) }
        case .document where e == "pdf":
            all = ["png", "jpg", "tiff", "heic"].map { ConvertTarget($0, .pdf) } + ["txt", "docx", "rtf", "html", "odt"].map { ConvertTarget($0, .pdf) }
        case .document where nativeText.contains(e):
            all = ["pdf", "docx", "txt", "rtf", "html", "odt", "doc", "rtfd"].map { ConvertTarget($0, .text) }
                + (["html", "htm", "docx", "odt", "rtf"].contains(e) ? ["md", "epub", "tex", "rst", "org", "pptx", "typ"].map { ConvertTarget($0, .pandoc) } : [])
        case .document:
            all = ["pdf", "docx", "html", "md", "epub", "txt", "odt", "rtf", "pptx", "tex", "rst", "org", "ipynb", "typ"].map { ConvertTarget($0, .pandoc) }
        case .table:
            all = ["csv", "tsv", "xlsx", "json", "html"].map { ConvertTarget($0, .table) }
        case .data:
            all = ["json", "plist", "yaml", "csv"].map { ConvertTarget($0, .data) }
        case .archive:
            all = ["zip", "7z", "tar", "tar.gz", "tar.xz", "tar.bz2"].map { ConvertTarget($0, .archive) }
        case .model:
            all = ["obj", "stl", "ply", "usdz", "usda", "usdc"].map { ConvertTarget($0, .model) }
        case .subtitle:
            all = ["srt", "vtt"].map { ConvertTarget($0, ["srt", "vtt"].contains(e) ? .subtitle : .ffmpeg) } + [ConvertTarget("ass", .ffmpeg)]
        }
        return all.filter { !same($0.ext, e) }
    }
    static func same(_ a: String, _ b: String) -> Bool {
        let alias = ["jpeg": "jpg", "tif": "tiff", "aif": "aiff", "htm": "html", "markdown": "md", "latex": "tex", "mpeg": "mpg", "heif": "heic", "tgz": "tar.gz", "txz": "tar.xz", "tbz": "tar.bz2", "tbz2": "tar.bz2", "ssa": "ass"]
        return (alias[a] ?? a) == (alias[b] ?? b)
    }

    /// Formate, die alle gewählten Dateien können.
    public static func common(_ exts: [String]) -> [ConvertTarget] {
        guard let first = exts.first else { return [] }
        let others = exts.dropFirst().map { Set(targets($0).map(\.ext)) }
        return targets(first).filter { t in others.allSatisfy { $0.contains(t.ext) } }
    }

    /// Nie etwas überschreiben: „Bild.png“, „Bild 2.png“, …
    public static func freeName(_ base: String, _ ext: String, in folder: URL, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        var url = folder.appendingPathComponent(base + "." + ext), n = 2
        while exists(url) { url = folder.appendingPathComponent("\(base) \(n).\(ext)"); n += 1 }
        return url
    }

    public static func freeFolder(_ name: String, in folder: URL, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        var url = folder.appendingPathComponent(name), n = 2
        while exists(url) { url = folder.appendingPathComponent("\(name) \(n)"); n += 1 }
        return url
    }
    /// „foto.JPG“ → „jpg“, „daten.tar.gz“ → „tgz“.
    public static func ext(_ name: String) -> String {
        let lower = name.lowercased()
        for (long, short) in [(".tar.gz", "tgz"), (".tar.xz", "txz"), (".tar.bz2", "tbz2")] where lower.hasSuffix(long) { return short }
        return (lower as NSString).pathExtension
    }
    public static func base(_ name: String) -> String {
        for long in [".tar.gz", ".tar.xz", ".tar.bz2"] where name.lowercased().hasSuffix(long) { return String(name.dropLast(long.count)) }
        return (name as NSString).deletingPathExtension
    }

    // MARK: FFmpeg und Pandoc

    /// Nur Argumente, nie eine Shell: Dateinamen können so nichts auslösen.
    public static func ffmpeg(_ input: String, _ output: String, ext: String, hasVideo: Bool) -> [String] {
        var a = ["-hide_banner", "-nostdin", "-n", "-protocol_whitelist", "file,pipe", "-progress", "pipe:1", "-nostats", "-i", input]
        switch ext {
        case "mp4", "m4v", "mov": a += ["-map", "0:v:0?", "-map", "0:a?", "-c:v", "libx264", "-crf", "20", "-preset", "fast", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart"]
        case "mkv": a += ["-map", "0:v:0?", "-map", "0:a?", "-c:v", "libx264", "-crf", "20", "-preset", "fast", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "192k"]
        case "webm": a += ["-map", "0:v:0?", "-map", "0:a:0?", "-c:v", "libvpx-vp9", "-crf", "32", "-b:v", "0", "-row-mt", "1", "-c:a", "libopus", "-b:a", "128k"]
        case "avi": a += ["-c:v", "mpeg4", "-q:v", "4", "-c:a", "libmp3lame", "-q:a", "3"]
        case "wmv": a += ["-c:v", "wmv2", "-b:v", "4M", "-c:a", "wmav2", "-b:a", "192k"]
        case "flv": a += ["-c:v", "libx264", "-crf", "21", "-preset", "fast", "-pix_fmt", "yuv420p", "-c:a", "aac", "-ar", "44100"]
        case "mpg": a += ["-c:v", "mpeg2video", "-q:v", "4", "-c:a", "mp2", "-b:a", "192k"]
        case "ts": a += ["-c:v", "libx264", "-crf", "21", "-preset", "fast", "-pix_fmt", "yuv420p", "-c:a", "aac"]
        case "ogv": a += ["-c:v", "libtheora", "-q:v", "7", "-c:a", "libvorbis", "-q:a", "5"]
        case "gif": a += ["-filter_complex", "fps=12,scale='min(640,iw)':-2:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse", "-loop", "0"]
        case "webp": a += ["-frames:v", "1", "-c:v", "libwebp", "-quality", "88"]
        case "mp3": a += ["-vn", "-c:a", "libmp3lame", "-q:a", "2"]
        case "m4a", "aac": a += ["-vn", "-c:a", "aac", "-b:a", "256k"]
        case "ogg": a += ["-vn", "-c:a", "libvorbis", "-q:a", "6"]
        case "opus": a += ["-vn", "-c:a", "libopus", "-b:a", "160k"]
        case "flac": a += ["-vn", "-c:a", "flac"]
        case "wav": a += ["-vn", "-c:a", "pcm_s16le"]
        case "aiff": a += ["-vn", "-c:a", "pcm_s16be"]
        case "ac3": a += ["-vn", "-c:a", "ac3", "-b:a", "384k"]
        case "wma": a += ["-vn", "-c:a", "wmav2", "-b:a", "192k"]
        default: if hasVideo == false { a.append("-vn") }
        }
        return a + [output]
    }

    /// `--sandbox`: Ein Dokument darf keine anderen Dateien und keine Webadressen nachladen.
    public static func pandoc(_ input: String, _ output: String, from: String, to: String) -> [String] {
        let read = ["md": "markdown", "markdown": "markdown", "tex": "latex", "wiki": "mediawiki", "htm": "html", "typ": "typst", "adoc": "asciidoc"][from] ?? from
        let write = ["md": "gfm", "tex": "latex", "txt": "plain", "typ": "typst"][to] ?? to
        return ["--sandbox", "--standalone", "--from", read, "--to", write, "--output", output, "--", input]
    }

    /// Fortschritt aus `-progress`: `out_time_us=…`. Dauer aus der Meldung „Duration: 00:01:02.50“.
    public static func seconds(progress line: String) -> Double? {
        line.hasPrefix("out_time_us=") ? Double(line.dropFirst(12)).map { $0 / 1e6 } : nil
    }
    public static func duration(_ log: String) -> Double? {
        log.firstMatch(of: #/Duration: (\d+):(\d+):(\d+(?:\.\d+)?)/#).flatMap { m in
            guard let h = Double(m.1), let min = Double(m.2), let s = Double(m.3) else { return nil }
            return h * 3600 + min * 60 + s
        }
    }
}
