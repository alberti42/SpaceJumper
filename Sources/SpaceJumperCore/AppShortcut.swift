import Carbon.HIToolbox
import Foundation

/// A shortcut that jumps to an app: `keys` switch to the Space of the app's
/// frontmost window and bring the app forward, or open it.
public struct AppShortcut: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var keys: KeyCombination
    public let bundleIdentifier: String
    /// The app's name when it was added, for the Settings window and the log.
    public let name: String
    /// What the check against other apps found for `keys`.
    public var probe: Probe
    /// The user forced `keys` to take priority over the other app that uses them.
    public var takesFromOtherApps: Bool

    public var id: String { bundleIdentifier }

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
        /// Taken by another app, and the user did not choose to take it.
        case none
    }

    public var registration: Registration {
        switch probe {
        case .unchecked, .free: .hotKey
        case .taken: takesFromOtherApps ? .tap : .none
        }
    }

    public init(keys: KeyCombination, bundleIdentifier: String, name: String,
                probe: Probe = .unchecked, takesFromOtherApps: Bool = false) {
        self.keys = keys
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.probe = probe
        self.takesFromOtherApps = takesFromOtherApps
    }

    /// The letters a new shortcut is suggested with.
    public static let letters: [Character] = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")

    /// ⌃⌘ and the first letter of `name` that no other shortcut uses with ⌃⌘,
    /// then the first free letter of the alphabet; nil when all are taken.
    public static func suggestedKeys(for name: String, taken: [AppShortcut]) -> KeyCombination? {
        let modifiers = ModifierPrefix.appDefault.carbonModifiers
        let used = Set(taken.map(\.keys))
        let fromName = name.uppercased().filter { letters.contains($0) }
        return (fromName + letters).lazy
            .map { KeyCombination(.character($0), modifiers: modifiers) }
            .first { !used.contains($0) }
    }

    /// Who else in SpaceJumper uses `keys`: another app shortcut, or one of the
    /// Space shortcuts in `spaceBindings`. `keyCode` gives the key that a
    /// combination uses on the current layout.
    public static func user(of keys: KeyCombination, except bundleIdentifier: String, in shortcuts: [AppShortcut],
                            spaceBindings: [HotKeyBinding], keyCode: (KeyCombination.Key) -> Int?) -> String? {
        if let other = shortcuts.first(where: { $0.bundleIdentifier != bundleIdentifier && $0.keys == keys }) {
            return other.name
        }
        guard let code = keyCode(keys.key),
              let binding = spaceBindings.first(where: { $0.keyCode == code && $0.modifiers == keys.modifiers })
        else { return nil }
        return "SpaceJumper's \(binding.name)"
    }

    /// Reads the stored list. Up to v0.9.0-beta.1 a shortcut held a letter,
    /// and the modifiers were one setting for all of them, given here as
    /// `legacyModifiers`.
    public static func decodeList(_ data: Data, legacyModifiers: Int) -> [AppShortcut]? {
        let decoder = JSONDecoder()
        decoder.userInfo[legacyModifiersKey] = legacyModifiers
        return try? decoder.decode([AppShortcut].self, from: data)
    }

    static let legacyModifiersKey = CodingUserInfoKey(rawValue: "legacyModifiers")!

    private enum CodingKeys: String, CodingKey { case keys, letter, bundleIdentifier, name, probe, takesFromOtherApps }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let keys = try container.decodeIfPresent(KeyCombination.self, forKey: .keys) {
            self.keys = keys
        } else {
            guard let letter = try container.decode(String.self, forKey: .letter).first else {
                throw DecodingError.dataCorruptedError(forKey: .letter, in: container, debugDescription: "empty letter")
            }
            let modifiers = decoder.userInfo[Self.legacyModifiersKey] as? Int ?? ModifierPrefix.appDefault.carbonModifiers
            keys = KeyCombination(.character(letter), modifiers: modifiers)
        }
        bundleIdentifier = try container.decode(String.self, forKey: .bundleIdentifier)
        name = try container.decode(String.self, forKey: .name)
        probe = try container.decodeIfPresent(Probe.self, forKey: .probe) ?? .unchecked
        takesFromOtherApps = try container.decodeIfPresent(Bool.self, forKey: .takesFromOtherApps) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(keys, forKey: .keys)
        try container.encode(bundleIdentifier, forKey: .bundleIdentifier)
        try container.encode(name, forKey: .name)
        try container.encode(probe, forKey: .probe)
        try container.encode(takesFromOtherApps, forKey: .takesFromOtherApps)
    }
}
