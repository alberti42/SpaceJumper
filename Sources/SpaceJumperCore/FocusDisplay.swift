/// The display the user last worked on, which the menu-bar underline marks:
/// the display with the active menu bar, or the display whose current Space
/// changed, whichever happened last. A Space switch on a display moves no
/// app to the front there, so the active menu bar stays where it was (seen
/// with a switch on a Sidecar display, 2026-12-06).
public struct FocusDisplay: Equatable, Sendable {
    public private(set) var display: String?
    private var menuBarDisplay: String?
    private var currentSpaces: [String: UInt64] = [:]
    /// The user activated an app or clicked, and the menu bar has not moved since.
    private var actionPending = false

    public init() {}

    /// Takes the active menu bar's display and each display's current Space.
    /// The first call, and a change of the menu bar's display, make the menu
    /// bar's display the focus; a single display whose current Space changed
    /// becomes the focus after that. A display that is gone falls back to the
    /// menu bar's.
    public mutating func update(menuBarDisplay: String?, currentSpaces: [String: UInt64]) {
        if display == nil || menuBarDisplay != self.menuBarDisplay {
            display = menuBarDisplay ?? display
            actionPending = false
        }
        let changed = currentSpaces.keys.filter { key in
            self.currentSpaces[key].map { $0 != currentSpaces[key] } ?? false
        }
        if changed.count == 1 {
            display = changed[0]
            actionPending = false
        }
        if let display, !currentSpaces.isEmpty, currentSpaces[display] == nil { self.display = menuBarDisplay }
        self.menuBarDisplay = menuBarDisplay
        self.currentSpaces = currentSpaces
    }

    /// The user activated an app (not macOS during a Space change) or
    /// clicked. The menu bar may move to that display a little later;
    /// `update` follows it.
    public mutating func userActed() {
        actionPending = true
    }

    /// The menu bar has had time to move after `userActed`. If it did not
    /// move (the app or the click is on the menu bar's display, while the
    /// focus was on a display where Spaces were switched), its display
    /// becomes the focus.
    public mutating func userActionSettled() {
        guard actionPending else { return }
        actionPending = false
        display = menuBarDisplay ?? display
    }
}
