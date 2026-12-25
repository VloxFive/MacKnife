import AppKit

// Als Plugin von Claude gestartet: nur durchreichen.
if CommandLine.arguments.contains("--mcp") { MCPSocket.bridge() }

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppController() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
