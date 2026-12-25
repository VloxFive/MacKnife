import AppKit

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppController() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
