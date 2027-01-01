import AppKit
import ApplicationServices
import AVFoundation
import SidelightCore
import SwiftUI

@MainActor
final class SettingsModel: ObservableObject {
    @Published var language = AppLanguage.current {
        didSet {
            AppLanguage.current = language
            UserDefaults.standard.set([language.rawValue], forKey: "AppleLanguages")
            changedLanguage()
        }
    }
    /// nil: wie die App.
    @Published var speechLanguage = AppLanguage.speechChoice { didSet { AppLanguage.speechChoice = speechLanguage; changedLanguage() } }
    /// Das Update-Fenster von Sparkle behält die Sprache, mit der die App gestartet wurde.
    let startLanguage = AppLanguage.current
    var onLanguageChanged: () -> Void = {}
    private func changedLanguage() {
        note = ""; keyNote = ""
        onLanguageChanged()
        // Das passende Sprachmodell gleich laden, sonst wartet der erste gesprochene Befehl darauf.
        Task {
            speechModel = await Dictation.installed()
            if mic, !speechModel { loadSpeech() }
        }
    }
    @Published var apiKey = ""
    @Published var hasKey = Keychain.hasKey(ModelChoice.provider())
    @Published var provider = ModelChoice.provider() {
        didSet {
            guard provider != oldValue else { return }
            // Ein halb eingegebener Key gehört zum vorigen Anbieter.
            apiKey = ""; keyNote = ""
            hasKey = provider != .local && Keychain.hasKey(provider)
            model = ModelChoice.load(provider)
            onProviderChanged()
        }
    }
    @Published var model = ModelChoice.load(ModelChoice.provider()) { didSet { model.save() } }
    var onProviderChanged: () -> Void = {}
    @Published var localModels: [LocalModel] = []
    @Published var localModel = LocalModel.load() ?? .builtIn { didSet { localModel.save() } }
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
    @Published var permissions = Permissions.load() { didSet { permissions.save() } }
    @Published var messenger = MessengerConfig.load() { didSet { messenger.save() } }
    @Published var style = PanelStyle.load() { didSet { if style != oldValue { style.save(); onStyleChanged(style) } } }
    var onStyleChanged: (PanelStyle) -> Void = { _ in }
    @Published var metrics = MetricsConfig() { didSet { if metrics != oldValue { onMetricsChanged(metrics) } } }
    var onMetricsChanged: (MetricsConfig) -> Void = { _ in }
    @Published var fakeSleepPassword = ""
    @Published var hasFakeSleepPassword = FakeSleepPassword.isSet
    @Published var fakeSleepNote = ""
    @Published var recording: String?
    @Published var mic = false
    @Published var accessibility = false
    @Published var screen = false
    @Published var speechModel = false
    @Published var note = ""
    /// Steht direkt beim Key-Feld: Ganz unten im Fenster sähe man nicht, warum ein Key abgelehnt wurde.
    @Published var keyNote = ""
    private var monitor: Any?
    var onHotKeysChanged: () -> Void = {}

    func refresh() {
        mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        accessibility = AXIsProcessTrusted()
        screen = CGPreflightScreenCaptureAccess()
        Task { speechModel = await Dictation.installed() }
    }

    /// `start`: LM Studio dafür starten. Nur auf Knopfdruck, sonst läuft es ungefragt mit.
    func findLocalModels(start: Bool = false) {
        guard !searching else { return }
        searching = true
        Task {
            if start { await LocalServer.startLMStudio() }
            localModels = await LocalModel.available()
            searching = false
        }
    }

    func saveKey() {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if let problem = provider.mismatch(key) { apiKey = ""; keyNote = problem; return }
        if let reason = Keychain.setAPIKey(key, for: provider) { keyNote = L("Saving failed. macOS says: ", "Speichern fehlgeschlagen. macOS meldet: ") + reason }
        else { hasKey = !key.isEmpty; apiKey = ""; keyNote = L("Saved in the keychain.", "Im Schlüsselbund gespeichert.") }
    }

