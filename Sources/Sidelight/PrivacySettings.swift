import AppKit
import SidelightCore
import SwiftUI

/// Knöpfe für das Protokoll. Ohne `@State`, denn das gibt es nur mit dem vollen Xcode.
@MainActor
final class LogControls: ObservableObject {
    let log: ActionLog
    @Published var askClear = false
    @Published var note = ""
    init(log: ActionLog) { self.log = log }
    func clear() { note = log.clear() ? L("Deleted.", "Gelöscht.") : L("Deleting failed.", "Löschen fehlgeschlagen.") }
}

/// Was auf dem Mac bleibt, was an wen geht, und das Protokoll. Ändert sich im Code eine Verbindung, gehört sie auch hierher
/// und in den Abschnitt „Privacy“ der README-Dateien.
struct PrivacySettings: View {
    let provider: Provider
    @ObservedObject var log: LogControls

    var body: some View {
        Section {
            item(L("Stays on this Mac", "Bleibt auf diesem Mac"),
                 L("Speech recognition, simple commands, settings, learned apps, the copy history, converted files, notifications and calendar events shown in the notch, window previews, commands you type in the notch and the log. API keys are in the macOS Keychain and go only to their own provider. MacKnife has no account, no ads and no usage statistics.",
                   "Spracherkennung, einfache Befehle, Einstellungen, gelernte Apps, der Kopierverlauf, umgewandelte Dateien, Mitteilungen und Termine in der Notch, die Fenster-Vorschau, in der Notch eingetippte Befehle und das Protokoll. API-Keys liegen im Schlüsselbund von macOS und gehen nur an den eigenen Anbieter. MacKnife hat kein Konto, keine Werbung und keine Nutzungsstatistik."))
            item(L("AI requests", "KI-Aufträge"), ai)
            item(L("Claude app and Claude Code", "Claude-App und Claude Code"),
                 L("Only if you set up the plugin: when Claude uses MacKnife, the window texts and screenshots it asks for go to Claude, even if Local AI is selected here. Touch ID comes first.",
                   "Nur wenn du das Plugin eingerichtet hast: Nutzt Claude MacKnife, gehen die angeforderten Fenstertexte und Screenshots an Claude, auch wenn hier die lokale KI gewählt ist. Vorher kommt Touch ID."))
            item(L("AI limits and approvals", "KI-Limits und Freigaben"),
                 L("For the limits, MacKnife starts the Claude Code installed on your Mac, which asks Anthropic with your own sign-in. If you connect an AI program, its questions reach MacKnife directly on this Mac and are not stored.",
                   "Für die Limits startet MacKnife das Claude Code auf deinem Mac, das mit deiner eigenen Anmeldung bei Anthropic nachfragt. Verbindest du ein KI-Programm, kommen seine Fragen direkt auf diesem Mac bei MacKnife an und werden nicht gespeichert."))
            item(L("Other connections", "Andere Verbindungen"),
                 L("• GitHub: update check, about once a day, can be turned off under General\n• huggingface.co, GitHub and ffmpeg.martin-riedl.de: only when you download the local AI or a tool for the converter\n• Apple: speech model for voice commands, and the speed test when you start it\nAs with any connection, these servers see your IP address. Websites, calls and messages go through the apps MacKnife opens for you.",
                   "• GitHub: Suche nach Updates, etwa einmal am Tag, unter „Allgemein“ abschaltbar\n• huggingface.co, GitHub und ffmpeg.martin-riedl.de: nur beim Laden der lokalen KI oder eines Werkzeugs für den Konverter\n• Apple: Sprachmodell für Sprachbefehle, und der Speedtest, wenn du ihn startest\nWie bei jeder Verbindung sehen diese Server deine IP-Adresse. Webseiten, Anrufe und Nachrichten laufen über die Apps, die MacKnife für dich öffnet."))
            VStack(alignment: .leading, spacing: 6) {
                item(L("Log", "Protokoll"),
                     L("Kept only on this Mac: kind of action, app, result and duration. No commands, texts, names, numbers or web addresses. Entries are deleted after \(ActionLog.maxDays) days.",
                       "Liegt nur auf diesem Mac: Art der Aktion, App, Ergebnis und Dauer. Keine Befehle, Texte, Namen, Nummern oder Webadressen. Einträge werden nach \(ActionLog.maxDays) Tagen gelöscht."))
                HStack {
                    Button(L("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.activateFileViewerSelecting([log.log.url]) }
                    Button(L("Delete Log …", "Protokoll löschen …"), role: .destructive) { log.askClear = true }
                    Text(log.note).font(.caption).foregroundStyle(.secondary)
                }
                .confirmationDialog(L("Delete all log entries?", "Alle Einträge im Protokoll löschen?"), isPresented: $log.askClear) {
                    Button(L("Delete", "Löschen"), role: .destructive) { log.clear() }
                }
            }
        }
    }

    private var ai: String {
        guard let server = provider.server else {
            return L("Local AI is selected: requests stay on this Mac. There is no fallback to an online AI.", "Die lokale KI ist gewählt: Aufträge bleiben auf diesem Mac. Auf eine KI im Internet wird nie ausgewichen.")
        }
        return L("Go to \(provider.company) (\(server)), and only when a request needs the AI: your request, the conversation so far and, depending on the task, window texts, screenshots, selections and web searches. Opening the command bar or speaking does not contact the provider yet.",
                 "Gehen an \(provider.company) (\(server)), und nur, wenn ein Auftrag die KI braucht: dein Auftrag, das bisherige Gespräch und je nach Aufgabe Fenstertexte, Screenshots, Ausschnitte und Websuchen. Die Leiste zu öffnen oder zu sprechen verbindet noch nicht mit dem Anbieter.")
    }

    private func item(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
