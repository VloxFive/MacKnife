import AppKit
import SidelightCore
import SwiftUI

/// Alles zur eigenen lokalen KI: laden, Status, Eckdaten, löschen.
struct LocalEngineView: View {
    @ObservedObject var e: LocalEngine

    var body: some View {
        status
        if !e.error.isEmpty { Text(e.error).foregroundStyle(.red) }
        info(L("Model", "Modell"), L("\(e.ai.title) by \(e.ai.maker), \(e.ai.license) license", "\(e.ai.title) von \(e.ai.maker), Lizenz \(e.ai.license)"))
        info(L("Storage", "Speicherplatz"), e.state == .ready ? L("\(BuiltInAI.gigabytes(e.diskUse)) used, \(BuiltInAI.gigabytes(e.freeSpace)) free", "\(BuiltInAI.gigabytes(e.diskUse)) belegt, \(BuiltInAI.gigabytes(e.freeSpace)) frei")
             : L("\(BuiltInAI.gigabytes(e.ai.downloadSize)) download, \(BuiltInAI.gigabytes(e.freeSpace)) free", "\(BuiltInAI.gigabytes(e.ai.downloadSize)) Download, \(BuiltInAI.gigabytes(e.freeSpace)) frei"))
        info(L("Memory", "Arbeitsspeicher"), L("\(e.ai.memory), only while it runs. Your Mac has \(ProcessInfo.processInfo.physicalMemory >> 30) GB.", "\(e.ai.memory), nur solange sie läuft. Dein Mac hat \(ProcessInfo.processInfo.physicalMemory >> 30) GB."))
        info(L("Can do", "Kann"), L("Tasks on your Mac, answer questions, read images", "Aufträge am Mac, Fragen beantworten, Bilder lesen"))
        info(L("Can’t do", "Kann nicht"), L("Search the web. Answers can be wrong.", "Im Internet suchen. Antworten können falsch sein."))
        info(L("Privacy", "Datenschutz"), L("Your requests stay on your Mac. Only the download needs the internet.", "Deine Aufträge bleiben auf dem Mac. Internet braucht nur der Download."))
        info(L("Cost", "Kosten"), L("None, no API key needed", "Keine, kein API-Key nötig"))
        HStack {
            Link(L("View Model Online", "Modell im Internet ansehen"), destination: e.ai.source)
            Spacer()
            if FileManager.default.fileExists(atPath: e.folder.path) {
                Button(L("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.activateFileViewerSelecting([e.folder]) }
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch e.state {
        case .missing:
            HStack {
                Text(e.loaded > 0 ? L("Download paused at \(BuiltInAI.gigabytes(e.loaded))", "Download angehalten bei \(BuiltInAI.gigabytes(e.loaded))") : L("Not downloaded yet", "Noch nicht geladen"))
                Spacer()
                if e.loaded > 0 { delete }
                Button(e.loaded > 0 ? L("Resume Download", "Weiter laden") : L("Download", "Laden") + " (\(BuiltInAI.gigabytes(e.ai.downloadSize)))") { e.install() }
                    .buttonStyle(.borderedProminent)
            }
        case .loading, .checking:
            HStack {
                ProgressView(value: Double(min(e.loaded, e.ai.downloadSize)), total: Double(e.ai.downloadSize)) {
                    Text(e.state == .checking ? L("Checking the file …", "Prüfe die Datei …") : L("Downloading \(BuiltInAI.gigabytes(e.loaded)) of \(BuiltInAI.gigabytes(e.ai.downloadSize))", "Lade \(BuiltInAI.gigabytes(e.loaded)) von \(BuiltInAI.gigabytes(e.ai.downloadSize))"))
                }
                Button(L("Pause", "Anhalten"), action: e.cancelInstall)
            }
        case .ready:
            HStack {
                Image(systemName: "circle.fill").font(.caption2).foregroundStyle(e.running ? .green : .secondary)
                Text(e.running ? L("Running", "Läuft") + (e.memory > 0 ? L(", using \(BuiltInAI.gigabytes(e.memory)) of memory", ", belegt \(BuiltInAI.gigabytes(e.memory)) Arbeitsspeicher") : "")
                     : L("Ready, starts with your next request", "Bereit, startet beim nächsten Auftrag"))
                Spacer()
                if e.running { Button(L("Stop", "Beenden"), action: e.stop) }
                delete
            }
            Text(L("Sidelight stops it after \(LocalEngine.idleMinutes) minutes without a request.", "Nach \(LocalEngine.idleMinutes) Minuten ohne Auftrag beendet Sidelight sie von selbst.")).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var delete: some View {
        Button(L("Delete …", "Löschen …"), role: .destructive) { e.askDelete = true }
            .confirmationDialog(L("Delete local AI?", "Lokale KI löschen?"), isPresented: $e.askDelete) {
                Button(L("Delete", "Löschen"), role: .destructive, action: e.remove)
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: {
                Text(L("This frees \(BuiltInAI.gigabytes(e.diskUse)). You can download it again at any time.", "Das gibt \(BuiltInAI.gigabytes(e.diskUse)) frei. Du kannst sie jederzeit neu laden."))
            }
    }

    private func info(_ title: String, _ text: String) -> some View {
        LabeledContent(title) { Text(text).multilineTextAlignment(.trailing) }
    }
}