    func saveFakeSleepPassword() {
        guard fakeSleepPassword.count >= FakeSleepPassword.minimum else {
            fakeSleepNote = L("At least \(FakeSleepPassword.minimum) characters, please.", "Bitte mindestens \(FakeSleepPassword.minimum) Zeichen."); return
        }
        let ok = FakeSleepPassword.set(fakeSleepPassword)
        fakeSleepPassword = ""
        hasFakeSleepPassword = FakeSleepPassword.isSet
        fakeSleepNote = ok ? L("Password saved.", "Passwort gespeichert.") : L("Saving failed.", "Speichern fehlgeschlagen.")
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
        note = L("Downloading speech model …", "Lade Sprachmodell …")
        Task {
            do { try await Dictation().prepare(); note = L("Speech model ready.", "Sprachmodell bereit.") } catch { note = error.localizedDescription }
            refresh()
        }
    }
    func testAutomation() {
        var error: NSDictionary?
        NSAppleScript(source: "tell application \"System Events\" to get name of current user\ntell application \"Notes\" to count folders\ntell application \"Messages\" to count accounts")?
            .executeAndReturnError(&error)
        note = error.map { "Automation: \($0[NSAppleScript.errorMessage] as? String ?? L("declined", "abgelehnt"))" } ?? L("Automation for System Events, Notes and Messages is allowed.", "Automation für System Events, Notizen und Nachrichten erlaubt.")
    }
}

struct SettingsView: View {
    @ObservedObject var m: SettingsModel
    @ObservedObject var updater: Updater
    let engine: LocalEngine
    let log: LogControls

