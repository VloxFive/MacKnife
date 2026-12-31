import Foundation
import SidelightCore

/// Unix-Socket nur für den eigenen Benutzer. Kein Netzwerk-Port.
enum MCPSocket {
    static let path = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Sidelight/mcp.sock").path

    private static func withAddress(_ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: a.sun_path) else { return -1 }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    static func writeAll(_ fd: Int32, _ data: Data) {
        data.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let n = write(fd, raw.baseAddress! + sent, raw.count - sent)
                if n <= 0 { return }
                sent += n
            }
        }
    }

    // MARK: - Brücke (`Sidelight --mcp`): reicht stdin/stdout an die laufende App durch

    /// Die App führt aus, nicht dieser Prozess: Nur sie hat die Berechtigungen.
    static func bridge() -> Never {
        signal(SIGPIPE, SIG_IGN)
        // Nach einem Fehlschlag ist ein Socket unbrauchbar: je Versuch ein neuer.
        func attempt() -> Int32? {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            if withAddress({ connect(fd, $0, $1) }) == 0 { return fd }
            close(fd)
            return nil
        }
        var found = attempt()
        if found == nil {
            let open = Process()
            open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            open.arguments = ["-g", Bundle.main.bundlePath]
            open.standardOutput = FileHandle.standardError
            try? open.run()
            for _ in 0..<50 where found == nil {
                usleep(100_000)
                found = attempt()
            }
        }
        guard let fd = found else {
            FileHandle.standardError.write(Data("Sidelight cannot be reached.\n".utf8))
            exit(1)
        }
        // Von Sidelight selbst gestartet: erst sagen, zu welchem Auftrag die Verbindung gehört.
        if let token = ProcessInfo.processInfo.environment["SIDELIGHT_JOB"] { writeAll(fd, MCP.jobLine(token)) }
        func pump(from: Int32, to: Int32) {
            var buffer = [UInt8](repeating: 0, count: 65536)
            while true {
                let n = read(from, &buffer, buffer.count)
                if n <= 0 { return }
                writeAll(to, Data(buffer[0..<n]))
            }
        }
        // stdin zu heißt: Claude ist fertig. Die App bricht dann beim Trennen ab.
        Thread.detachNewThread { pump(from: 0, to: fd); exit(0) }
        pump(from: fd, to: 1)
        exit(0)
    }

    // MARK: - Server in der App

    /// Eine Verbindung = eine Claude-Sitzung. Schreiben und Schließen nur auf dem Hauptthread.
    @MainActor
    final class Connection {
        private let fd: Int32
        private var closed = false
        nonisolated init(fd: Int32) { self.fd = fd }
        func send(_ message: JSON) {
            guard !closed, var data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else { return }
            data.append(0x0A)
            writeAll(fd, data)
        }
        func finish() { closed = true; close(fd) }
    }

    static func serve(onLine: @escaping @MainActor (Connection, Data) -> Void, onClose: @escaping @MainActor (Connection) -> Void) -> Bool {
        unlink(path)
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        let old = umask(0o177)
        let bound = withAddress { bind(server, $0, $1) }
        umask(old)
        guard bound == 0, listen(server, 4) == 0 else { close(server); return false }
        Thread.detachNewThread {
            while true {
                let fd = accept(server, nil, nil)
                if fd < 0 { usleep(100_000); continue }
                var uid: uid_t = 0, gid: gid_t = 0
                guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { close(fd); continue }
                var on: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                let connection = Connection(fd: fd)
                Thread.detachNewThread { receive(fd, connection, onLine, onClose) }
            }
        }
        return true
    }

    private static func receive(_ fd: Int32, _ connection: Connection, _ onLine: @escaping @MainActor (Connection, Data) -> Void,
                                _ onClose: @escaping @MainActor (Connection) -> Void) {
        var pending = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while pending.count < 1_000_000 {
            let n = read(fd, &buffer, buffer.count)
            if n <= 0 { break }
            pending.append(contentsOf: buffer[0..<n])
            while let end = pending.firstIndex(of: 0x0A) {
                let line = Data(pending[pending.startIndex..<end])
                pending = Data(pending[pending.index(after: end)...])
                DispatchQueue.main.async { MainActor.assumeIsolated { onLine(connection, line) } }
            }
        }
        DispatchQueue.main.async { MainActor.assumeIsolated { onClose(connection); connection.finish() } }
    }
}
