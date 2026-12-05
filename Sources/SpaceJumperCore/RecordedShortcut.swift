/// A key combination recorded in Settings, with what the check against
/// other apps found and whether the user forced it to take priority: an app
/// shortcut's keys, or the shortcut that goes back to the previous Space.
public struct RecordedShortcut: Codable, Equatable, Hashable, Sendable {
    public var keys: KeyCombination
    /// What the check against other apps found for `keys`.
    public var probe: Probe
    /// The user forced `keys` to take priority over the other app that uses them.
    public var takesFromOtherApps: Bool

    public init(keys: KeyCombination, probe: Probe = .unchecked, takesFromOtherApps: Bool = false) {
        self.keys = keys
        self.probe = probe
        self.takesFromOtherApps = takesFromOtherApps
    }

    /// The check against other apps: SpaceJumper posts the key press and
    /// watches whether it gets past the hotkeys of other apps.
    public enum Probe: String, Codable, Sendable {
        /// Not checked: added before the check existed, or checked without
        /// Accessibility access.
        case unchecked
        case free
        /// Another app took the key press.
        case taken
    }

    /// How SpaceJumper listens for a shortcut.
    public enum Registration: Equatable, Sendable {
        /// `RegisterEventHotKey`.
        case hotKey
        /// An event tap before the other apps' hotkeys, which takes the key
        /// press from them.
        case tap
        /// Taken by another app, and the user did not force it.
        case none
    }

    public var registration: Registration {
        switch probe {
        case .unchecked, .free: .hotKey
        case .taken: takesFromOtherApps ? .tap : .none
        }
    }

    /// Who in SpaceJumper uses `keys`: one of the named shortcuts in `others`
    /// (the caller leaves out the shortcut being recorded), or one of the
    /// Space shortcuts in `spaceBindings`. `keyCode` gives the key that a
    /// combination uses on the current layout.
    public static func user(of keys: KeyCombination, among others: [(name: String, keys: KeyCombination)],
                            spaceBindings: [HotKeyBinding], keyCode: (KeyCombination.Key) -> Int?) -> String? {
        if let other = others.first(where: { $0.keys == keys }) { return other.name }
        guard let code = keyCode(keys.key),
              let binding = spaceBindings.first(where: { $0.keyCode == code && $0.modifiers == keys.modifiers })
        else { return nil }
        return "SpaceJumper's \(binding.name)"
    }
}
