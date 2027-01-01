import AppKit
import SidelightCore
import SwiftUI

/// Sperrt Tastatur, Sondertasten und Trackpad-Gesten, damit man den Mac putzen kann. Die Maus bleibt an:
/// Beendet wird mit einem großen Knopf oder von selbst nach Ablauf der Zeit, also nie nur über die Tastatur.
@MainActor
final class CleaningMode: NSObject, ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var left = 0
    @Published fileprivate var holding = false
    static let seconds = AppHome.isTest ? 20 : 120
    static let hold = 1.0
    var onChange: () -> Void = {}
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var timer: Timer?
    private var windows: [NSWindow] = []
    private var release: Task<Void, Never>?

    /// 14: Sondertasten wie Lautstärke und Helligkeit. 29 bis 32, 34: Gesten auf dem Trackpad.
    private static let extra: [UInt32] = [14, 18, 19, 20, 29, 30, 31, 32, 34]

    func start() throws {
        guard !active else { return }
        guard AXIsProcessTrusted() else {
            throw Failure(L("Cleaning Mode needs Accessibility: Settings › Permissions.", "Der Putzmodus braucht die Bedienungshilfen: Einstellungen › Berechtigungen."))
        }
        var mask = CGEventMask(0)
        for type in [CGEventType.keyDown, .keyUp, .flagsChanged, .scrollWheel, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp].map(\.rawValue) + Self.extra { mask |= 1 << CGEventMask(type) }
        let callback: CGEventTapCallBack = { _, type, event, ref in
            // macOS schaltet langsame Filter ab. Dann sofort wieder an, sonst tippt der Lappen.
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                let me = Unmanaged<CleaningMode>.fromOpaque(ref!).takeUnretainedValue()
                MainActor.assumeIsolated { if let tap = me.tap { CGEvent.tapEnable(tap: tap, enable: true) } }
                return Unmanaged.passUnretained(event)
            }
            return nil
        }
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            throw Failure(L("macOS did not let MacKnife lock the keyboard. Turn Accessibility for MacKnife off and on again.", "macOS lässt MacKnife die Tastatur nicht sperren. Bedienungshilfen für MacKnife einmal aus- und wieder einschalten."))
        }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        active = true
        left = Self.seconds
        showWindows()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.left -= 1
                if self.left <= 0 { self.stop() }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        NotificationCenter.default.addObserver(self, selector: #selector(showWindows), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // Nach dem Zuklappen oder Sperren muss die Tastatur fürs Passwort wieder gehen.
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(stop), name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(stop), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(stop), name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        onChange()
    }

    @objc func stop() {
        guard active else { return }
        timer?.invalidate(); timer = nil
        release?.cancel(); release = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        windows.forEach { $0.orderOut(nil) }
        windows = []
        active = false; holding = false
        onChange()
    }

    /// Halten statt klicken: Ein Lappen auf dem Trackpad klickt leicht einmal.
    func press(_ down: Bool) {
        release?.cancel(); release = nil
        holding = down
        guard down else { return }
        release = Task {
            try? await Task.sleep(for: .seconds(Self.hold))
            if !Task.isCancelled { stop() }
        }
    }

    @objc private func showWindows() {
        windows.forEach { $0.orderOut(nil) }
        windows = NSScreen.screens.map { screen in
            let w = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.level = .screenSaver
            w.backgroundColor = .black
            w.hidesOnDeactivate = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.contentView = FirstClickHost(rootView: CleaningView(m: self))
            w.setFrame(screen.frame, display: true)
            w.orderFrontRegardless()
            return w
        }
    }
}

/// Der erste Klick zählt, auch wenn MacKnife nicht die aktive App ist.
final class FirstClickHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct CleaningView: View {
    @ObservedObject var m: CleaningMode
    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "bubbles.and.sparkles").font(.system(size: 54)).foregroundStyle(.cyan)
            Text(L("Cleaning Mode", "Putzmodus")).font(.largeTitle.weight(.semibold))
            Text(L("The keyboard is off. Wipe away.", "Die Tastatur ist aus. Du kannst putzen.")).font(.title3).foregroundStyle(.secondary)
            Text(m.holding ? L("Keep holding …", "Weiter halten …") : L("Hold to finish", "Zum Beenden halten"))
                .font(.title3.weight(.medium)).frame(width: 300, height: 64)
                .glassFill(.buttons, Capsule(), tint: m.holding ? .cyan.opacity(0.7) : .white.opacity(0.18), plain: m.holding ? Color.cyan.opacity(0.7) : .white.opacity(0.18))
                .contentShape(Capsule())
                .onLongPressGesture(minimumDuration: 600, maximumDistance: 400, perform: {}, onPressingChanged: { m.press($0) })
                .accessibilityAddTraits(.isButton).accessibilityAction { m.stop() }
            Text(L("Ends by itself in \(m.left) s", "Endet von selbst in \(m.left) s")).monospacedDigit().foregroundStyle(.secondary)
            Text(L("Do not hold the Touch ID key down: after a few seconds the Mac turns off, and no app can prevent that.", "Die Taste mit Touch ID nicht gedrückt halten: Nach einigen Sekunden geht der Mac aus, das kann keine App verhindern."))
                .font(.callout).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(.black).environment(\.colorScheme, .dark).environment(\.look, PanelStyle.load())
    }
}
