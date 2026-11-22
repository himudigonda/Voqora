import Carbon.HIToolbox
import CoreGraphics

/// Virtual keycodes for ⌘-shortcuts in the user's current keyboard layout.
///
/// Synthesized shortcuts used the ANSI keycodes (0x09 for V, 0x08 for C). Apps
/// match ⌘-shortcuts by the character the layout produces with ⌘ held, so on
/// Dvorak keycode 0x09 is ⌘K and on Workman it is ⌘C: Voqora's paste ran
/// some other command and the transcript never arrived. "Dvorak – QWERTY ⌘"
/// layouts remap only while ⌘ is held, which the ⌘-modified lookup handles.
enum KeyboardLayoutKeyCodes {
    static let ansiV: CGKeyCode = 0x09
    static let ansiC: CGKeyCode = 0x08

    static var paste: CGKeyCode {
        commandKeyCode(for: "v") ?? ansiV
    }

    static var copy: CGKeyCode {
        commandKeyCode(for: "c") ?? ansiC
    }

    /// The keycode that types `character` while ⌘ is held, or nil if no key does.
    static func commandKeyCode(for character: Character) -> CGKeyCode? {
        let target = String(character).lowercased()
        return withCurrentLayout { layout in
            (0 ..< 128).first { code in
                translate(layout, keyCode: UInt16(code)) == target
            }.map { CGKeyCode($0) }
        } ?? nil
    }

    /// The character `keyCode` produces with ⌘ held in the current layout.
    static func commandCharacter(for keyCode: CGKeyCode) -> String? {
        withCurrentLayout { layout in
            translate(layout, keyCode: keyCode)
        } ?? nil
    }

    private static func withCurrentLayout<T>(_ body: (UnsafePointer<UCKeyboardLayout>) -> T) -> T? {
        // Input methods (Japanese, Chinese) have no Unicode layout data of their
        // own; the ASCII-capable layout is what their ⌘-shortcuts resolve through.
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
