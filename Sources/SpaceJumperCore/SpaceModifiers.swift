import Carbon.HIToolbox

/// The modifier keys of the Space shortcuts (← → and 1–9), recorded in
/// Settings as any set of ⌃ ⌥ ⇧ ⌘ with at least one of ⌃, ⌥, ⌘.
public enum SpaceModifiers {
    /// ⌃, as in macOS's own Mission Control shortcuts.
    public static let `default` = controlKey

    /// Why a set makes poor Space shortcuts.
    public enum Problem: Equatable, Sendable {
        /// No ⌃, ⌥ or ⌘: the arrows and digits would no longer type. Refused.
        case needsModifier
        /// ⌘ or ⇧⌘ alone: ⌘← ⌘→ go to the start and end of a line, ⌘1 … ⌘9
        /// are menu shortcuts in many apps (tabs in Safari and Firefox,
        /// checked by the user on 2026-12-06; views in Finder).
        case commandAlone
        /// ⌥ or ⇧⌥ alone: ⌥← ⌥→ move by word, ⌥1 … ⌥9 type characters.
        case optionAlone
    }

    public static func problem(_ modifiers: Int) -> Problem? {
        let command = modifiers & cmdKey != 0, control = modifiers & controlKey != 0, option = modifiers & optionKey != 0
        if !command && !control && !option { return .needsModifier }
        if command && !control && !option { return .commandAlone }
        if option && !command && !control { return .optionAlone }
        return nil
    }

    /// Reads the stored setting: the modifiers since 2026-12-06, else the
    /// choice of the menu up to then (`ModifierPrefix` raw value), else ⌃.
    public static func stored(modifiers: Int?, legacyPrefix: String?) -> Int {
        if let modifiers, problem(modifiers) != .needsModifier { return modifiers & KeyCombination.modifierMask }
        return legacyPrefix.flatMap(ModifierPrefix.init(rawValue:))?.carbonModifiers ?? Self.default
    }
}
