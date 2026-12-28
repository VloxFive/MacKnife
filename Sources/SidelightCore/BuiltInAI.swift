import CryptoKit
import Foundation

/// Die KI, die Sidelight selbst lädt und startet. Quelle, Größe und Prüfsumme stehen fest im Code.
public struct BuiltInAI: Sendable {
    public struct File: Sendable {
        public let name: String, url: URL, size: Int64, sha256: String
        public init(name: String, url: URL, size: Int64, sha256: String) {
            self.name = name; self.url = url; self.size = size; self.sha256 = sha256
        }
    }
    public let title: String, maker: String, license: String, source: URL
    /// Name in der Schnittstelle.
    public let id: String
    public let model: File, vision: File, engine: File
    public let engineVersion: String
    /// Einstellungen für llama-server.
    public let arguments: [String]

    public static let standard = BuiltInAI(
        title: "Qwen 3.5 9B", maker: "Alibaba", license: "Apache 2.0", source: URL(string: "https://huggingface.co/unsloth/Qwen3.5-9B-GGUF")!, id: "qwen3.5-9b",
        model: File(name: "modell.gguf", url: URL(string: "https://huggingface.co/unsloth/Qwen3.5-9B-GGUF/resolve/3885219b6810b007914f3a7950a8d1b469d598a5/Qwen3.5-9B-Q4_K_M.gguf")!,
                     size: 5680522464, sha256: "03b74727a860a56338e042c4420bb3f04b2fec5734175f4cb9fa853daf52b7e8"),
        vision: File(name: "bilder.gguf", url: URL(string: "https://huggingface.co/unsloth/Qwen3.5-9B-GGUF/resolve/3885219b6810b007914f3a7950a8d1b469d598a5/mmproj-F16.gguf")!,
                     size: 918166080, sha256: "f70dc3509053962b0d0d3ee8a7eacebf5d60aa560cad78254ae8698516ae029f"),
        engine: File(name: "llama.tar.gz", url: URL(string: "https://github.com/ggml-org/llama.cpp/releases/download/b13745/llama-b13745-bin-macos-arm64.tar.gz")!,
                     size: 17927277, sha256: "baee27ebe8ab3154a9687c8c144a1661f340d0df2d501818086ab82204e095e4"),
        engineVersion: "b13745",
        arguments: ["-c", "16384", "-np", "1", "--jinja", "--reasoning-budget", "0"])

    public var memory: String { L("about 7 GB", "etwa 7 GB") }
    public var files: [File] { [engine, vision, model] }
    public var downloadSize: Int64 { files.reduce(0) { $0 + $1.size } }

    public static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Sidelight/KI", isDirectory: true)

    public static func gigabytes(_ bytes: Int64) -> String {
        String(format: "%.1f GB", locale: Locale(identifier: L("en_US", "de_DE")), Double(bytes) / 1e9)
    }
}

/// Lädt eine Datei stückweise in `name.part`. Nach Abbruch oder Neustart geht es dort weiter.
public final class Downloader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let file: BuiltInAI.File, part: URL, progress: @Sendable (Int64) -> Void
    private var handle: FileHandle?, written: Int64 = 0, failure: Error?
    private var done: CheckedContinuation<Void, Error>?

    private init(_ file: BuiltInAI.File, part: URL, progress: @escaping @Sendable (Int64) -> Void) {
        self.file = file; self.part = part; self.progress = progress
    }

    /// Fertig geprüfte Dateien werden nicht noch einmal geladen.
    public static func fetch(_ file: BuiltInAI.File, into folder: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let target = folder.appendingPathComponent(file.name), part = folder.appendingPathComponent(file.name + ".part")
        if size(target) == file.size { progress(file.size); return target }
        if size(part) > file.size { try FileManager.default.removeItem(at: part) }
        if size(part) < file.size { try await Downloader(file, part: part, progress: progress).run() }
        guard try await sha256(part) == file.sha256 else {
            try? FileManager.default.removeItem(at: part)
            throw LocalAIError(L("The downloaded file is damaged. Please download it again.", "Die geladene Datei ist beschädigt. Bitte noch einmal laden."))
        }
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: part, to: target)
        return target
    }

    public static func size(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    static func sha256(_ url: URL) async throws -> String {
        try await Task.detached {
            let h = try FileHandle(forReadingFrom: url)
            defer { try? h.close() }
            var hash = SHA256()
            while let data = try autoreleasepool(invoking: { try h.read(upToCount: 8 << 20) }), !data.isEmpty { hash.update(data: data) }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }

    private func run() async throws {
        if !FileManager.default.fileExists(atPath: part.path) { FileManager.default.createFile(atPath: part.path, contents: nil) }
        let handle = try FileHandle(forWritingTo: part)
        written = Int64(try handle.seekToEnd())
        self.handle = handle
        defer { try? handle.close() }
        var r = URLRequest(url: file.url)
        r.timeoutInterval = 60
        if written > 0 { r.setValue("bytes=\(written)-", forHTTPHeaderField: "Range") }
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: r)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done = $0; task.resume() }
        } onCancel: { task.cancel() }
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                           completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        do {
            // Ohne Teilantwort schickt der Server alles von vorn.
            if status == 200, written > 0 { try handle?.truncate(atOffset: 0); written = 0 }
            else if status != 200 && status != 206 { throw LocalAIError(L("Download failed (error \(status)).", "Download nicht möglich (Fehler \(status)).")) }
            completionHandler(.allow)
        } catch { failure = error; completionHandler(.cancel) }
    }
    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            try handle?.write(contentsOf: data)
            written += Int64(data.count)
            guard written <= file.size else { throw LocalAIError(L("The file is larger than expected.", "Die Datei ist größer als erwartet.")) }
            progress(written)
        } catch { failure = failure ?? error; dataTask.cancel() }
    }
    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let e = failure ?? error { done?.resume(throwing: e) } else { done?.resume() }
        done = nil
    }
}

public struct LocalAIError: LocalizedError {
    let text: String
    public init(_ text: String) { self.text = text }
    public var errorDescription: String? { text }
}
