import Foundation

/// Decides whether the pointer follows the keyboard focus, for "Move the
/// pointer to the app you switch to". The user's last input decides: after a
/// click on a window of an app, a window of that app that gets the focus does
/// not get the pointer, however much later; after a key press, or a click on
/// another app (the Dock, Mission Control), it does. When the active app quits
/// or is hidden, or the Space changes, the app macOS activates next does not
/// get the pointer either.
public struct PointerFollowRule: Equatable, Sendable {
    public enum Input: Equatable, Sendable {
        /// A mouse button went down on a window of this process (nil: no
        /// window was there).
        case click(pid: Int32?)
        /// A key or a modifier key was pressed.
        case key
        /// The active app quit or was hidden, and macOS activated another app.
        case appClosed
        /// The Space changed, and WindowServer activated an app of the new
        /// Space by itself.
        case spaceChanged
        /// The user chose this app: an app shortcut, or an activation that
        /// the pointer follows (⌘Tab). The Space change it may cause does
        /// not cancel the choice.
        case appChosen(pid: Int32)
    }

    public private(set) var lastInput: Input?

    public init() {}

    public mutating func record(_ input: Input) {
        lastInput = input
    }

    /// Records the activation of `pid` outside a Space change. When the
    /// pointer follows it, the activation was the user's choice (⌘Tab, the
    /// Dock); a Space change to the app's window must not cancel it. Some
    /// apps (BusyContacts) report no focused window while it is on another
    /// Space, so the pointer can only follow after the change.
    public mutating func recordActivation(of pid: Int32) {
        if follows(focusIn: pid) { lastInput = .appChosen(pid: pid) }
    }

    /// Records a Space change, unless the user chose an app that the change
    /// leads to: with a click on the Dock (its bar, Mission Control), an app
    /// shortcut or an activation. That choice still decides.
    public mutating func recordSpaceChange(dock: Int32?) {
        switch lastInput {
        case .appChosen: return
        case .click(let pid) where pid != nil && pid == dock: return
        default: lastInput = .spaceChanged
        }
    }

    /// Whether the pointer moves to a window of `pid` that got the focus: not
    /// when the last input was a click on a window of the same app, when the
    /// active app quit or was hidden, or when the Space changed; after the
    /// user chose an app, only to that app. Comparing apps, not windows: a
    /// click on the desktop hits Finder's desktop window, and the focus goes
    /// to a Finder window.
    public func follows(focusIn pid: Int32) -> Bool {
        switch lastInput {
        case .click(let clicked): clicked != pid
        case .appClosed, .spaceChanged: false
        case .appChosen(let chosen): chosen == pid
        case .key, nil: true
        }
    }

    /// Whether the last input was a click on a window of `pid`.
    public func lastInputWasClick(on pid: Int32?) -> Bool {
        guard let pid else { return false }
        return lastInput == .click(pid: pid)
    }
}
