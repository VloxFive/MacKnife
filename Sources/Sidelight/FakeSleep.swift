import AppKit
import Carbon.HIToolbox
import CommonCrypto
import IOKit.pwr_mgt
import LocalAuthentication
import LocalAuthenticationEmbeddedUI
import Security
import SidelightCore

/// Bildschirme schwarz, Mac bleibt wach (z. B. für Fernsteuerung), Bedienung vor Ort gesperrt.
/// Ein Tastendruck oder Klick zeigt das Entsperren mit Touch ID oder eigenem Passwort, nach 30 s wird es wieder dunkel.
/// Kein Ersatz für die echte Bildschirmsperre: Wer den Mac neu startet, umgeht es.
@MainActor
final class FakeSleep: NSObject {
    static let hotKey = KeyCombo(keyCode: UInt32(kVK_ANSI_F), modifiers: UInt32(cmdKey | optionKey | controlKey))
    private static let oldApp = "com.vloxfive.fakesleep"

    private(set) var active = false
    var onChange: () -> Void = {}
    var onEvent: (LogText) -> Void = { _ in }

    private var unlocking = false
    private var assertions: [IOPMAssertionID] = []
    private var darkTimer: Timer?
    private var idleTimer: Timer?
    private var savedBrightness: [CGDirectDisplayID: Float] = [:]
    private var getBrightness: (@convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32)?
    private var setBrightness: (@convention(c) (CGDirectDisplayID, Float) -> Int32)?
    private let monitors = ExternalDDC()
    private var shields: [ShieldWindow] = []
    private var panel: NSView?
    private var touchArea: NSView?
    private var field: NSSecureTextField?
    private var label: NSTextField?
    private var context: LAContext?
    private var retryAfter = Date.distantPast
    private var layout = ""
    private var cursorHidden = false

