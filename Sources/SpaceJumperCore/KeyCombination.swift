import Carbon.HIToolbox

/// A key with modifier keys, as recorded in Settings for an app shortcut.
public struct KeyCombination: Codable, Equatable, Hashable, Sendable {
    public enum Key: Equatable, Hashable, Sendable {
        /// A letter A–Z or a digit 0–9, upper case: the key that types it on
        /// the current keyboard layout, so the shortcut follows the layout.
        case character(Character)
        /// Any other key, by key code (a key position), with the label shown
        /// in Settings.
        case code(Int, label: String)
    }

    public var key: Key
    /// Carbon modifiers: `controlKey`, `optionKey`, `shiftKey`, `cmdKey`.
    public var modifiers: Int

    public init(_ key: Key, modifiers: Int) {
        self.key = key
        self.modifiers = modifiers & Self.modifierMask
    }

    /// The modifiers a combination can hold.
    public static let modifierMask = controlKey | optionKey | shiftKey | cmdKey

    /// The combination of a key press. `typed` is what the key types without
    /// modifiers on the current layout. Letters and digits become characters;
    /// keys on the numeric keypad and keys without a character keep their key
    /// code, so that the keypad's 1 is not taken for the 1 above the letters.
    public static func make(keyCode: Int, modifiers: Int, typed: String?) -> KeyCombination {
        if let label = specialKeyLabels[keyCode] {
            return KeyCombination(.code(keyCode, label: label), modifiers: modifiers)
        }
        if let typed, typed.count == 1, let character = typed.uppercased().first,
           character.isASCII, character.isLetter || character.isNumber {
            return KeyCombination(.character(character), modifiers: modifiers)
        }
        let label = typed.map { $0.uppercased() }.flatMap { $0.isEmpty ? nil : $0 } ?? "Key \(keyCode)"
        return KeyCombination(.code(keyCode, label: label), modifiers: modifiers)
    }

    /// The modifiers in the order macOS writes them: ⌃ ⌥ ⇧ ⌘.
    public static func symbols(_ modifiers: Int) -> String {
        (modifiers & controlKey != 0 ? "⌃" : "") + (modifiers & optionKey != 0 ? "⌥" : "")
            + (modifiers & shiftKey != 0 ? "⇧" : "") + (modifiers & cmdKey != 0 ? "⌘" : "")
    }

    public var keyLabel: String {
        switch key {
        case .character(let character): String(character)
        case .code(_, let label): label
        }
    }

    /// As shown in Settings, the menu and the log, e.g. "⌃⌘M" or "⌥F5".
    public var name: String { Self.symbols(modifiers) + keyLabel }

    /// The same modifiers as `CGEventFlags`.
    public static func eventFlags(_ modifiers: Int) -> UInt64 {
        (modifiers & controlKey != 0 ? EventFlag.control : 0) | (modifiers & optionKey != 0 ? EventFlag.option : 0)
            | (modifiers & shiftKey != 0 ? EventFlag.shift : 0) | (modifiers & cmdKey != 0 ? EventFlag.command : 0)
    }

    public var isFunctionKey: Bool {
        if case .code(let keyCode, _) = key { return Self.functionKeyCodes.contains(keyCode) }
        return false
    }

    /// Why a combination makes a poor shortcut. A global shortcut takes its
    /// keys from every app.
    public enum Problem: Equatable, Sendable {
        /// No ⌘, ⌃ or ⌥ on a key other than an F-key: the key would no longer
        /// type. Settings refuses it.
        case needsModifier
        /// ⌘ or ⇧⌘ alone: takes app menu shortcuts such as ⌘Q.
        case menuShortcut
        /// ⌥ or ⇧⌥ alone on a key that types: takes keys that type characters
        /// (⌥E types an accent, ⌥Space a non-breaking space).
        case typesCharacter
        /// ⌥ or ⌘ alone (⇧ aside) on an arrow: takes text navigation (⌥←
        /// moves by word, ⌘← to the start of the line).
        case textNavigation
        /// ⌃ or ⇧⌃ alone on a letter: takes text editing keys such as ⌃A and ⌃E.
        case textEditing
    }

