import AppKit
import SidelightCore

struct AppEntry {
    let names: [AppLanguage: String], file: String, path: String
    var title: String { names[.current] ?? file }
}

/// Installierte Apps, unter Dateinamen sowie englischem und deutschem Namen (z. B. "notes" und "notizen").
struct AppCatalog {
    let urls: [String: URL]
    let names: [String: String]
    /// Für die Vorschläge: jede App einmal, alphabetisch.
    let apps: [AppEntry]

    static func scan() -> AppCatalog {
        let fm = FileManager.default
        var urls: [String: URL] = [:], names: [String: String] = [:]
        let roots = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                     NSHomeDirectory() + "/Applications", "/System/Library/CoreServices/Finder.app",
                     "/System/Cryptexes/App/System/Applications"]
        var found: [String: AppEntry] = [:]
        for root in roots {
            let paths = root.hasSuffix(".app") ? [root] : ((try? fm.contentsOfDirectory(atPath: root)) ?? []).map { "\(root)/\($0)" }
            for path in paths where path.hasSuffix(".app") {
                let url = URL(fileURLWithPath: path)
                let file = url.deletingPathExtension().lastPathComponent
                let shown = fm.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
                let localized = Self.localizedNames(url)
                let all = Dictionary(uniqueKeysWithValues: AppLanguage.allCases.map { ($0, localized[$0] ?? shown) })
                found[file.lowercased()] = AppEntry(names: all, file: file, path: path)
                for n in [file, shown] + all.values { urls[n.lowercased()] = url; names[n.lowercased()] = file }
            }
        }
        return AppCatalog(urls: urls, names: names,
                          apps: found.values.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
    }

    /// Systemapps haben eine gemeinsame Tabelle für alle Sprachen, andere Apps einen Ordner je Sprache.
    private static func localizedNames(_ app: URL) -> [AppLanguage: String] {
        let resources = app.appendingPathComponent("Contents/Resources")
        let table = NSDictionary(contentsOf: resources.appendingPathComponent("InfoPlist.loctable"))
        var out: [AppLanguage: String] = [:]
        for language in AppLanguage.allCases {
            let texts = table?[language.rawValue] as? NSDictionary
                ?? NSDictionary(contentsOf: resources.appendingPathComponent("\(language.rawValue).lproj/InfoPlist.strings"))
            if let name = (texts?["CFBundleDisplayName"] ?? texts?["CFBundleName"]) as? String, !name.isEmpty { out[language] = name }
        }
        return out
    }

    func url(for name: String) -> URL? {
        let key = name.lowercased()
        return urls[key] ?? names.first { $0.value.lowercased() == key }.flatMap { urls[$0.key] }
    }
}
