import Carbon.HIToolbox

/// One global shortcut and what it does. The app registers these with
/// `RegisterEventHotKey`; key codes and modifiers are Carbon's.
public struct HotKeyBinding: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case move(Direction)
        case desktop(Int)
        /// Jump to the app with this bundle identifier.
        case app(String)
        /// Go back to the previous Space of the display.
        case previousSpace
    }

    /// As shown in the menu and the log, e.g. "⌃←" or "⌃3".
    public let name: String
    public let keyCode: Int
    /// Carbon modifiers, for `RegisterEventHotKey`.
    public let modifiers: Int
    public let action: Action

    public init(name: String, keyCode: Int, modifiers: Int, action: Action) {
        self.name = name
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.action = action
    }

    /// The `CGEventFlags` of the key-down event the keyboard sends for this
    /// shortcut. Arrow keys add the fn and numeric-pad flags to every event.
    public var keyboardEventFlags: UInt64 { Self.keyboardEventFlags(keyCode: keyCode, modifiers: modifiers) }

    public static func keyboardEventFlags(keyCode: Int, modifiers: Int) -> UInt64 {
        KeyCombination.eventFlags(modifiers)
            | (arrowKeyCodes.contains(keyCode) ? EventFlag.function | EventFlag.numericPad : 0)
    }

    static let arrowKeyCodes: Set<Int> = [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow]

    /// Key codes of the digits 1–9 on an ANSI keyboard, in order.
    static let digitKeyCodes = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                                kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

    /// Modifiers-← and modifiers-→.
    public static func arrowKeys(modifiers: Int) -> [HotKeyBinding] {
        let symbols = KeyCombination.symbols(modifiers)
        return [HotKeyBinding(name: "\(symbols)←", keyCode: kVK_LeftArrow, modifiers: modifiers, action: .move(.left)),
                HotKeyBinding(name: "\(symbols)→", keyCode: kVK_RightArrow, modifiers: modifiers, action: .move(.right))]
    }

    public static func arrowKeys(_ prefix: ModifierPrefix) -> [HotKeyBinding] { arrowKeys(modifiers: prefix.carbonModifiers) }

    /// Modifiers-1 … modifiers-9.
    public static func desktopKeys(modifiers: Int) -> [HotKeyBinding] {
        let symbols = KeyCombination.symbols(modifiers)
        return digitKeyCodes.enumerated().map { index, keyCode in
            HotKeyBinding(name: "\(symbols)\(index + 1)", keyCode: keyCode, modifiers: modifiers, action: .desktop(index + 1))
        }
    }

    public static func desktopKeys(_ prefix: ModifierPrefix) -> [HotKeyBinding] { desktopKeys(modifiers: prefix.carbonModifiers) }

    /// The bindings of the app shortcuts SpaceJumper registers with
    /// `RegisterEventHotKey` (`registration` `.hotKey`), or of those it takes
    /// with an event tap (`.tap`). `keyCode` gives the key a combination uses
    /// on the current keyboard layout; a letter without a key is left out.
    public static func appKeys(_ shortcuts: [AppShortcut], registration: AppShortcut.Registration,
                               keyCode: (KeyCombination.Key) -> Int?) -> [HotKeyBinding] {
        shortcuts.filter { $0.registration == registration }.compactMap { shortcut in
            keyCode(shortcut.keys.key).map {
                HotKeyBinding(name: shortcut.keys.name, keyCode: $0, modifiers: shortcut.keys.modifiers,
                              action: .app(shortcut.bundleIdentifier))
            }
        }
    }

    /// The binding of the shortcut that goes back to the previous Space, if
    /// it is recorded and SpaceJumper listens for it as `registration` says.
    public static func previousSpace(_ shortcut: RecordedShortcut?, registration: RecordedShortcut.Registration,
                                     keyCode: (KeyCombination.Key) -> Int?) -> [HotKeyBinding] {
        guard let shortcut, shortcut.registration == registration, let code = keyCode(shortcut.keys.key) else { return [] }
        return [HotKeyBinding(name: shortcut.keys.name, keyCode: code, modifiers: shortcut.keys.modifiers,
                              action: .previousSpace)]
    }

    /// The bindings for the groups the user has switched on.
    public static func enabled(modifiers: Int, arrowKeys arrows: Bool, desktopKeys desktops: Bool) -> [HotKeyBinding] {
        (arrows ? arrowKeys(modifiers: modifiers) : []) + (desktops ? desktopKeys(modifiers: modifiers) : [])
    }

    public static func enabled(prefix: ModifierPrefix, arrowKeys arrows: Bool, desktopKeys desktops: Bool) -> [HotKeyBinding] {
        enabled(modifiers: prefix.carbonModifiers, arrowKeys: arrows, desktopKeys: desktops)
    }
}
