import AppKit
import SidelightCore
import SwiftUI

/// Alles zur eigenen lokalen KI: laden, Status, Eckdaten, löschen.
struct LocalEngineView: View {
    @ObservedObject var e: LocalEngine

    var body: some View {
        status
        if !e.error.isEmpty { Text(e.error).foregroundStyle(.red) }
        info("Modell", "\(e.ai.title) von \(e.ai.maker), Lizenz \(e.ai.license)")
        info("Speicherplatz", e.state == .ready ? "\(BuiltInAI.gigabytes(e.diskUse)) belegt, \(BuiltInAI.gigabytes(e.freeSpace)) frei"
             : "\(BuiltInAI.gigabytes(e.ai.downloadSize)) Download, \(BuiltInAI.gigabytes(e.freeSpace)) frei")
        info("Arbeitsspeicher", "\(e.ai.memory), nur solange sie läuft. Dein Mac hat \(ProcessInfo.processInfo.physicalMemory >> 30) GB.")
        info("Kann", "Aufträge am Mac, Fragen beantworten, Bilder lesen")
        info("Kann nicht", "Im Internet suchen. Antworten können falsch sein.")
        info("Datenschutz", "Deine Aufträge bleiben auf dem Mac. Internet braucht nur der Download.")
        info("Kosten", "Keine, kein API-Key nötig")
        HStack {
            Link("Modell im Internet ansehen", destination: e.ai.source)
            Spacer()
            if FileManager.default.fileExists(atPath: e.folder.path) {
                Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([e.folder]) }
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch e.state {
        case .missing:
            HStack {
                Text(e.loaded > 0 ? "Download angehalten bei \(BuiltInAI.gigabytes(e.loaded))" : "Noch nicht geladen")
                Spacer()
                if e.loaded > 0 { delete }
                Button(e.loaded > 0 ? "Weiter laden" : "Laden (\(BuiltInAI.gigabytes(e.ai.downloadSize)))") { e.install() }
                    .buttonStyle(.borderedProminent)
            }
        case .loading, .checking:
            HStack {
                ProgressView(value: Double(min(e.loaded, e.ai.downloadSize)), total: Double(e.ai.downloadSize)) {
                    Text(e.state == .checking ? "Prüfe die Datei …" : "Lade \(BuiltInAI.gigabytes(e.loaded)) von \(BuiltInAI.gigabytes(e.ai.downloadSize))")
                }
                Button("Anhalten", action: e.cancelInstall)
            }
        case .ready:
            HStack {
                Image(systemName: "circle.fill").font(.caption2).foregroundStyle(e.running ? .green : .secondary)
                Text(e.running ? "Läuft" + (e.memory > 0 ? ", belegt \(BuiltInAI.gigabytes(e.memory)) Arbeitsspeicher" : "")
                     : "Bereit, startet beim nächsten Auftrag")
                Spacer()
                if e.running { Button("Beenden", action: e.stop) }
                delete
            }
            Text("Nach \(LocalEngine.idleMinutes) Minuten ohne Auftrag beendet Sidelight sie von selbst.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var delete: some View {
        Button("Löschen …", role: .destructive) { e.askDelete = true }
            .confirmationDialog("Lokale KI löschen?", isPresented: $e.askDelete) {
                Button("Löschen", role: .destructive, action: e.remove)
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Das gibt \(BuiltInAI.gigabytes(e.diskUse)) frei. Du kannst sie jederzeit neu laden.")
            }
    }

    private func info(_ title: String, _ text: String) -> some View {
        LabeledContent(title) { Text(text).multilineTextAlignment(.trailing) }
    }
}
