import AppKit
import SidelightCore

/// Laufende Timer. Leben länger als ein Auftrag.
// shortcut: nur im Speicher, beim Beenden der App sind sie weg. Speichern, sobald das stört.
@MainActor
final class Timers: ObservableObject {
    static let shared = Timers()
    private var running: [UUID: (timer: DispatchSourceTimer, seconds: Int, end: Date)] = [:] { didSet { objectWillChange.send(); onChange() } }
    /// Dauern der Timer, die gerade klingeln.
    private(set) var ringing: [Int] = [] { didSet { objectWillChange.send(); onChange() } }
    var onChange: () -> Void = {}
    /// Für Menü und Notch, der nächste zuerst.
    struct Entry: Identifiable { let id: UUID, seconds: Int, end: Date }
    var entries: [Entry] { running.map { Entry(id: $0.key, seconds: $0.value.seconds, end: $0.value.end) }.sorted { $0.end < $1.end } }
    func cancel(id: UUID) { running.removeValue(forKey: id)?.timer.cancel(); endActivity() }
    func silenceAlarm() { stopAlarm() }
    /// Verhindert, dass App Nap den Timer verzögert.
    private var activity: NSObjectProtocol?
    private let alarm = Overlay()
    private let sound = NSSound(named: "Glass")
    private var silence: Task<Void, Never>?

    private init() {
        alarm.atBottom = true
        alarm.model.close = { [weak self] in self?.stopAlarm() }
        sound?.loops = true
    }

    func start(seconds: Int) -> Date {
        let id = UUID()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        // Wanduhr: Nach dem Ruhezustand klingelt er sofort, statt die Zeit hinten anzuhängen.
        timer.schedule(wallDeadline: .now() + .seconds(seconds))
        timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.ring(id, seconds) } }
        let end = Date().addingTimeInterval(Double(seconds))
        running[id] = (timer, seconds, end)
        if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Timer läuft")
        }
        timer.resume()
        return end
    }

    func list() -> String {
        let lines = ringing.map { L("Finished: \(Action.duration($0))", "Abgelaufen: \(Action.duration($0))") } + running.values.sorted { $0.end < $1.end }.map {
            let left = max(1, Int($0.end.timeIntervalSinceNow.rounded(.up)))
            return L("\(Action.duration(left)) left (timer for \(Action.duration($0.seconds)), until \(AppLanguage.time($0.end)))", "Noch \(Action.duration(left)) (Timer über \(Action.duration($0.seconds)), bis \(AppLanguage.time($0.end)))")
        }
        return lines.isEmpty ? L("No timer is running.", "Es läuft kein Timer.") : lines.joined(separator: "\n")
    }

    /// Mit Dauer nur diesen einen Timer (den, der als nächster klingelt), ohne alle.
    func cancel(_ seconds: Int?) -> String {
        guard let seconds else {
            let n = running.count + (running.isEmpty && !ringing.isEmpty ? 1 : 0)
            running.values.forEach { $0.timer.cancel() }
            running = [:]
            endActivity()
            stopAlarm()
            return n == 0 ? L("No timer is running.", "Es läuft kein Timer.") : n == 1 ? L("Timer stopped.", "Timer gestoppt.") : L("\(n) timers stopped.", "\(n) Timer gestoppt.")
        }
        if ringing.contains(seconds) {
            stopAlarm()
        } else if let next = running.filter({ $0.value.seconds == seconds }).min(by: { $0.value.end < $1.value.end }) {
            running.removeValue(forKey: next.key)?.timer.cancel()
            endActivity()
        } else {
            return L("No timer for \(Action.duration(seconds)). Nothing stopped.", "Kein Timer mit \(Action.duration(seconds)). Nichts gestoppt.")
        }
        let rest = running.isEmpty ? "" : L(" \(running.count) still running.", " Noch \(running.count) aktiv.")
        return L("Stopped the timer for \(Action.duration(seconds)).", "Timer mit \(Action.duration(seconds)) gestoppt.") + rest
    }

    private func ring(_ id: UUID, _ seconds: Int) {
        running.removeValue(forKey: id)?.timer.cancel()
        ringing.append(seconds)
        endActivity()
        alarm.model.alarm = true
        alarm.show(L("⏰ Time’s up", "⏰ Timer abgelaufen"), detail: Action.duration(seconds))
        sound?.stop()
        sound?.play()
        silence?.cancel()
        // Nach einer Minute Ruhe geben, die Anzeige bleibt stehen.
        silence = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            if !Task.isCancelled { self?.sound?.stop() }
        }
    }

    private func stopAlarm() {
        silence?.cancel()
        sound?.stop()
        ringing = []
        alarm.model.alarm = false
        alarm.hide()
    }

    private func endActivity() {
        guard running.isEmpty, let activity else { return }
        ProcessInfo.processInfo.endActivity(activity)
        self.activity = nil
    }
}
