import AVFoundation
import SidelightCore

/// Hört lokal auf „Jarvis“. Aufwachwort und Befehl laufen in derselben Aufnahme, damit kein Wort fehlt.
@MainActor
final class WakeListener {
    var name = "Jarvis" {
        didSet {
            dictation.vocabulary = [name]
            if active { restart() }
        }
    }
    var onWake: () -> Void = {}
    var onText: (String) -> Void = { _ in }
    /// "" heißt: gerufen, aber nichts gesagt.
    var onCommand: (String) -> Void = { _ in }
    private let dictation = Dictation()
    private var active = false
    private var generation = 0
    private var chain: Task<Void, Never>?
    private var silence: Task<Void, Never>?
    private var heard = false

    init() {
        dictation.vocabulary = [name]
        // Neues Mikrofon (z. B. AirPods) hält die Aufnahme an.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.active { self.restart() } }
        }
    }

    func set(active on: Bool) {
        guard on != active else { return }
        active = on
        restart()
    }

    /// Beendet die laufende Aufnahme und beginnt, falls aktiv, eine neue.
    func restart() {
        generation += 1
        let id = generation
        silence?.cancel()
        heard = false
        let previous = chain
        chain = Task {
            await previous?.value
            dictation.cancel()
            guard active, id == generation else { return }
            do {
                try await dictation.start(onReady: {}, onText: { [weak self] in self?.receive($0, id) })
            } catch {
                dictation.cancel()
                // Mikrofon gerade nicht verfügbar: später noch einmal.
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(10))
                    if let self, id == generation { restart() }
                }
            }
        }
    }

    private func receive(_ text: String, _ id: Int) {
        guard id == generation else { return }
        let command = WakeWord.command(text, name: name)
        // Die Erkennung korrigiert sich manchmal: einmal gehört bleibt gehört.
        if command == nil && heard { return }
        silence?.cancel()
        if let command {
            if !heard { heard = true; onWake() }
            onText(command)
        }
        // Stille = Befehl zu Ende. Nach dem bloßen Namen bleibt mehr Zeit.
        let wait = command == nil ? 3.0 : command == "" ? 5.0 : 1.3
        silence = Task {
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, id == generation else { return }
            if let command {
                restart()
                onCommand(command)
            } else if text.count > 1000 {
                // Lange Mitschrift verwerfen.
                restart()
            }
        }
    }
}
