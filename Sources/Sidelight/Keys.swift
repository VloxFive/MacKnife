import AppKit
import SidelightCore
import Carbon.HIToolbox

/// Tastennamen <-> Tastencodes, passend zum aktuellen Tastaturlayout.
enum Keys {
    static let special: [String: CGKeyCode] = [
        "return": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53, "left": 123, "right": 124,
        "down": 125, "up": 126, "home": 115, "end": 119, "pageup": 116, "pagedown": 121, "forwarddelete": 117,
    ]

    static func code(for name: String) -> CGKeyCode? {
        if let c = special[name] { return c }
        return (0..<50).map { CGKeyCode($0) }.first { character(for: $0) == name }
    }

    static func name(for code: UInt16) -> String? {
        if code == 49 { return L("Space", "Leertaste") }
        if let s = special.first(where: { $0.value == code })?.key { return s }
        return character(for: CGKeyCode(code))?.uppercased()
    }

    private static func character(for code: CGKeyCode) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { raw in
            UCKeyTranslate(raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!, code, UInt16(kUCKeyActionDisplay), 0,
                           UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length).lowercased()
    }
}
