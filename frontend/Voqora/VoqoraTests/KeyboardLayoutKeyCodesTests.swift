@testable import Voqora
import XCTest

/// Holds for any keyboard layout: the keycode chosen for a ⌘-shortcut types that shortcut's character.
final class KeyboardLayoutKeyCodesTests: XCTestCase {
    func test_pasteKeyCodeTypesVWithCommandInTheCurrentLayout() throws {
        let code = try XCTUnwrap(KeyboardLayoutKeyCodes.commandKeyCode(for: "v"))
        XCTAssertEqual(KeyboardLayoutKeyCodes.commandCharacter(for: code), "v")
        XCTAssertEqual(KeyboardLayoutKeyCodes.paste, code)
    }

    func test_copyKeyCodeTypesCWithCommandInTheCurrentLayout() throws {
        let code = try XCTUnwrap(KeyboardLayoutKeyCodes.commandKeyCode(for: "c"))
        XCTAssertEqual(KeyboardLayoutKeyCodes.commandCharacter(for: code), "c")
        XCTAssertEqual(KeyboardLayoutKeyCodes.copy, code)
    }
}
