import Carbon.HIToolbox
import CoreGraphics

/// Synthesized ⌘-shortcuts need the layout's keycode: ANSI 0x09 is ⌘K on Dvorak and ⌘C on Workman.
enum KeyboardLayoutKeyCodes {
    static let ansiV: CGKeyCode = 0x09
    static let ansiC: CGKeyCode = 0x08

    static var paste: CGKeyCode {
        commandKeyCode(for: "v") ?? ansiV
    }

    static var copy: CGKeyCode {
        commandKeyCode(for: "c") ?? ansiC
    }

    static func commandKeyCode(for character: Character) -> CGKeyCode? {
        let target = String(character).lowercased()
        return withCurrentLayout { layout in
            (0 ..< 128).first { code in
                translate(layout, keyCode: UInt16(code)) == target
            }.map { CGKeyCode($0) }
        } ?? nil
    }

    static func commandCharacter(for keyCode: CGKeyCode) -> String? {
        withCurrentLayout { layout in
            translate(layout, keyCode: keyCode)
        } ?? nil
    }

    private static func withCurrentLayout<T>(_ body: (UnsafePointer<UCKeyboardLayout>) -> T) -> T? {
        // Input methods have no Unicode layout data; their ⌘-shortcuts resolve through the ASCII layout.
        let sources = [TISCopyCurrentKeyboardLayoutInputSource(), TISCopyCurrentASCIICapableKeyboardLayoutInputSource()]
        for candidate in sources {
            guard let source = candidate?.takeRetainedValue(),
                  let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
            else { continue }
            let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
            let result: T? = data.withUnsafeBytes { buffer in
                guard let base = buffer.baseAddress else { return nil }
                return body(base.assumingMemoryBound(to: UCKeyboardLayout.self))
            }
            if let result {
                return result
            }
        }
        return nil
    }

    private static func translate(_ layout: UnsafePointer<UCKeyboardLayout>, keyCode: UInt16) -> String? {
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let modifiers = UInt32((cmdKey >> 8) & 0xFF)
        let status = UCKeyTranslate(
            layout,
            keyCode,
            UInt16(kUCKeyActionDown),
            modifiers,
            UInt32(LMGetKbdType()),
            OptionBits(kUCKeyTranslateNoDeadKeysBit),
            &deadKeyState,
            characters.count,
            &length,
            &characters
        )
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length).lowercased()
    }
}
