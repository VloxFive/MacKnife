import AppKit
import ApplicationServices
import AVFoundation
import SidelightCore
import SwiftUI
import UniformTypeIdentifiers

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
            checkClaudeCode()
            hasKey = provider.needsKey && Keychain.hasKey(provider)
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
        if Keychain.setAPIKey(key, for: provider) { hasKey = !key.isEmpty; apiKey = ""; keyNote = L("Saved in the keychain.", "Im Schlüsselbund gespeichert.") }
        else { keyNote = L("Saving failed.", "Speichern fehlgeschlagen.") }
    }

    // MARK: - Claude Code und Wissen über den Benutzer

    enum ClaudeCodeState { case checking, missing, signedOut, ready }
    @Published var claudeCode = ClaudeCodeState.checking
    func checkClaudeCode() {
        guard provider == .claudeCode else { return }
        claudeCode = .checking
        Task {
            let state = await ClaudeCodeJob.signedIn()
            claudeCode = state == nil ? .missing : state == true ? .ready : .signedOut
        }
    }

    static let memoryURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Sidelight/ueber-mich.md")
    @Published var memory = UserMemory.load(SettingsModel.memoryURL)
    @Published var memoryNote = ""
    func saveMemory() {
        if memory.count > UserMemory.limit { memory = String(memory.prefix(UserMemory.limit)) }
        memoryNote = UserMemory.save(memory, to: Self.memoryURL) ? L("Saved on this Mac.", "Auf diesem Mac gespeichert.") : L("Saving failed.", "Speichern fehlgeschlagen.")
    }
    func importMemory() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.plainText, .init(filenameExtension: "md") ?? .plainText]
        panel.message = L("Choose the text files from your Claude memory export", "Wähle die Textdateien aus deinem Claude-Export")
        guard panel.runModal() == .OK else { return }
        let result = UserMemory.merge(memory, panel.urls.compactMap { try? String(contentsOf: $0, encoding: .utf8) })
        memory = result.text
        saveMemory()
        if result.cut { memoryNote = L("Too long: only the first \(UserMemory.limit) characters were kept.", "Zu lang: Nur die ersten \(UserMemory.limit) Zeichen wurden übernommen.") }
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
                     + (m.language == m.startLanguage ? "" : L(" The update window switches after restarting Sidelight.", " Das Update-Fenster wechselt nach einem Neustart von Sidelight.")))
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
                    ForEach(Provider.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .onChange(of: m.provider) { if m.provider == .local { m.findLocalModels() } }
                if m.provider == .local { local } else if m.provider == .claudeCode { claudeCode } else { cloud }
            }
            Section(L("What the AI should know about you", "Was die KI über dich wissen soll")) {
                TextEditor(text: $m.memory).frame(height: 90).font(.body)
                HStack {
                    Button(L("Import …", "Importieren …"), action: m.importMemory)
                    Text(m.memoryNote).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Save", "Speichern"), action: m.saveMemory)
                }
                Text(L("For example your city, favorite playlist or who “Mom” is. You can also paste memories from the Claude app here; this is a copy and does not update itself. Stored on this Mac and sent to the selected AI with every AI request, so leave out passwords.",
                       "Zum Beispiel deine Stadt, deine Lieblingsplaylist oder wer „Mama“ ist. Du kannst hier auch Erinnerungen aus der Claude-App einfügen; das ist eine Kopie und aktualisiert sich nicht von selbst. Liegt auf diesem Mac und geht mit jedem KI-Auftrag an die gewählte KI, also keine Passwörter."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section(L("Calls and messages", "Anrufe und Nachrichten")) {
                Toggle(L("Call without asking", "Ohne Nachfrage anrufen"), isOn: $m.permissions.calls)
                Toggle(L("Send messages without asking", "Nachrichten ohne Nachfrage senden"), isOn: $m.permissions.messages)
                Text(L("Sidelight then calls or sends as soon as you say so, in the background. A misheard name cannot be taken back. It still asks when the request came from the Claude app or when the AI has read your screen or the web, because that content could contain a hidden instruction.",
                       "Sidelight ruft dann sofort an oder schickt sofort ab, im Hintergrund. Ein falsch verstandener Name lässt sich nicht zurücknehmen. Gefragt wird weiterhin, wenn der Auftrag aus der Claude-App kommt oder die KI den Bildschirm oder das Internet gelesen hat, denn darin könnte eine versteckte Anweisung stecken."))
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
            if m.provider != .claude {
                Text(L("New in Sidelight: built from the provider’s documentation, not yet tested with a real key.",
                       "Neu in Sidelight: nach der Dokumentation des Anbieters gebaut, noch nicht mit einem echten Key getestet."))
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var claudeCode: some View {
        Picker(L("Model", "Modell"), selection: $m.model) {
            ForEach(m.provider.choices, id: \.self) { Text($0.title).tag($0) }
        }
        HStack {
            switch m.claudeCode {
            case .checking: Text(L("Checking …", "Prüfe …"))
            case .missing: Text(L("Claude Code is not installed.", "Claude Code ist nicht installiert."))
            case .signedOut: Text(L("Not signed in: open Terminal, type “claude” and sign in there.", "Nicht angemeldet: Terminal öffnen, „claude“ tippen und dort anmelden."))
            case .ready: Label(L("Installed and signed in", "Installiert und angemeldet"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }
            Spacer()
            Button(L("Check", "Prüfen"), action: m.checkClaudeCode)
        }
        VStack(alignment: .leading, spacing: 4) {
            if m.claudeCode == .missing, let page = URL(string: "https://code.claude.com/docs/en/setup") {
                Link(L("Install Claude Code", "Claude Code installieren"), destination: page).foregroundStyle(Color.accentColor)
            }
            Text(m.provider.costNote)
            Text(L("Want Claude to use its memories? Then type your request in the Claude app, which can control Sidelight.", "Soll Claude seine Erinnerungen nutzen? Dann gib den Auftrag in der Claude-App ein, sie kann Sidelight steuern."))
            Text(m.provider.privacyNote)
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
                 : L("Sidelight only talks to this program on your Mac, never to an online AI. It costs nothing, and there is no web search.", "Sidelight spricht nur mit diesem Programm auf deinem Mac, nie mit einer KI im Internet. Das kostet nichts, eine Websuche gibt es nicht."))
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
