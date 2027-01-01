import AppKit
import SidelightCore

// Als Plugin von Claude gestartet: nur durchreichen.
if CommandLine.arguments.contains("--mcp") { MCPSocket.bridge() }

// Von Claude Code oder Codex als Hook gestartet: weiterreichen und antworten.
if let i = CommandLine.arguments.firstIndex(of: "--agent-hook") { AgentSocket.hook(CommandLine.arguments.dropFirst(i + 1).first) }
// Passt auf, dass der Mac nach dem Ende von MacKnife zugeklappt wieder schläft.
if let i = CommandLine.arguments.firstIndex(of: "--lid-guard"), let pid = CommandLine.arguments.dropFirst(i + 1).first.flatMap({ pid_t($0) }) { LidSleep.guardProcess(pid) }

// macOS und Sparkle richten sich nach dieser Einstellung. Vor allem anderen setzen, dann gilt sie schon für diesen Start.
UserDefaults.standard.set([AppLanguage.current.rawValue], forKey: "AppleLanguages")

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppController() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
