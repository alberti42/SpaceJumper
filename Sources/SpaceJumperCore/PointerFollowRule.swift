import Foundation

/// Decides whether the pointer follows the keyboard focus, for "Move the
/// pointer to the app you switch to". The user's last input decides: after a
/// click on a window of an app, a window of that app that gets the focus does
/// not get the pointer, however much later; after a key press, or a click on
/// another app (the Dock, Mission Control), it does. When the active app quits
/// or is hidden, the app macOS activates next does not get the pointer either.
public struct PointerFollowRule: Equatable, Sendable {
    public enum Input: Equatable, Sendable {
        /// A mouse button went down on a window of this process (nil: no
        /// window was there).
        case click(pid: Int32?)
        /// A key or a modifier key was pressed.
        case key
        /// The active app quit or was hidden, and macOS activated another app.
        case appClosed
    }

    public private(set) var lastInput: Input?

    public init() {}

    public mutating func record(_ input: Input) {
        lastInput = input
    }

    /// Whether the pointer moves to a window of `pid` that got the focus: not
    /// when the last input was a click on a window of the same app, or when
    /// the active app quit or was hidden. Comparing apps, not windows: a click
    /// on the desktop hits Finder's desktop window, and the focus goes to a
    /// Finder window.
    public func follows(focusIn pid: Int32) -> Bool {
        lastInput != .click(pid: pid) && lastInput != .appClosed
    }

    /// Whether the last input was a click on a window of `pid`.
    public func lastInputWasClick(on pid: Int32?) -> Bool {
        guard let pid else { return false }
        return lastInput == .click(pid: pid)
    }
}
