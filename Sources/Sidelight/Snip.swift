import Foundation
import ImageIO
import UniformTypeIdentifiers

enum Snip {
    /// Lässt einen Bereich markieren und liefert ihn als verkleinertes JPEG. Die Datei wird sofort gelöscht.
    static func capture() async -> String? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sidelight-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: file) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-i", "-x", "-t", "jpg", file.path]
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            process.terminationHandler = { _ in done.resume() }
            do { try process.run() } catch { process.terminationHandler = nil; done.resume() }
        }
        // Verkleinern: Die API braucht nicht mehr, und große Bilder bremsen.
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1568] as CFDictionary
        let out = NSMutableData()
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              let target = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(target) ? (out as Data).base64EncodedString() : nil
    }
}