    private var touchID: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) }

    override init() {
        super.init()
        if let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW) {
            if let f = dlsym(handle, "DisplayServicesGetBrightness") { getBrightness = unsafeBitCast(f, to: (@convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32).self) }
            if let f = dlsym(handle, "DisplayServicesSetBrightness") { setBrightness = unsafeBitCast(f, to: (@convention(c) (CGDirectDisplayID, Float) -> Int32).self) }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    // MARK: - An und aus

    func start() throws {
        guard !active else { return }
        // Beide hören auf dasselbe Kürzel und würden sich gegenseitig überdecken.
        #if !TESTLAUF
        guard NSRunningApplication.runningApplications(withBundleIdentifier: Self.oldApp).isEmpty else {
            throw Failure(L("Please quit the separate FakeSleep app first.", "Bitte beende zuerst die eigene App FakeSleep."))
        }
        #endif
        guard touchID || FakeSleepPassword.isSet else {
            throw Failure(L("Touch ID is not available right now. Set a Fake Sleep password in the settings first, otherwise you could not get back in.",
                            "Touch ID ist gerade nicht verfügbar. Leg zuerst in den Einstellungen ein Passwort für Fake Sleep fest, sonst kämst du nicht mehr hinein."))
        }
        for type in [kIOPMAssertionTypePreventUserIdleSystemSleep, kIOPMAssertionTypePreventUserIdleDisplaySleep] {
            var id: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "MacKnife: Fake Sleep" as CFString, &id) == kIOReturnSuccess { assertions.append(id) }
        }
        savedBrightness.removeAll()
        for id in displays() where CGDisplayIsBuiltin(id) != 0 {
            var value: Float = 0
            if let getBrightness, getBrightness(id, &value) == 0 { savedBrightness[id] = value }
        }
        active = true
        onChange()
        NSApp.activate(ignoringOtherApps: true)
        buildShields()
        NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching, .disableForceQuit, .disableSessionTermination,
                                     .disableHideApplication, .disableAppleMenu]
        goDark()
        #if TESTLAUF
        Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.end() } }
        #endif
    }

    func toggle() throws { active ? showUnlock() : try start() }

    private func goDark() {
        unlocking = false
        idleTimer?.invalidate(); idleTimer = nil
        context?.invalidate(); context = nil
        panel?.isHidden = true
        field?.stringValue = ""
        if let first = shields.first { first.makeFirstResponder(first.contentView) }
        cursor(hidden: true)
        for id in savedBrightness.keys { _ = setBrightness?(id, 0) }
        monitors.dim()
        blackout()
        darkTimer?.invalidate()
        darkTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.active, !self.unlocking else { return }
                self.blackout()
                self.stayInFront()
            }
        }
        stayInFront()
    }

    func showUnlock() {
        guard active, !unlocking else { return }
        unlocking = true
        onEvent("unlock shown")
        darkTimer?.invalidate(); darkTimer = nil
        CGDisplayRestoreColorSyncSettings()
        for (id, value) in savedBrightness { _ = setBrightness?(id, max(value, 0.4)) }
        monitors.restore(forget: false)
        cursor(hidden: false)
        NSApp.activate(ignoringOtherApps: true)
        shields.first?.makeKeyAndOrderFront(nil)
        panel?.isHidden = false
        let password = FakeSleepPassword.isSet
        label?.stringValue = touchID ? (password ? L("Touch ID or password", "Touch ID oder Passwort") : L("Put your finger on Touch ID", "Finger auf Touch ID legen"))
            : L("Enter your password", "Passwort eingeben")
        field?.isHidden = !password
        if let field, password { shields.first?.makeFirstResponder(field) }
        askTouchID()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.goDark() }
        }
    }

    private func askTouchID() {
        touchArea?.subviews.forEach { $0.removeFromSuperview() }
        guard touchID, let touchArea else { return }
        let context = LAContext()
        self.context = context
        let view = LAAuthenticationView(context: context)
        view.frame = touchArea.bounds
        touchArea.addSubview(view)
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: L("end Fake Sleep", "Fake Sleep beenden")) { @Sendable [weak self] ok, _ in
            Task { @MainActor in
                // Eine Antwort von vorhin zählt nicht mehr.
                guard let self, self.context === context else { return }
                self.onEvent(ok ? "Touch ID ok" : "Touch ID failed")
                if ok { self.end() } else { self.label?.stringValue = L("Touch ID failed.", "Touch ID fehlgeschlagen.") }
            }
        }
    }

    @objc private func passwordEntered(_ sender: NSSecureTextField) {
        guard unlocking else { return }
        let input = sender.stringValue
        sender.stringValue = ""
        guard Date() >= retryAfter else { label?.stringValue = L("Wait a moment …", "Kurz warten …"); return }
        if FakeSleepPassword.verify(input) { onEvent("password ok"); return end() }
        // Bremse gegen Durchprobieren.
        retryAfter = Date().addingTimeInterval(3)
        label?.stringValue = L("Wrong password", "Falsches Passwort")
        idleTimer?.fireDate = Date().addingTimeInterval(30)
    }

    /// Nur nach erfolgreichem Entsperren (oder der Zeitgrenze im Testlauf) aufrufen.
    func end() {
        guard active else { return }
        darkTimer?.invalidate(); darkTimer = nil
        idleTimer?.invalidate(); idleTimer = nil
        context?.invalidate(); context = nil
        CGDisplayRestoreColorSyncSettings()
        for (id, value) in savedBrightness { _ = setBrightness?(id, value) }
        savedBrightness.removeAll()
        monitors.restore(forget: true)
        NSApp.presentationOptions = []
        shields.forEach { $0.orderOut(nil) }
        shields.removeAll()
        panel = nil; touchArea = nil; field = nil; label = nil
        cursor(hidden: false)
        assertions.forEach { IOPMAssertionRelease($0) }
        assertions.removeAll()
        active = false
        unlocking = false
        onChange()
        // Zurück zur App, in der man vorher war.
        NSApp.hide(nil)
        NSApp.unhideWithoutActivation()
    }

    // MARK: - Fenster

    private func buildShields() {
        layout = screenLayout()
        shields.forEach { $0.orderOut(nil) }
        shields.removeAll()
        for (index, screen) in NSScreen.screens.enumerated() {
            let window = ShieldWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
            window.isReleasedWhenClosed = false
            window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            window.backgroundColor = .black
            window.isOpaque = true
            window.hasShadow = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.setFrame(screen.frame, display: true)
            let view = ShieldView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.black.cgColor
            view.onInteraction = { [weak self] in self?.showUnlock() }
            window.contentView = view
            if index == 0 { addPanel(to: view) }
            shields.append(window)
        }
        shields.first?.makeKeyAndOrderFront(nil)
        shields.dropFirst().forEach { $0.orderFrontRegardless() }
        shields.first?.makeFirstResponder(shields.first?.contentView)
    }

    private func addPanel(to parent: NSView) {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        let title = NSTextField(labelWithString: L("Fake Sleep is on", "Fake Sleep ist an"))
        title.font = .systemFont(ofSize: 22, weight: .semibold)
        title.textColor = .white
        let touch = NSView(frame: NSRect(x: 0, y: 0, width: 64, height: 64))
        touch.translatesAutoresizingMaskIntoConstraints = false
        let password = NSSecureTextField()
        password.placeholderString = L("Password", "Passwort")
        password.target = self
        password.action = #selector(passwordEntered(_:))
        password.translatesAutoresizingMaskIntoConstraints = false
        let status = NSTextField(labelWithString: "")
        status.textColor = .lightGray
        [title, touch, password, status].forEach { stack.addArrangedSubview($0) }
        parent.addSubview(stack)
        NSLayoutConstraint.activate([
            touch.widthAnchor.constraint(equalToConstant: 64), touch.heightAnchor.constraint(equalToConstant: 64),
            password.widthAnchor.constraint(equalToConstant: 240),
            stack.centerXAnchor.constraint(equalTo: parent.centerXAnchor), stack.centerYAnchor.constraint(equalTo: parent.centerYAnchor),
        ])
        stack.isHidden = true
        panel = stack; touchArea = touch; field = password; label = status
    }

    @objc private func screensChanged() {
        guard active, screenLayout() != layout else { return }
        let was = unlocking
        buildShields()
        unlocking = false
        was ? showUnlock() : goDark()
    }

    // MARK: - Hilfen

    /// Eingaben vor Ort sollen hier landen, nicht in der App dahinter.
    private func stayInFront() {
        guard active, !NSApp.isActive else { return }
        NSApp.activate(ignoringOtherApps: true)
        shields.first?.makeKeyAndOrderFront(nil)
    }

    /// `NSCursor.hide` zählt mit: genauso oft zeigen wie verstecken.
    private func cursor(hidden: Bool) {
        guard hidden != cursorHidden else { return }
        cursorHidden = hidden
        hidden ? NSCursor.hide() : NSCursor.unhide()
    }

    private func screenLayout() -> String { NSScreen.screens.map { "\($0.frame)" }.joined(separator: "|") }

    private func blackout() { for id in displays() { CGSetDisplayTransferByFormula(id, 0, 0, 1, 0, 0, 1, 0, 0, 1) } }

    private func displays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        return Array(ids.prefix(Int(count)))
    }
}

