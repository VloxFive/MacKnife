import AppKit
import ApplicationServices
import AVFoundation
import Carbon.HIToolbox
import LocalAuthentication
import SidelightCore
import SwiftUI

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static weak var shared: AppController?

    private var status: NSStatusItem!
    private let input = InputPanel()
    let overlay = Overlay()
    private let settings = SettingsModel()
    private let updater = Updater()
    private let engine = LocalEngine()
    private var window: NSWindow?
    private var refresh: Timer?
    private let catalog = AppCatalog.scan()
    private lazy var parser = CommandParser(appNames: catalog.names)
    private let dictation = Dictation()
    private let wake = WakeListener()
    let log = ActionLog(url: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Sidelight/protokoll.jsonl"))

    private var job: Task<Void, Never>?
    var remote = RemoteState()
    var authentication: LAContext?
    var busy: Bool { job != nil || listening }
    private var jobID = 0
    /// Bisheriges Gespräch mit der KI. Aufträge von Claude gehören nicht dazu.
    private var dialog: Dialog?
    private var questionOpen: Bool { dialog.map { $0.isFresh() && $0.asked } ?? false }
    private var pending: CheckedContinuation<Bool, Never>?
    private var target: NSRunningApplication?
    // Sprachaufnahme
    private var listening = false
    private var recorder: Task<Void, Error>?
    private var cleanup: Task<Void, Never>?
    private var pressed = Date.distantPast
    private var panelWasOpen = false
    private var questionWasShown = false

    private enum ID { static let text: UInt32 = 1, voice: UInt32 = 2, stop: UInt32 = 3, confirm: UInt32 = 4, snip: UInt32 = 5 }
    private var snipping = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "paperplane.circle", accessibilityDescription: "Sidelight")
        let menu = NSMenu()
        for (title, action, key) in [("Befehl eingeben", #selector(showInput), ""), ("Einstellungen …", #selector(showSettings), ","),
                                     ("Protokoll öffnen", #selector(openLog), ""), ("Sidelight beenden", #selector(quit), "q")] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            menu.addItem(item)
        }
        menu.insertItem(updater.menuItem, at: 2)
        status.menu = menu
        installEditMenu()

        overlay.model.close = { [weak self] in self?.dismissAnswer() }
        overlay.model.send = { [weak self] in
            guard let self else { return }
            rememberTarget()
            run($0, speechMs: nil)
        }
        input.apps = catalog.apps
        input.onSubmit = { [weak self] in self?.run($0, speechMs: nil, image: $1) }
        HotKeys.shared.register(ID.snip, KeyCombo(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(optionKey)),
                                down: { [weak self] in self?.snip() })
        input.onMic = { [weak self] in $0 ? self?.voiceDown() : self?.voiceUp() }
        settings.onHotKeysChanged = { [weak self] in self?.registerHotKeys() }
        dictation.vocabulary = Array(Set(catalog.names.values)) + ["YouTube", "Dark Mode", "Red Bull"]
        registerHotKeys()
        settings.onWakeWordChanged = { [weak self] in
            guard let self else { return }
            if wake.name != settings.wakeName { wake.name = settings.wakeName }
            updateWake()
        }
        wake.name = settings.wakeName
        wake.onWake = { [weak self] in self?.woke() }
        wake.onText = { [weak self] in self?.overlay.show("🎙 Ich höre …", detail: $0) }
        wake.onCommand = { [weak self] in self?.wakeCommand($0) }
        updateWake()
        startRemote()
        updater.onFound = { [weak self] version in
            guard let self, !busy, overlay.model.reply == nil else { return }
            overlay.show("Sidelight \(version) ist da", detail: "Oben im Menü von Sidelight installieren.", hideAfter: 8)
        }
        updater.start()
        engine.isBusy = { [weak self] in self?.job != nil }
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { Task { try? await dictation.prepare() } }
        if !UserDefaults.standard.bool(forKey: "welcomed") || !AXIsProcessTrusted() {
            UserDefaults.standard.set(true, forKey: "welcomed")
            showSettings()
        }
    }

    /// Ohne Hauptmenü funktionieren ⌘V & Co. in den Textfeldern nicht.
    private func installEditMenu() {
        let main = NSMenu(), item = NSMenuItem(), edit = NSMenu(title: "Bearbeiten")
        for (title, action, key) in [("Ausschneiden", #selector(NSText.cut(_:)), "x"), ("Kopieren", #selector(NSText.copy(_:)), "c"),
                                     ("Einsetzen", #selector(NSText.paste(_:)), "v"), ("Alles auswählen", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(NSMenuItem(title: title, action: action, keyEquivalent: key))
        }
        edit.addItem(NSMenuItem(title: "Fenster schließen", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        item.submenu = edit
        main.addItem(item)
        NSApp.mainMenu = main
    }

    // MARK: - Kürzel

    private func registerHotKeys() {
        let keys = HotKeys.shared
        keys.unregister(ID.text)
        keys.unregister(ID.voice)
        var ok: Bool
        if settings.textKey == settings.voiceKey {
            // Kurz drücken = Text, halten = Sprache. Aufnahme startet sofort, damit kein Wort fehlt.
            ok = keys.register(ID.text, settings.textKey, down: { [weak self] in self?.voiceDown() }, up: { [weak self] in
                guard let self else { return }
                if Date().timeIntervalSince(pressed) < 0.3 { cancelRecording(); tapped() }
                else { voiceUp() }
            })
        } else {
            ok = keys.register(ID.text, settings.textKey, down: { [weak self] in
                guard let self else { return }
                input.isOpen ? input.close() : showInput()
            })
            let toggle = settings.voiceToggle
            ok = keys.register(ID.voice, settings.voiceKey, down: { [weak self] in
                guard let self else { return }
                toggle && listening ? voiceUp() : voiceDown()
            }, up: { [weak self] in if !toggle { self?.voiceUp() } }) && ok
        }
        log.write("start", "Kürzel \(settings.textKey.title) / \(settings.voiceKey.title): \(ok ? "registriert" : "belegt")")
        if !ok { overlay.show("Kürzel belegt", detail: "Bitte in den Einstellungen ein anderes wählen.", hideAfter: 6) }
    }

    /// Esc nur abfangen, während etwas läuft.
    func stopKey(_ on: Bool) {
        if on && (job != nil || listening) {
            HotKeys.shared.register(ID.stop, KeyCombo(keyCode: UInt32(kVK_Escape), modifiers: 0), down: { [weak self] in self?.stop() })
        } else {
            HotKeys.shared.unregister(ID.stop)
        }
        updateWake()
    }

    // MARK: - Aufwachwort

    /// Nicht während eines Auftrags oder einer Aufnahme: Sonst löst z. B. ein laufendes Video Befehle aus.
    private func updateWake() {
        wake.set(active: settings.wakeWord && job == nil && !listening
                 && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
    }

    private func woke() {
        log.write("sprache", "Aufwachwort gehört")
        rememberTarget()
        input.close()
        closeAnswer()
        overlay.show("🎙 Ich höre …")
        HotKeys.shared.register(ID.stop, KeyCombo(keyCode: UInt32(kVK_Escape), modifiers: 0), down: { [weak self] in
            self?.wake.restart()
            self?.overlay.hide()
            HotKeys.shared.unregister(ID.stop)
        })
    }

    private func wakeCommand(_ text: String) {
        HotKeys.shared.unregister(ID.stop)
        if text.isEmpty { overlay.hide() } else { run(text, speechMs: nil) }
    }

    // MARK: - Eingabe

    private func rememberTarget() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != getpid() { target = front }
    }

    @objc private func showInput() {
        rememberTarget()
        // Bei offener Frage erst ins Antwortfeld, beim nächsten Drücken ins normale Textfeld.
        if job == nil, questionOpen, overlay.showsQuestion, !overlay.isTyping {
            overlay.focusReply()
            return warmUp()
        }
        if job == nil { closeAnswer() }
        input.show()
        warmUp()
    }

    /// ⌥S: Bereich mit der Auswahl von macOS markieren, dann dazu fragen.
    private func snip() {
        guard !snipping else { return }
        guard CGPreflightScreenCaptureAccess() else {
            overlay.show("Bildschirmaufnahme fehlt", detail: "In den Einstellungen erlauben, danach Sidelight neu starten.", hideAfter: 6)
            return showSettings()
        }
        rememberTarget()
        input.close()
        if job == nil { closeAnswer(); overlay.hide() }
        snipping = true
        Task {
            let image = await Snip.capture()
            snipping = false
            // nil: mit Esc abgebrochen.
            guard let image else { return }
            input.show(image: image)
            warmUp()
        }
    }

    private func closeAnswer() {
        guard overlay.model.reply != nil else { return }
        overlay.model.reply = nil
        overlay.hide()
        HotKeys.shared.unregister(ID.stop)
    }

    /// Kurz gedrückt bei gleichem Kürzel: Die Aufnahme hat eine offene Frage schon ausgeblendet, also wieder zeigen.
    private func tapped() {
        if panelWasOpen { return input.close() }
        if questionWasShown, let turn = dialog?.turns.last {
            overlay.showReply(turn.assistant, sources: [], detail: turn.user, field: "Antworten …")
            registerDismiss()
        }
        showInput()
    }

    private func registerDismiss() {
        HotKeys.shared.register(ID.stop, KeyCombo(keyCode: UInt32(kVK_Escape), modifiers: 0), down: { [weak self] in self?.dismissAnswer() })
    }

    /// Esc oder „Schließen“: Die Frage ist damit erledigt.
    private func dismissAnswer() {
        dialog = nil
        input.close()
        closeAnswer()
    }

    private func warmUp() {
        if settings.model == .local {
let model = settings.localModel
            // Die eigene KI schon beim Sprechen laden. Fehler zeigt erst der Auftrag selbst.
            Task { if model.isBuiltIn { _ = try? await engine.start() } else { await LocalServer.start(for: model) } }
            return
        }
        Task { if let key = await Keychain.apiKey() { await ClaudeAPI(key: key).warmUp() } }
    }

    /// Zugang zur gewählten KI. Ist die lokale gewählt, geht nie etwas an Anthropic, auch nicht bei Fehlern.
    private func ai(_ command: String) async throws -> (api: ClaudeAPI, localModel: String?) {
        if settings.model == .local {
            let model = settings.localModel
            if model.isBuiltIn {
                if engine.state != .ready { showSettings() }
                else if !engine.running { overlay.show("Starte lokale KI …", detail: "Beim ersten Mal dauert das ein paar Sekunden.") }
                let address = try await engine.start()
                return (ClaudeAPI(localBase: address.base, key: address.key), model.id)
            }
            overlay.show("Starte lokale KI …", detail: command)
            guard await LocalServer.start(for: model) else {
                throw Failure("\(model.server) läuft nicht. Bitte starten und noch einmal versuchen.")
            }
            return (ClaudeAPI(local: model), model.id)
        }
        overlay.show("Hole API-Key …", detail: "Fragt macOS nach dem Schlüsselbund: „Immer erlauben“.")
        guard let key = await Keychain.apiKey() else {
            showSettings()
            throw Failure("Dafür braucht es die KI: bitte in den Einstellungen einen API-Key speichern oder „Lokale KI“ wählen.")
        }
        return (ClaudeAPI(key: key), nil)
    }

    private func voiceDown() {
        guard !listening else { return }
        pressed = Date()
        panelWasOpen = input.isOpen
        questionWasShown = questionOpen && overlay.showsQuestion && !overlay.isTyping
        stop(silent: true)
        if job == nil { closeAnswer() }
        rememberTarget()
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            log.write("sprache", "Mikrofon nicht erlaubt"); return
        }
        log.write("sprache", "Taste gedrückt")
        listening = true
        stopKey(true)
        warmUp()
        let previous = cleanup
        recorder = Task {
            await previous?.value
            let asked = Date()
            try await dictation.start(onReady: { [weak self] in
                // Erst jetzt nimmt das Mikrofon wirklich auf.
                guard let self, listening else { return }
                log.write("sprache", "Mikrofon nimmt auf", ms: Int(Date().timeIntervalSince(asked) * 1000))
                overlay.show("🎙 Ich höre …")
            }, onText: { [weak self] text in
                guard let self, listening else { return }
                overlay.show("🎙 Ich höre …", detail: text)
            })
        }
    }

    private func voiceUp() {
        guard listening else {
            if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized { showSettings() }
            return
        }
        listening = false
        input.close()
        stopKey(false)
        let released = Date()
        overlay.show("Verstehe …", detail: overlay.model.detail)
        Task {
            do {
                try await recorder?.value
                let held = Int(released.timeIntervalSince(pressed) * 1000)
                let text = try await dictation.finish()
                let s = dictation.stats
                log.write("sprache", "losgelassen: \(s.buffers) Puffer, Pegel \(String(format: "%.3f", s.peak)), Text „\(text)“", ms: held)
                if text.isEmpty {
                    overlay.show("Nichts verstanden.", detail: held < 700 && !(settings.voiceToggle && settings.textKey != settings.voiceKey) ? "Taste gedrückt halten, erst bei „Ich höre“ sprechen, dann loslassen."
                                 : s.peak < 0.01 ? "Das Mikrofon liefert nur Stille. Eingabegerät in den Toneinstellungen prüfen." : "", hideAfter: 5)
                }
                else { run(text, speechMs: Int(Date().timeIntervalSince(released) * 1000), started: released) }
            } catch {
                dictation.cancel()
                log.write("sprache", "Fehler: \(error.localizedDescription)")
                overlay.show("Sprachfehler", detail: error.localizedDescription, hideAfter: 6)
            }
        }
    }

    private func cancelRecording() {
        guard listening else { return }
        listening = false
        stopKey(false)
        overlay.hide()
        let starting = recorder
        cleanup = Task { _ = try? await starting?.value; dictation.cancel() }
    }

    // MARK: - Ausführen

    /// `done` ist nur bei Aufträgen von Claude gesetzt: (Ergebnis, Fehler, gestoppt).
    func run(_ command: String, speechMs: Int?, started: Date = Date(), image: String? = nil,
             done: ((String, Bool, Bool) -> Void)? = nil) {
        stop(silent: true)
        let fromClaude = done != nil
        if fromClaude { input.close(); closeAnswer() }
        jobID += 1
        let id = jobID
        log.write("auftrag", command)
        let executor = Executor(catalog: catalog, log: log)
        // Von Claude aus liegt meist Claude oder ein Terminal vorne: Die App muss erst geöffnet werden.
        executor.target = fromClaude ? nil : target
        executor.remote = fromClaude
        var waited = 0
        let gate = Gate(log: log,
                        confirm: { [weak self] in
                            let asked = Date()
                            // Claude könnte „Ausführen“ selbst anklicken, Touch ID aber nicht.
                            let yes = fromClaude
                                ? await self?.touchID("Mit Touch ID bestätigen", show: $0.summary, reason: "diese Aktion ausführen") ?? false
                                : await self?.confirm($0) ?? false
                            waited += Int(Date().timeIntervalSince(asked) * 1000)
                            return yes
                        },
                        perform: { try await executor.perform($0) })
        // Ein Ausschnitt beginnt ein neues Gespräch.
        let context = fromClaude || image != nil ? nil : dialog.flatMap { $0.isFresh() ? $0 : nil }
        let open = context?.asked ?? false
        var times: [String: Int] = [:]
        if let speechMs { times["Sprache"] = speechMs }

        job = Task {
            var headline: String, detail = command
            var sources: [Source] = []
            var answered = false
            var failed = false, stopped = false
            var next: Dialog?
            do {
                // „Ja, auf Englisch“ kann eine Antwort sein: Bei offener Frage übersetzt die KI.
                if image == nil, !open, let t = Translation.parse(command) {
                    let ai = try await ai(command)
                    overlay.show("Übersetze …", detail: command)
                    let reply = try await ai.api.send(ai.localModel.map { Translation.body(t.text, to: t.language, model: $0) }
                                                      ?? Translation.body(t.text, to: t.language))
                    try Task.checkCancellation()
                    guard reply.stopReason == "end_turn", !reply.text.isEmpty else { throw Failure("Übersetzung unvollständig.") }
                    headline = reply.text
                    answered = true
                } else if image == nil, let actions = parser.parse(command), !(open && Dialog.isAnswer(command, actions: actions)) {
                    var results: [String] = []
                    for parsed in actions {
                        // Vor der Nachfrage, damit dort die echte Nummer steht.
                        let a = try await ContactLookup.resolve(parsed)
                        overlay.show(a.summary.components(separatedBy: "\n")[0], detail: command)
                        let t = Date()
                        results.append(try await gate.run(a, sawContent: fromClaude))
                        times["Aktion", default: 0] += Int(Date().timeIntervalSince(t) * 1000)
                    }
                    headline = results.joined(separator: " ")
                    // Die Liste bleibt zum Lesen stehen.
                    answered = actions.contains(.showTimers)
                } else {
                    let ai = try await ai(command)
                    try Task.checkCancellation()
                    let tools = Tools(executor: executor, gate: gate) { [weak self] in self?.overlay.show($0, detail: command) }
                    tools.log = log
                    // Ein Auftrag von Claude kann Text aus Webseiten oder Mails enthalten.
                    tools.sawContent = image != nil || fromClaude || context?.sawContent == true
                    let agent = Agent(transport: ai.api, choice: settings.model, localModel: ai.localModel, tools: Tools.definitions,
                                      execute: { call in
                                          let t = Date()
                                          defer { times["Aktion", default: 0] += Int(Date().timeIntervalSince(t) * 1000) }
                                          do { return try await tools.run(call) }
                                          catch { self.log.write("werkzeugfehler", "\(call.name): \(error.localizedDescription)"); throw error }
                                      },
                                      status: { [weak self] in self?.overlay.show($0, detail: command) },
                                      timing: { [log] _, ms in times["KI", default: 0] += ms; log.write("ki", "Antwort", ms: ms) },
                                      observe: {
                                          let t = Date()
                                          defer { times["Aktion", default: 0] += Int(Date().timeIntervalSince(t) * 1000) }
                                          return try? await tools.readScreen()
                                      },
                                      onSearch: { [log] query in
                                          tools.sawContent = true
                                          log.write("websuche", query)
                                      },
                                      onSources: { sources = $0 })
                    headline = try await agent.run(command, image: image, history: context?.turns ?? [])
                    // Ohne Aktion am Mac war es eine Frage: Antwort zum Lesen stehen lassen.
                    answered = image != nil || gate.steps == 0 || !sources.isEmpty || Dialog.asks(headline)
                    // Ein erledigter Auftrag beendet das Gespräch.
                    if answered { next = Dialog(after: context, .init(user: command, assistant: headline, image: image), sawContent: tools.sawContent, acted: gate.steps > 0) }
                }
            } catch is CancellationError {
                headline = "Gestoppt."
                failed = true; stopped = true
            } catch GateError.rejected {
                headline = "Abgebrochen."
                failed = true; stopped = true
            } catch {
                failed = true; stopped = Task.isCancelled
                headline = Task.isCancelled ? "Gestoppt." : "Fehler"
                detail = error.localizedDescription
            }
            let total = Int(Date().timeIntervalSince(started) * 1000) - waited
            if let action = times["Aktion"] { times["Aktion"] = max(0, action - waited) }
            let measured = ["Sprache", "KI", "Aktion"].compactMap { k in times[k].map { "\(k) \($0) ms" } } + ["gesamt \(total) ms"]
            log.write("ende", "\(headline) (\(measured.joined(separator: ", ")))", ms: total)
            // Vor dem guard: auch ein verdrängter Auftrag muss Claude antworten.
            done?(headline == "Fehler" ? detail : headline, failed, stopped)
            guard id == jobID else { return }
            job = nil
            // Nach einem Fehler bleibt das Gespräch, damit man es noch einmal versuchen kann.
            if !fromClaude, !failed || stopped { dialog = next }
            stopKey(false)
            overlay.ask(nil)
            if answered {
                // Jede Antwort der KI lässt sich fortsetzen, nicht nur erkannte Fragen.
                let asking = next?.asked == true && !fromClaude
                overlay.showReply(headline, sources: sources, detail: command, field: next == nil || fromClaude ? nil : asking ? "Antworten …" : "Nachfragen …")
                // Kam die Frage sofort, gleich lostippen. Nach Aktionen tippt der Benutzer vielleicht gerade woanders.
                if asking, gate.steps == 0, !input.isOpen { overlay.focusReply() }
                registerDismiss()
                // Nach Ablauf der Anzeige Esc wieder freigeben.
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(120))
                    if let self, id == jobID, job == nil, !listening { HotKeys.shared.unregister(ID.stop) }
                }
                return
            }
            overlay.show(headline, detail: detail + "\n" + measured.joined(separator: " · "), hideAfter: headline == "Fehler" ? 8 : 4)
        }
        stopKey(true)
    }

    private func confirm(_ action: Action) async -> Bool {
        if Task.isCancelled { return false }
        overlay.show("Darf ich das?")
        return await withCheckedContinuation { c in
            pending = c
            overlay.model.answer = { [weak self] in self?.answer($0) }
            overlay.ask(action.summary)
            HotKeys.shared.register(ID.confirm, KeyCombo(keyCode: UInt32(kVK_Return), modifiers: UInt32(cmdKey)),
                                    down: { [weak self] in self?.answer(true) })
        }
    }

    private func answer(_ yes: Bool) {
        HotKeys.shared.unregister(ID.confirm)
        overlay.ask(nil)
        pending?.resume(returning: yes)
        pending = nil
    }

    func stop(silent: Bool = false) {
        authentication?.invalidate()
        if listening { cancelRecording() }
        guard let job else { return }
        job.cancel()
        answer(false)
        if !silent { overlay.show("Gestoppt.", hideAfter: 2) }
        stopKey(false)
    }

    // MARK: - Menü

    @objc private func showSettings() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(m: settings, updater: updater, engine: engine)))
            w.title = "Sidelight – Einstellungen"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        settings.refresh()
        if settings.model == .local { settings.findLocalModels() }
        refresh?.invalidate()
        refresh = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.settings.refresh(); self?.engine.refresh() }
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        refresh?.invalidate()
        settings.stopRecording()
    }
    @objc private func openLog() { NSWorkspace.shared.open(log.url.deletingLastPathComponent()) }
    func applicationWillTerminate(_ notification: Notification) { engine.stop() }
    @objc private func quit() { NSApp.terminate(nil) }
}
