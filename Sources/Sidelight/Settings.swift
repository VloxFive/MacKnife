import AppKit
import ApplicationServices
import AVFoundation
import SidelightCore
import SwiftUI

@MainActor
final class SettingsModel: ObservableObject {
    @Published var apiKey = ""
    @Published var hasKey = Keychain.hasKey()
    @Published var model = ModelChoice(rawValue: UserDefaults.standard.string(forKey: "model") ?? "") ?? .auto {
        didSet { UserDefaults.standard.set(model.rawValue, forKey: "model") }
    }
    @Published var localModels: [LocalModel] = []
    @Published var localModel = LocalModel.load() { didSet { localModel?.save() } }
    @Published var searching = false
    @Published var textKey = KeyCombo.load("textKey")
    @Published var voiceKey = KeyCombo.load("voiceKey")
    /// Sprachkürzel: einmal drücken startet, noch einmal führt aus (sonst halten).
    @Published var voiceToggle = UserDefaults.standard.bool(forKey: "voiceToggle") {
        didSet { UserDefaults.standard.set(voiceToggle, forKey: "voiceToggle"); onHotKeysChanged() }
    }
    @Published var wakeWord = UserDefaults.standard.bool(forKey: "wakeWord") {
        didSet { UserDefaults.standard.set(wakeWord, forKey: "wakeWord"); onWakeWordChanged() }
    }
    @Published var wakeName = UserDefaults.standard.string(forKey: "wakeName") ?? "Jarvis" {
        didSet { UserDefaults.standard.set(wakeName, forKey: "wakeName"); onWakeWordChanged() }
    }
    var onWakeWordChanged: () -> Void = {}
    @Published var recording: String?
    @Published var mic = false
    @Published var accessibility = false
    @Published var screen = false
    @Published var speechModel = false
    @Published var note = ""
    private var monitor: Any?
    var onHotKeysChanged: () -> Void = {}

    func refresh() {
        mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        accessibility = AXIsProcessTrusted()
        screen = CGPreflightScreenCaptureAccess()
        Task { speechModel = await Dictation.installed() }
    }

    func findLocalModels() {
        guard !searching else { return }
        searching = true
        Task {
            await LocalServer.startLMStudio()
            localModels = await LocalModel.available()
            if localModel == nil { localModel = localModels.first }
            searching = false
        }
    }

    func saveKey() {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if Keychain.setAPIKey(key) { hasKey = !key.isEmpty; apiKey = ""; note = "Im Schlüsselbund gespeichert." }
        else { note = "Speichern fehlgeschlagen." }
    }

    func record(_ which: String) {
        stopRecording()
        recording = which
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            MainActor.assumeIsolated {
                if event.keyCode == 53 { self.stopRecording(); return }
                guard let combo = KeyCombo(event: event) else { return }
                if which == "textKey" { self.textKey = combo } else { self.voiceKey = combo }
                combo.save(which)
                self.stopRecording()
            }
            return nil
        }
    }
    func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        onHotKeysChanged()
    }

    static func openPrivacy(_ anchor: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!)
    }
    func allowMic() {
        AVCaptureDevice.requestAccess(for: .audio) { @Sendable _ in Task { @MainActor in self.refresh() } }
        if AVCaptureDevice.authorizationStatus(for: .audio) == .denied { Self.openPrivacy("Privacy_Microphone") }
    }
    func allowAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        Self.openPrivacy("Privacy_Accessibility")
    }
    func allowScreen() {
        if !CGRequestScreenCaptureAccess() { Self.openPrivacy("Privacy_ScreenCapture") }
    }
    func loadSpeech() {
        note = "Lade deutsches Sprachmodell …"
        Task {
            do { try await Dictation().prepare(); note = "Sprachmodell bereit." } catch { note = error.localizedDescription }
            refresh()
        }
    }
    func testAutomation() {
        var error: NSDictionary?
        NSAppleScript(source: "tell application \"System Events\" to get name of current user\ntell application \"Notes\" to count folders")?
            .executeAndReturnError(&error)
        note = error.map { "Automation: \($0[NSAppleScript.errorMessage] as? String ?? "abgelehnt")" } ?? "Automation für System Events und Notizen erlaubt."
    }
}

struct SettingsView: View {
    @ObservedObject var m: SettingsModel
    @ObservedObject var updater: Updater