    public var problem: Problem? {
        let command = modifiers & cmdKey != 0, control = modifiers & controlKey != 0, option = modifiers & optionKey != 0
        if !command && !control && !option { return isFunctionKey ? nil : .needsModifier }
        if isFunctionKey { return nil }
        if isArrow, !control, command != option { return .textNavigation }
        if command && !control && !option { return .menuShortcut }
        if option && !command && !control { return typesCharacters ? .typesCharacter : nil }
        if control && !command && !option, case .character(let character) = key, character.isLetter { return .textEditing }
        return nil
    }

    var isArrow: Bool {
        if case .code(let keyCode, _) = key { return Self.arrowKeyCodes.contains(keyCode) }
        return false
    }

    /// Whether the key types a character: letters, digits, punctuation, the
    /// space bar and the keypad's digits and signs; not Return, Tab, Esc,
    /// the delete keys, the arrows and the navigation keys.
    var typesCharacters: Bool {
        guard case .code(let keyCode, _) = key else { return true }
        return !Self.nonTypingKeyCodes.contains(keyCode)
    }

    // MARK: Keys

    static let arrowKeyCodes: Set<Int> = [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow]

    static let nonTypingKeyCodes: Set<Int> = arrowKeyCodes.union(functionKeyCodes).union([
        kVK_Return, kVK_Tab, kVK_Delete, kVK_ForwardDelete, kVK_Escape, kVK_Home, kVK_End,
        kVK_PageUp, kVK_PageDown, kVK_Help, kVK_ANSI_KeypadEnter, kVK_ANSI_KeypadClear,
    ])

    static let functionKeyCodes: Set<Int> = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9,
                                             kVK_F10, kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17,
                                             kVK_F18, kVK_F19, kVK_F20]

    /// Keys named by position: no character, or one that the main keyboard
    /// also types (the keypad).
    static let specialKeyLabels: [Int: String] = {
        var labels: [Int: String] = [
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
            kVK_Escape: "⎋", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_Help: "Help",
            kVK_ANSI_KeypadEnter: "⌅", kVK_ANSI_KeypadClear: "Keypad ⌧",
            kVK_ANSI_KeypadDecimal: "Keypad .", kVK_ANSI_KeypadMultiply: "Keypad *", kVK_ANSI_KeypadPlus: "Keypad +",
            kVK_ANSI_KeypadDivide: "Keypad /", kVK_ANSI_KeypadMinus: "Keypad -", kVK_ANSI_KeypadEquals: "Keypad =",
        ]
        let keypadDigits = [kVK_ANSI_Keypad0, kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3, kVK_ANSI_Keypad4,
                            kVK_ANSI_Keypad5, kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9]
        for (digit, keyCode) in keypadDigits.enumerated() { labels[keyCode] = "Keypad \(digit)" }
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for (index, keyCode) in functionKeys.enumerated() { labels[keyCode] = "F\(index + 1)" }
        return labels
    }()

    // MARK: Coding

    private enum CodingKeys: String, CodingKey { case character, keyCode, label, modifiers }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let modifiers = try container.decode(Int.self, forKey: .modifiers)
        if let text = try container.decodeIfPresent(String.self, forKey: .character), let character = text.first {
            self.init(.character(character), modifiers: modifiers)
        } else {
            self.init(.code(try container.decode(Int.self, forKey: .keyCode),
                            label: try container.decode(String.self, forKey: .label)), modifiers: modifiers)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch key {
        case .character(let character):
            try container.encode(String(character), forKey: .character)
        case .code(let keyCode, let label):
            try container.encode(keyCode, forKey: .keyCode)
            try container.encode(label, forKey: .label)
        }
        try container.encode(modifiers, forKey: .modifiers)
    }
}
