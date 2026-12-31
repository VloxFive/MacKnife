import AppKit
import SidelightCore
import Sparkle

/// Updates in der App über Sparkle. Adresse und öffentlicher Schlüssel stehen in Info.plist (SUFeedURL, SUPublicEDKey).
@MainActor
final class Updater: NSObject, ObservableObject, SPUStandardUserDriverDelegate {
    let menuItem = NSMenuItem(title: "", action: #selector(check), keyEquivalent: "")
    /// Im Hintergrund gefunden: Sidelight hat kein Dock-Symbol, ein Fenster hinter anderen Apps würde niemand sehen.
    var onFound: (String) -> Void = { _ in }
    /// Im Hintergrund gefundene Version, solange sie noch nicht installiert ist.
    private var found: String? { didSet { updateTitle(); onPending(found) } }
    /// nil, sobald es nichts mehr zu installieren gibt.
    var onPending: (String?) -> Void = { _ in }
    private var controller: SPUStandardUpdaterController!

    override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
        menuItem.target = self
        updateTitle()
    }

    func updateTitle() {
        menuItem.title = found.map { L("Install Update \($0) …", "Update auf \($0) installieren …") } ?? L("Check for Updates …", "Nach Updates suchen …")
    }

    func start() { controller.startUpdater() }

    @objc func check() { controller.checkForUpdates(nil) }

    var automatic: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { objectWillChange.send(); controller.updater.automaticallyChecksForUpdates = newValue }
    }

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }

    // MARK: - SPUStandardUserDriverDelegate (Sparkle ruft auf dem Hauptthread auf)

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Kurz nach dem Start zeigt Sparkle sein Fenster selbst. Sonst nur ein Hinweis, der nicht beim Arbeiten stört.
    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        let version = update.displayVersionString
        MainActor.assumeIsolated {
            found = version
            onFound(version)
        }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { found = nil }
    }
}
