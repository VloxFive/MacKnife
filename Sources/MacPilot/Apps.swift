import AppKit

/// Installierte Apps, unter Datei- und lokalisiertem Namen (z. B. "notes" und "notizen").
struct AppCatalog {
    let urls: [String: URL]
    let names: [String: String]

    static func scan() -> AppCatalog {
        let fm = FileManager.default
        var urls: [String: URL] = [:], names: [String: String] = [:]
        let roots = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                     NSHomeDirectory() + "/Applications", "/System/Library/CoreServices/Finder.app",
                     "/System/Cryptexes/App/System/Applications"]
        for root in roots {
            let paths = root.hasSuffix(".app") ? [root] : ((try? fm.contentsOfDirectory(atPath: root)) ?? []).map { "\(root)/\($0)" }
            for path in paths where path.hasSuffix(".app") {
                let url = URL(fileURLWithPath: path)
                let file = url.deletingPathExtension().lastPathComponent
                let shown = fm.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
                for n in [file, shown] { urls[n.lowercased()] = url; names[n.lowercased()] = file }
            }
        }
        return AppCatalog(urls: urls, names: names)
    }

    func url(for name: String) -> URL? {
        let key = name.lowercased()
        return urls[key] ?? names.first { $0.value.lowercased() == key }.flatMap { urls[$0.key] }
    }
}