// MARK: - Eigenes Passwort (nur als PBKDF2-Hash im Schlüsselbund)

enum FakeSleepPassword {
    static let minimum = 6
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: AppHome.id + ".fakesleep", kSecAttrAccount as String: "unlock-password"]
    private static let salt = 16, length = 32

    /// Liest nichts und löst keine Nachfrage aus.
    static var isSet: Bool { SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess }

    static func set(_ password: String) -> Bool {
        var random = [UInt8](repeating: 0, count: salt)
        guard SecRandomCopyBytes(kSecRandomDefault, salt, &random) == errSecSuccess, let hash = derive(password, random) else { return false }
        return SecretItem.save(Data(random + hash), query) == errSecSuccess
    }
    static func remove() { SecretItem.remove(query) }

    static func verify(_ password: String) -> Bool {
        var q = query
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data, data.count == salt + length,
              let hash = derive(password, Array(data.prefix(salt))) else { return false }
        // Vergleich in konstanter Zeit.
        return zip(hash, data.suffix(length)).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private static func derive(_ password: String, _ salt: [UInt8]) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: length)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count, salt, salt.count,
                                          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 300_000, &out, out.count)
        return status == kCCSuccess ? out : nil
    }
}

// MARK: - Externe Monitore per DDC/CI (Helligkeit über das Kabel, Apple Silicon)

