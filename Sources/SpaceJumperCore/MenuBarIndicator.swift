/// What the menu-bar item shows (issue #4).
public enum MenuBarIndicator: String, CaseIterable, Sendable {
    /// One label per Space, grouped by display; Spaces that are not current
    /// on their display are dimmed. The default.
    case everySpace
    /// One label per display: the number of its current Space.
    case perDisplay
    /// The number of the current Space on the display under the pointer
    /// (the only mode up to v0.9.0-beta.2).
    case currentSpace

    public var title: String {
        switch self {
        case .everySpace: "Every Space"
        case .perDisplay: "Current Space of each display"
        case .currentSpace: "Current Space"
        }
    }
}

/// One label of the menu-bar item in the modes `perDisplay` and `everySpace`.
public struct MenuBarLabel: Equatable, Sendable {
    /// The Space's number, counted on its display as `SpaceNumbering` says,
    /// or "F" for a full-screen Space when only desktops are numbered.
    public let title: String
    /// Drawn dimmed: a Space that is not current on its display.
    public let isDimmed: Bool
    /// Underlined: the current Space of the display with the active menu bar.
    public let isUnderlined: Bool

    public init(title: String, isDimmed: Bool = false, isUnderlined: Bool = false) {
        self.title = title
        self.isDimmed = isDimmed
        self.isUnderlined = isUnderlined
    }

    /// The labels, one group per display in SkyLight's order. Each display
    /// numbers its Spaces from 1, as ⌃1 … ⌃9 do. `current` gives a display's
    /// current Space (`SpaceSwitcher.currentSpace(of:)`). With `underlinesActive`
    /// and more than one display, the current Space of `activeDisplay` is
    /// underlined. Empty for `currentSpace`, which draws the single number.
    public static func make(_ indicator: MenuBarIndicator, displays: [DisplaySpaces],
                            current: (DisplaySpaces) -> UInt64, activeDisplay: String?,
                            numbering: SpaceNumbering, underlinesActive: Bool) -> [[MenuBarLabel]] {
        let underlines = underlinesActive && displays.count > 1
        return displays.compactMap { display -> [MenuBarLabel]? in
            let currentID = current(display)
            let isActive = underlines && display.identifier == activeDisplay
            switch indicator {
            case .currentSpace:
                return nil
            case .perDisplay:
                guard let space = display.spaces.first(where: { $0.id == currentID }) else { return nil }
                return [MenuBarLabel(title: title(of: space, in: display.spaces, numbering: numbering),
                                     isUnderlined: isActive)]
            case .everySpace:
                guard !display.spaces.isEmpty else { return nil }
                return display.spaces.map { space in
                    let isCurrent = space.id == currentID
                    return MenuBarLabel(title: title(of: space, in: display.spaces, numbering: numbering),
                                        isDimmed: !isCurrent, isUnderlined: isCurrent && isActive)
                }
            }
        }
    }

    private static func title(of space: Space, in spaces: [Space], numbering: SpaceNumbering) -> String {
        SpaceNavigator.number(of: space.id, in: spaces, numbering: numbering).map(String.init) ?? "F"
    }
}
