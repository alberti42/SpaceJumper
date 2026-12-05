import Carbon.HIToolbox
import Foundation
import Testing
@testable import SpaceJumperCore

@Suite struct KeyCombinationTests {
    @Test func lettersAndDigitsBecomeCharacters() {
        #expect(KeyCombination.make(keyCode: kVK_ANSI_M, modifiers: controlKey | cmdKey, typed: "m").key == .character("M"))
        #expect(KeyCombination.make(keyCode: kVK_ANSI_3, modifiers: cmdKey, typed: "3").key == .character("3"))
    }

    /// The keypad's 1 types "1" too, but must not become the 1 above the letters.
    @Test func keypadKeysKeepTheirKeyCode() {
        #expect(KeyCombination.make(keyCode: kVK_ANSI_Keypad1, modifiers: cmdKey, typed: "1").key
            == .code(kVK_ANSI_Keypad1, label: "Keypad 1"))
    }

    @Test func otherKeysKeepTheirKeyCode() {
        #expect(KeyCombination.make(keyCode: kVK_F5, modifiers: 0, typed: "\u{10}").key == .code(kVK_F5, label: "F5"))
        #expect(KeyCombination.make(keyCode: kVK_LeftArrow, modifiers: controlKey, typed: nil).key == .code(kVK_LeftArrow, label: "←"))
        #expect(KeyCombination.make(keyCode: kVK_ANSI_Semicolon, modifiers: cmdKey, typed: ";").key
            == .code(kVK_ANSI_Semicolon, label: ";"))
        // A German layout's ö is no ASCII letter.
        #expect(KeyCombination.make(keyCode: kVK_ANSI_Semicolon, modifiers: cmdKey, typed: "ö").key
            == .code(kVK_ANSI_Semicolon, label: "Ö"))
    }

    @Test func namesInMacOSOrder() {
        let keys = KeyCombination(.character("K"), modifiers: cmdKey | shiftKey | optionKey | controlKey)
        #expect(keys.name == "⌃⌥⇧⌘K")
    }

    @Test func ignoresOtherModifierBits() {
        #expect(KeyCombination(.character("K"), modifiers: cmdKey | alphaLock).modifiers == cmdKey)
    }

    @Test func eventFlags() {
        #expect(KeyCombination.eventFlags(controlKey | cmdKey) == 0x140000)
        #expect(KeyCombination.eventFlags(shiftKey | optionKey) == 0xA0000)
    }

    @Test func problems() {
        func problem(_ key: KeyCombination.Key, _ modifiers: Int) -> KeyCombination.Problem? {
            KeyCombination(key, modifiers: modifiers).problem
        }
        #expect(problem(.character("K"), 0) == .needsModifier)
        #expect(problem(.character("K"), shiftKey) == .needsModifier)
        #expect(problem(.code(kVK_F5, label: "F5"), 0) == nil)
        #expect(problem(.code(kVK_F5, label: "F5"), cmdKey) == nil)
        #expect(problem(.character("Q"), cmdKey) == .menuShortcut)
        #expect(problem(.character("Q"), cmdKey | shiftKey) == .menuShortcut)
        #expect(problem(.character("E"), optionKey) == .typesCharacter)
        #expect(problem(.code(kVK_Space, label: "Space"), optionKey) == .typesCharacter)
        #expect(problem(.code(kVK_ANSI_Semicolon, label: ";"), optionKey | shiftKey) == .typesCharacter)
        // ⌥↩ types nothing (issue #4).
        #expect(problem(.code(kVK_Return, label: "↩"), optionKey) == nil)
        #expect(problem(.code(kVK_Tab, label: "⇥"), optionKey) == nil)
        #expect(problem(.code(kVK_LeftArrow, label: "←"), optionKey) == .textNavigation)
        #expect(problem(.code(kVK_LeftArrow, label: "←"), cmdKey | shiftKey) == .textNavigation)
        #expect(problem(.code(kVK_LeftArrow, label: "←"), controlKey) == nil)
        #expect(problem(.code(kVK_LeftArrow, label: "←"), optionKey | cmdKey) == nil)
        #expect(problem(.code(kVK_Return, label: "↩"), cmdKey) == .menuShortcut)
        #expect(problem(.character("A"), controlKey) == .textEditing)
        #expect(problem(.character("1"), controlKey) == nil)
        #expect(problem(.character("M"), controlKey | cmdKey) == nil)
        #expect(problem(.character("M"), optionKey | cmdKey) == nil)
    }

    @Test func survivesEncoding() throws {
        let all = [KeyCombination(.character("M"), modifiers: controlKey | cmdKey),
                   KeyCombination(.code(kVK_F5, label: "F5"), modifiers: optionKey)]
        let data = try JSONEncoder().encode(all)
        #expect(try JSONDecoder().decode([KeyCombination].self, from: data) == all)
    }
}