    var body: some View {
        Form {
            Section("Berechtigungen (einmalig, von oben nach unten)") {
                row("Mikrofon", "für Sprachbefehle", m.mic, m.allowMic)
                row("Bedienungshilfen", "zum Lesen und Klicken", m.accessibility, m.allowAccessibility)
                row("Bildschirmaufnahme", "nur für den Screenshot-Fallback; danach App neu starten", m.screen, m.allowScreen)
                row("Deutsches Sprachmodell", "einmaliger Download von Apple", m.speechModel, m.loadSpeech)
                HStack {
                    Text("Automation (Notizen, System Events)")
                    Spacer()
                    Button("Erlauben / testen", action: m.testAutomation)
                }
            }
            Section("KI") {
                Picker("Modell", selection: $m.model) {
                    ForEach(ModelChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .onChange(of: m.model) { if m.model == .local { m.findLocalModels() } }
                if m.model == .local { local } else { HStack {
                    SecureField(m.hasKey ? "Key gespeichert – zum Ersetzen neu eingeben" : "Anthropic API-Key", text: $m.apiKey)
                    Button("Speichern", action: m.saveKey).disabled(m.apiKey.isEmpty)
                } }
            }
            Section("Kürzel (gleiches Kürzel: kurz = Text, halten = Sprache)") {
                shortcut("Textfeld", "textKey", m.textKey)
                shortcut("Sprache", "voiceKey", m.voiceKey)
                Picker("Sprechen", selection: $m.voiceToggle) {
                    Text("Taste halten").tag(false)
                    Text("Einmal drücken, nochmal drücken").tag(true)
                }
                .disabled(m.textKey == m.voiceKey)
                if m.textKey == m.voiceKey {
                    Text("Bei gleichem Kürzel geht nur Halten, weil kurz Drücken das Textfeld öffnet.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Aufwachwort") {
                Toggle("Auf einen Namen hören", isOn: $m.wakeWord)
                TextField("Name (mindestens 3 Buchstaben)", text: $m.wakeName)
                Text("Das Mikrofon ist dann dauerhaft an (oranger Punkt). Erkannt wird nur auf deinem Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("App-Vorschläge") {
                HStack {
                    VStack(alignment: .leading) {
                        Text("Oft geöffnete Apps stehen oben")
                        Text("Wird nur auf diesem Mac gespeichert.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Vergessen") { AppUsage.forget(); m.note = "Gelernte Apps vergessen." }
                }
            }
            Section("Updates") {
                Toggle("Automatisch nach Updates suchen", isOn: $updater.automatic)
                HStack {
                    Text("Installiert: Version \(Updater.version)")
                    Spacer()
                    Button("Jetzt suchen", action: updater.check)
                }
            }
            if !m.note.isEmpty { Text(m.note).foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 720)
    }

    @ViewBuilder private var local: some View {
        // Das gespeicherte Modell bleibt sichtbar, auch wenn sein Server gerade nicht läuft.
        let all = m.localModels + (m.localModel.map { m.localModels.contains($0) ? [] : [$0] } ?? [])
        if all.isEmpty {
            Text(m.searching ? "Suche lokale Modelle …" : "Kein Modell gefunden. Installiere LM Studio oder Ollama und lade dort ein Modell, das Werkzeuge („Tools“) kann.")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Picker("Lokales Modell", selection: $m.localModel) {
                ForEach(all, id: \.self) { Text($0.title).tag(Optional($0)) }
            }
        }
        HStack {
            Text("Sidelight spricht nur mit dem Programm auf deinem Mac, nie mit Claude. Das kostet nichts. Kleine Modelle machen mehr Fehler, und eine Websuche gibt es nicht.")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("Neu suchen", action: m.findLocalModels).disabled(m.searching)
        }
    }

    private func row(_ title: String, _ why: String, _ ok: Bool, _ action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle").foregroundStyle(ok ? .green : .secondary)
            VStack(alignment: .leading) { Text(title); Text(why).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            if !ok { Button("Erlauben", action: action) }
        }
    }
    private func shortcut(_ title: String, _ id: String, _ combo: KeyCombo) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button(m.recording == id ? "Taste drücken … (Esc bricht ab)" : combo.title) { m.record(id) }
        }
    }
}
