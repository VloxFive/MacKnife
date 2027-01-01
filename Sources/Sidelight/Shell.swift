import Foundation

/// Startet ein Programm ohne Shell. Dateinamen und Texte können so keine Befehle auslösen.
enum Shell {
    struct Result: Sendable { var status: Int32, output: Data, errors: String }

    private final class Box: @unchecked Sendable {
        let lock = NSLock()
        var out = Data(), err = Data(), pending = Data()
        func with<T>(_ body: (Box) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(self) }
    }
    private final class Running: @unchecked Sendable { let process = Process() }

    /// `until`: endet, sobald diese Zeile kam (für Programme, die sonst weiterlaufen). `onLine`: jede Zeile der Ausgabe.
    /// Ein Abbruch der Aufgabe beendet auch das Programm. nil: ließ sich nicht starten.
    static func run(_ binary: String, _ arguments: [String], environment: [String: String]? = nil, folder: URL? = nil, input: Data? = nil, timeout: Double? = nil,
                    until: (@Sendable (Data) -> Bool)? = nil, onLine: (@Sendable (String) -> Void)? = nil) async -> Result? {
        let running = Running(), box = Box(), p = running.process
        p.executableURL = URL(fileURLWithPath: binary)
        p.arguments = arguments
        p.currentDirectoryURL = folder ?? FileManager.default.temporaryDirectory
        if let environment { p.environment = environment }
        let out = Pipe(), err = Pipe(), feed = Pipe()
        p.standardOutput = out; p.standardError = err
        p.standardInput = input == nil ? FileHandle.nullDevice : feed
        return await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                let group = DispatchGroup()
                group.enter(); group.enter(); group.enter()
                p.terminationHandler = { _ in group.leave() }
                out.fileHandleForReading.readabilityHandler = { h in
                    let data = h.availableData
                    if data.isEmpty { h.readabilityHandler = nil; group.leave(); return }
                    let lines: [Data] = box.with { b in
                        b.out.append(data)
                        guard until != nil || onLine != nil else { return [] }
                        b.pending.append(data)
                        var found: [Data] = []
                        while let end = b.pending.firstIndex(of: 0x0A) {
                            found.append(Data(b.pending[b.pending.startIndex..<end]))
                            b.pending = Data(b.pending[b.pending.index(after: end)...])
                        }
                        return found
                    }
                    for line in lines {
                        onLine?(String(decoding: line, as: UTF8.self))
                        if until?(line) == true { running.process.terminate() }
                    }
                }
                err.fileHandleForReading.readabilityHandler = { h in
                    let data = h.availableData
                    if data.isEmpty { h.readabilityHandler = nil; group.leave(); return }
                    // Genug für eine Fehlermeldung, ohne bei langen Läufen den Speicher zu füllen.
                    box.with { if $0.err.count < 1_000_000 { $0.err.append(data) } }
                }
                do { try p.run() } catch {
                    out.fileHandleForReading.readabilityHandler = nil
                    err.fileHandleForReading.readabilityHandler = nil
                    p.terminationHandler = nil
                    return c.resume(returning: nil)
                }
                if let input {
                    signal(SIGPIPE, SIG_IGN)
                    try? feed.fileHandleForWriting.write(contentsOf: input)
                    // Mit `until` offen lassen: Manche Programme enden, sobald die Eingabe zu ist.
                    if until == nil { try? feed.fileHandleForWriting.close() }
                }
                if let timeout { DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if running.process.isRunning { running.process.terminate() } } }
                group.notify(queue: .global()) {
                    if until != nil { try? feed.fileHandleForWriting.close() }
                    c.resume(returning: box.with { Result(status: p.terminationStatus, output: $0.out, errors: String(decoding: $0.err, as: UTF8.self)) })
                }
            }
        } onCancel: { if running.process.isRunning { running.process.terminate() } }
    }
}