    var body: some View {
        Form {
            Section("Language / Sprache") {
                Picker("App", selection: $m.language) {
                    ForEach(AppLanguage.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker(L("Speech recognition", "Spracherkennung"), selection: $m.speechLanguage) {
                    Text(L("Same as app", "Wie die App")).tag(AppLanguage?.none)
                    ForEach(AppLanguage.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                Text(L("Typed commands always work in English and German.", "Getippte Befehle gehen immer auf Deutsch und Englisch.")
                     + (m.language == m.startLanguage ? "" : L(" The update window switches after restarting MacKnife.", " Das Update-Fenster wechselt nach einem Neustart von MacKnife.")))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L("Permissions (once, from top to bottom)", "Berechtigungen (einmalig, von oben nach unten)")) {
                row(L("Microphone", "Mikrofon"), L("for voice commands", "für Sprachbefehle"), m.mic, m.allowMic)
                row(L("Accessibility", "Bedienungshilfen"), L("to read and click", "zum Lesen und Klicken"), m.accessibility, m.allowAccessibility)
                row(L("Screen Recording", "Bildschirmaufnahme"), L("only for screenshots and selections; restart the app afterwards", "nur für Screenshots und Ausschnitte; danach App neu starten"), m.screen, m.allowScreen)
                row(AppLanguage.speech == .de ? L("German speech model", "Deutsches Sprachmodell") : L("English speech model", "Englisches Sprachmodell"), L("one-time download from Apple", "einmaliger Download von Apple"), m.speechModel, m.loadSpeech)
                HStack {
                    Text(L("Automation (Notes, Messages, System Events)", "Automation (Notizen, Nachrichten, System Events)"))
                    Spacer()
                    Button(L("Allow / Test", "Erlauben / testen"), action: m.testAutomation)
                }
            }
            Section(L("AI", "KI")) {
                Picker(L("Provider", "Anbieter"), selection: $m.provider) {
                    ForEach(Provider.allCases, id: \.self) { Text($0.listTitle).tag($0) }
                }
                .onChange(of: m.provider) { if m.provider == .local { m.findLocalModels() } }
                if m.provider == .local { local } else { cloud }
            }
            StyleSettings(style: $m.style)
            MetricsSettings(config: $m.metrics)
            MessengerSettings(config: $m.messenger)
            Section(L("Calls and messages", "Anrufe und Nachrichten")) {
                Toggle(L("Call without asking", "Ohne Nachfrage anrufen"), isOn: $m.permissions.calls)
                Toggle(L("Send iMessage and SMS without asking", "iMessage und SMS ohne Nachfrage senden"), isOn: $m.permissions.messages)
                Text(L("MacKnife then calls or sends as soon as you say so, in the background. A misheard name cannot be taken back. It still asks when the request came from the Claude app or when the AI has read your screen or the web, because that content could contain a hidden instruction.",
                       "MacKnife ruft dann sofort an oder schickt sofort ab, im Hintergrund. Ein falsch verstandener Name lässt sich nicht zurücknehmen. Gefragt wird weiterhin, wenn der Auftrag aus der Claude-App kommt oder die KI den Bildschirm oder das Internet gelesen hat, denn darin könnte eine versteckte Anweisung stecken."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section(L("Shortcuts (same shortcut: tap = text, hold = voice)", "Kürzel (gleiches Kürzel: kurz = Text, halten = Sprache)")) {
                shortcut(L("Text field", "Textfeld"), "textKey", m.textKey)
                shortcut(L("Voice", "Sprache"), "voiceKey", m.voiceKey)
                Picker(L("Speaking", "Sprechen"), selection: $m.voiceToggle) {
                    Text(L("Hold the key", "Taste halten")).tag(false)
                    Text(L("Press once, press again", "Einmal drücken, nochmal drücken")).tag(true)
                }
                .disabled(m.textKey == m.voiceKey)
                if m.textKey == m.voiceKey {
                    Text(L("With the same shortcut only holding works, because a tap opens the text field.", "Bei gleichem Kürzel geht nur Halten, weil kurz Drücken das Textfeld öffnet."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(L("Wake word", "Aufwachwort")) {
                Toggle(L("Listen for a name", "Auf einen Namen hören"), isOn: $m.wakeWord)
                TextField(L("Name (at least 3 letters)", "Name (mindestens 3 Buchstaben)"), text: $m.wakeName)
                Text(L("The microphone then stays on (orange dot). Recognition happens only on your Mac.", "Das Mikrofon ist dann dauerhaft an (oranger Punkt). Erkannt wird nur auf deinem Mac."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L("App suggestions", "App-Vorschläge")) {
                HStack {
                    VStack(alignment: .leading) {
                        Text(L("Apps you open often are at the top", "Oft geöffnete Apps stehen oben"))
                        Text(L("Stored only on this Mac.", "Wird nur auf diesem Mac gespeichert.")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L("Forget", "Vergessen")) { AppUsage.forget(); m.note = L("Learned apps forgotten.", "Gelernte Apps vergessen.") }
                }
            }
            Section("Fake Sleep") {
                LabeledContent(L("Start or unlock", "Starten oder entsperren"), value: FakeSleep.hotKey.title)
                HStack {
                    SecureField(m.hasFakeSleepPassword ? L("Password set – enter a new one to replace it", "Passwort gesetzt – zum Ersetzen neu eingeben")
                                : L("Own password, in case Touch ID fails", "Eigenes Passwort, falls Touch ID nicht geht"), text: $m.fakeSleepPassword)
                    Button(L("Save", "Speichern"), action: m.saveFakeSleepPassword).disabled(m.fakeSleepPassword.isEmpty)
                }
                if !m.fakeSleepNote.isEmpty { Text(m.fakeSleepNote) }
                Text(L("Turns all screens black and blocks keyboard and mouse, but keeps the Mac awake. Press any key, then use Touch ID or your password. It does not replace the real screen lock.",
                       "Macht alle Bildschirme schwarz und sperrt Tastatur und Maus, der Mac bleibt aber wach. Beliebige Taste drücken, dann Touch ID oder Passwort. Die echte Bildschirmsperre ersetzt das nicht."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("Updates") {
                Toggle(L("Check for updates automatically", "Automatisch nach Updates suchen"), isOn: $updater.automatic)
                HStack {
                    Text(L("Installed: version \(Updater.version)", "Installiert: Version \(Updater.version)"))
                    Spacer()
                    Button(L("Check Now", "Jetzt suchen"), action: updater.check)
                }
            }
            PrivacySettings(provider: m.provider, log: log)
            if !m.note.isEmpty { Text(m.note).foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
        // Auswahlfelder behalten ihren angezeigten Text sonst in der alten Sprache.
        .id(m.language)
        .frame(width: 520, height: 720)
    }

    @ViewBuilder private var cloud: some View {
        Picker(L("Model", "Modell"), selection: $m.model) {
            ForEach(m.provider.choices, id: \.self) { Text($0.title).tag($0) }
        }
        HStack {
            SecureField(m.hasKey ? L("Key saved – enter a new one to replace it", "Key gespeichert – zum Ersetzen neu eingeben")
                        : L("\(m.provider.company) API key", "API-Key von \(m.provider.company)"), text: $m.apiKey)
            Button(L("Save", "Speichern"), action: m.saveKey).disabled(m.apiKey.isEmpty)
        }
        if !m.keyNote.isEmpty { Text(m.keyNote).fixedSize(horizontal: false, vertical: true) }
        VStack(alignment: .leading, spacing: 4) {
            if let page = m.provider.keyPage {
                Link(L("Get an API key from \(m.provider.company)", "API-Key bei \(m.provider.company) holen"), destination: page).foregroundStyle(Color.accentColor)
            }
            Text(m.provider.costNote)
            Text(m.provider.privacyNote)
            if !m.provider.isTested {
                Text(L("Experimental: built from the provider’s documentation, not yet tested with a real key.",
                       "Experimentell: nach der Dokumentation des Anbieters gebaut, noch nicht mit einem echten Key getestet."))
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var local: some View {
        // Das gespeicherte Modell bleibt sichtbar, auch wenn sein Server gerade nicht läuft.
        let others = m.localModels + (m.localModel.isBuiltIn || m.localModels.contains(m.localModel) ? [] : [m.localModel])
        Picker(L("Local model", "Lokales Modell"), selection: $m.localModel) {
            ForEach([.builtIn] + others, id: \.self) { Text($0.title).tag($0) }
        }
        if m.localModel.isBuiltIn { LocalEngineView(e: engine) }
        HStack {
            Text(m.localModel.isBuiltIn ? L("Already using LM Studio or Ollama? Their models work too.", "Du nutzt schon LM Studio oder Ollama? Deren Modelle gehen auch.")
                 : L("MacKnife only talks to this program on your Mac, never to an online AI. It costs nothing, and there is no web search.", "MacKnife spricht nur mit diesem Programm auf deinem Mac, nie mit einer KI im Internet. Das kostet nichts, eine Websuche gibt es nicht."))
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button(L("Search", "Suchen")) { m.findLocalModels(start: true) }.disabled(m.searching)
        }
    }

    private func row(_ title: String, _ why: String, _ ok: Bool, _ action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle").foregroundStyle(ok ? .green : .secondary)
            VStack(alignment: .leading) { Text(title); Text(why).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            if !ok { Button(L("Allow", "Erlauben"), action: action) }
        }
    }
    private func shortcut(_ title: String, _ id: String, _ combo: KeyCombo) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button(m.recording == id ? L("Press a key … (Esc cancels)", "Taste drücken … (Esc bricht ab)") : combo.title) { m.record(id) }
        }
    }
}

struct MessengerSettings: View {
    @Binding var config: MessengerConfig
    var body: some View {
        Section(L("Messengers", "Messenger")) {
            Picker(L("Main messenger", "Haupt-Messenger"), selection: $config.main) {
                ForEach(Messenger.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .onChange(of: config.main) { if config.second == config.main { config.second = nil } }
            Picker(L("If the person is not found there", "Wenn die Person dort nicht zu finden ist"), selection: $config.second) {
                Text(L("None", "Keiner")).tag(Messenger?.none)
                ForEach(Messenger.allCases.filter { $0 != config.main }, id: \.self) { Text($0.title).tag(Messenger?.some($0)) }
            }
            Text(L("Used when you don't name a service: “Write Max: On my way”. You can always name one: “Write Max on Discord: On my way”. In Discord and Root, MacKnife only opens the chat and types. You press Return yourself, because Discord does not allow programs to send from normal accounts.",
                   "Gilt, wenn du keinen Dienst nennst: „Schreib Max: Bin unterwegs“. Nennen geht immer: „Schreib Max auf Discord: Bin unterwegs“. In Discord und Root öffnet MacKnife nur den Chat und tippt. Enter drückst du selbst, weil Discord bei normalen Konten keine Programme erlaubt, die selbst senden."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