private typealias AVCreate = @convention(c) (CFAllocator?, io_service_t) -> OpaquePointer?
private typealias AVWriteI2C = @convention(c) (OpaquePointer, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
private typealias AVReadI2C = @convention(c) (OpaquePointer, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

final class ExternalDDC: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.sidelight.ddc")
    private var create: AVCreate?
    private var writeI2C: AVWriteI2C?
    private var readI2C: AVReadI2C?
    private var services: [OpaquePointer] = []
    private var saved: [Int: [UInt8: UInt16]] = [:]   // Monitor -> (VCP -> ursprünglicher Wert)
    /// 0x10 = Helligkeit, 0x12 = Kontrast
    private let dimCodes: [UInt8] = [0x10, 0x12]

    init() {
        guard let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else { return }
        if let f = dlsym(h, "IOAVServiceCreateWithService") { create = unsafeBitCast(f, to: AVCreate.self) }
        if let f = dlsym(h, "IOAVServiceWriteI2C") { writeI2C = unsafeBitCast(f, to: AVWriteI2C.self) }
        if let f = dlsym(h, "IOAVServiceReadI2C") { readI2C = unsafeBitCast(f, to: AVReadI2C.self) }
    }

    /// Sucht alle extern angeschlossenen Monitore.
    private func discover() {
        services.removeAll()
        guard let create = create else { return }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            let location = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String
            if location == "External", let svc = create(kCFAllocatorDefault, entry) {
                services.append(svc)
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(iterator)
        }
    }

    private func write(_ svc: OpaquePointer, vcp: UInt8, value: UInt16) -> Bool {
        guard let writeI2C = writeI2C else { return false }
        var packet: [UInt8] = [0x84, 0x03, vcp, UInt8(value >> 8), UInt8(value & 0xFF), 0]
        packet[5] = packet[0..<5].reduce(0x6E ^ 0x51) { $0 ^ $1 }
        var ok = false
        for _ in 0..<2 {   // Manche Monitore verschlucken den ersten Befehl
            ok = packet.withUnsafeMutableBytes { writeI2C(svc, 0x37, 0x51, $0.baseAddress!, 6) } == kIOReturnSuccess || ok
            usleep(30_000)
        }
        return ok
    }

    private func read(_ svc: OpaquePointer, vcp: UInt8) -> UInt16? { ask(svc, vcp: vcp)?.now }
    private func ask(_ svc: OpaquePointer, vcp: UInt8) -> (now: UInt16, most: UInt16)? {
        guard let writeI2C = writeI2C, let readI2C = readI2C else { return nil }
        for _ in 0..<3 {
            var request: [UInt8] = [0x82, 0x01, vcp, 0]
            request[3] = request[0..<3].reduce(0x6E ^ 0x51) { $0 ^ $1 }
            guard request.withUnsafeMutableBytes({ writeI2C(svc, 0x37, 0x51, $0.baseAddress!, 4) }) == kIOReturnSuccess else { continue }
            usleep(50_000)
            var reply = [UInt8](repeating: 0, count: 12)
            guard reply.withUnsafeMutableBytes({ readI2C(svc, 0x37, 0x51, $0.baseAddress!, 12) }) == kIOReturnSuccess else { continue }
            // Antwort: ... [4]=VCP, [6..7]=Max, [8..9]=aktueller Wert
            if reply[4] == vcp { return (UInt16(reply[8]) << 8 | UInt16(reply[9]), UInt16(reply[6]) << 8 | UInt16(reply[7])) }
            usleep(30_000)
        }
        return nil
    }

    /// Helligkeit von 0 bis 1 und der größte Wert, den der Monitor kennt. nil: Er lässt sich nicht einstellen oder es sind mehrere, dann ist unklar, welcher gemeint ist.
    func brightness(_ done: @escaping @Sendable ((value: Double, most: Double)?) -> Void) {
        queue.async {
            self.discover()
            guard self.services.count == 1, let (now, most) = self.ask(self.services[0], vcp: 0x10), most > 0 else { return done(nil) }
            done((min(1, Double(now) / Double(most)), Double(most)))
        }
    }
    /// Der Monitor braucht für jeden Wert einen Moment. Deshalb immer nur den neuesten schicken.
    func set(_ value: Double, most: Double) {
        wishes.withLock { wish = UInt16((min(1, max(0, value)) * most).rounded()) }
        queue.async {
            guard let v = self.wishes.withLock({ let w = self.wish; self.wish = nil; return w }), let svc = self.services.first else { return }
            _ = self.write(svc, vcp: 0x10, value: v)
        }
    }
    private let wishes = NSLock()
    private var wish: UInt16?

    /// Merkt sich die aktuelle Helligkeit und dreht auf 0.
    func dim() {
        queue.async {
            self.discover()
            for (i, svc) in self.services.enumerated() {
                for vcp in self.dimCodes {
                    if self.saved[i]?[vcp] == nil, let current = self.read(svc, vcp: vcp) {
                        self.saved[i, default: [:]][vcp] = current
                    }
                    _ = self.write(svc, vcp: vcp, value: 0)
                }
            }
        }
    }

    /// Stellt die gemerkten Werte wieder her (unbekannt -> 50).
    func restore(forget: Bool) {
        queue.async {
            if self.services.isEmpty { self.discover() }
            for (i, svc) in self.services.enumerated() {
                for vcp in self.dimCodes {
                    let value = self.saved[i]?[vcp] ?? 50
                    _ = self.write(svc, vcp: vcp, value: value)
                }
            }
            if forget { self.saved.removeAll() }
        }
    }
}

// MARK: - Schwarze Sperr-Fenster

private final class ShieldWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class ShieldView: NSView {
    var onInteraction: (() -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) { onInteraction?() }
    override func rightMouseDown(with event: NSEvent) { onInteraction?() }
    override func keyDown(with event: NSEvent) { onInteraction?() }
    override func scrollWheel(with event: NSEvent) {}
}
