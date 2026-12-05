import Carbon.HIToolbox
import SpaceJumperCore

/// Which key types a letter. `RegisterEventHotKey` takes key codes, which name
/// key positions: on a German keyboard the key that types Z is the ANSI Y key.
enum KeyboardLayout {
    /// The key code that types `letter` without modifiers on the current
    /// keyboard layout, or on the last Latin one when the current layout is not
    /// (Cyrillic, for example); nil when no key types it.
    static func keyCode(for letter: Character) -> Int? {
        let wanted = String(letter).lowercased()
        return withLayout { layout in
            (0..<128).first { translate(layout, keyCode: $0) == wanted }
        } ?? nil
    }

    /// The key a shortcut's key uses on the current layout.
    static func keyCode(for key: KeyCombination.Key) -> Int? {
        switch key {
        case .character(let character): keyCode(for: character)
        case .code(let keyCode, _): keyCode
        }
    }

    /// What `keyCode` types without modifiers on the current layout (or the
    /// last Latin one); nil for keys that type nothing.
    static func character(forKeyCode keyCode: Int) -> String? {
        withLayout { translate($0, keyCode: keyCode) } ?? nil
    }

    private static func withLayout<T>(_ body: (UnsafePointer<UCKeyboardLayout>) -> T) -> T? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        return body(UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self))
    }

    private static func translate(_ layout: UnsafePointer<UCKeyboardLayout>, keyCode: Int) -> String? {
        var deadKeys: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                                    OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, characters.count,
                                    &length, &characters)
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
    }
}
