import AppKit
import SidelightCore
import Carbon.HIToolbox

struct KeyCombo: Equatable {
    var keyCode: UInt32
    var modifiers: UInt32  // Carbon-Flags

    static let optionSpace = KeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey))

    static func load(_ key: String) -> KeyCombo {
        guard let a = UserDefaults.standard.array(forKey: key) as? [Int], a.count == 2 else { return .optionSpace }
        return KeyCombo(keyCode: UInt32(a[0]), modifiers: UInt32(a[1]))
    }
    func save(_ key: String) { UserDefaults.standard.set([Int(keyCode), Int(modifiers)], forKey: key) }

    init(keyCode: UInt32, modifiers: UInt32) { self.keyCode = keyCode; self.modifiers = modifiers }
    init?(event: NSEvent) {
        let f = event.modifierFlags
        var m = 0
        if f.contains(.command) { m |= cmdKey }
        if f.contains(.option) { m |= optionKey }
        if f.contains(.control) { m |= controlKey }
        if f.contains(.shift) { m |= shiftKey }
        // Ohne Zusatztaste würde das Kürzel normales Tippen abfangen.
        guard m & (cmdKey | optionKey | controlKey) != 0 else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(m))
    }

    var title: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + (Keys.name(for: UInt16(keyCode)) ?? L("Key \(keyCode)", "Taste \(keyCode)"))
    }
}

/// Globale Kürzel über Carbon: braucht keine Berechtigung und meldet Drücken und Loslassen.
@MainActor
final class HotKeys {
    static let shared = HotKeys()
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: (down: () -> Void, up: () -> Void)] = [:]

    /// Während Fake Sleep zählt nur dieses eine Kürzel, sonst käme man an der Sperre vorbei.
    var only: UInt32?

    private init() {
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            MainActor.assumeIsolated {
                if let only = HotKeys.shared.only, only != id.id { return }
                if let h = HotKeys.shared.handlers[id.id] { pressed ? h.down() : h.up() }
            }
            return noErr
        }, 2, &specs, nil, nil)
    }

    @discardableResult
    func register(_ id: UInt32, _ combo: KeyCombo, down: @escaping () -> Void, up: @escaping () -> Void = {}) -> Bool {
        unregister(id)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, EventHotKeyID(signature: 0x5344_4C54, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs[id] = ref
        handlers[id] = (down, up)
        return true
    }
    func unregister(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        handlers[id] = nil
    }
}
