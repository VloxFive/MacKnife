import AppKit
import SidelightCore

// Als Plugin von Claude gestartet: nur durchreichen.
if CommandLine.arguments.contains("--mcp") { MCPSocket.bridge() }

// macOS und Sparkle richten sich nach dieser Einstellung. Vor allem anderen setzen, dann gilt sie schon für diesen Start.
UserDefaults.standard.set([AppLanguage.current.rawValue], forKey: "AppleLanguages")

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppController() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
