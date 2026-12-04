import CoreGraphics
import Foundation

/// One window of an app in a layer that `countsLayer` accepts, as
/// `SpaceServer.windows(ofProcess:)` reports it.
public struct AppWindow: Equatable, Sendable {
    /// Whether a window in this layer counts as one of the app's windows:
    /// normal (0), floating (3) and modal panel (8). A dialog such as
    /// Zotero's Import window is in layer 8; with only layer 0 counted,
    /// clicking it on the current Space switched to the main window's Space.
    /// Menus (101), the status bar (25) and higher layers do not count.
    public static func countsLayer(_ layer: Int) -> Bool {
        (0...8).contains(layer)
    }

    public let id: UInt32
    /// `SLSCopySpacesForWindows`; empty for some ordered-out windows.
    public let spaces: [UInt64]
    /// Ordered in on its Space (window attribute 0x2). False for a minimized
    /// window, a window of a hidden app and an ordered-out window, which can
    /// still report a Space.
    public let isShown: Bool
    /// The window's bounds in global display coordinates (origin at the top
    /// left of the main display, y down), as `kCGWindowBounds` gives them.
    public let frame: CGRect

    public init(id: UInt32, spaces: [UInt64], isShown: Bool, frame: CGRect = .zero) {
        self.id = id
        self.spaces = spaces
        self.isShown = isShown
        self.frame = frame
    }
}

/// A window on screen, as `CGWindowListCopyWindowInfo` lists it.
public struct ScreenWindow: Equatable, Sendable {
    public let pid: Int32
    public let layer: Int
    /// In global display coordinates, as `AppWindow.frame`.
    public let frame: CGRect
    public let alpha: Double

    public init(pid: Int32, layer: Int, frame: CGRect, alpha: Double = 1) {
        self.pid = pid
        self.layer = layer
        self.frame = frame
        self.alpha = alpha
    }

    /// The process that owns the frontmost window at `point`, which received
    /// a click there. `windows` is in front-to-back order; invisible windows
    /// (alpha 0) do not take clicks and are skipped.
    public static func owner(at point: CGPoint, in windows: [ScreenWindow]) -> Int32? {
        windows.first { $0.alpha > 0 && $0.frame.contains(point) }?.pid
    }
}

/// Where the pointer goes when an app is activated with "Move the pointer to
/// the app you switch to". Pure functions, so they can be tested.
public enum PointerTarget: Equatable, Sendable {
    /// Move the pointer here: the centre of the app's front window.
    case move(CGPoint)
    /// The app has no shown window on a current Space (yet).
    case noWindow

    /// `windows` is in front-to-back order; `currentSpaces` holds the current
    /// Space of every display. Only shown windows on a current Space count.
    /// The pointer goes to the centre wherever it is, even over another of
    /// the app's windows, so that the result does not depend on it.
    public static func find(windows: [AppWindow], currentSpaces: Set<UInt64>) -> PointerTarget {
        guard let front = windows.first(where: {
            $0.isShown && !$0.frame.isEmpty && !currentSpaces.isDisjoint(with: $0.spaces)
        }) else { return .noWindow }
        return .move(CGPoint(x: front.frame.midX, y: front.frame.midY))
    }
}

/// Where to switch when an app is activated, as macOS does with "When
/// switching to an application, switch to a Space with open windows for the
/// application". Pure functions, so they can be tested.
public enum ActivationTarget {
    /// The Space of the app's frontmost shown window and the display that has
    /// it, or nil when a shown window is already on a current Space or no
    /// window is shown. `windows` is in front-to-back order; `currentSpaces`
    /// holds the current Space of every display. When an app whose only
    /// window is minimized is activated, macOS does not switch either
    /// (checked on macOS 27.0.1).
    public static func find(windows: [AppWindow], displays: [DisplaySpaces],
                            currentSpaces: Set<UInt64>) -> (space: UInt64, display: DisplaySpaces)? {
        let shown = windows.filter { $0.isShown && !$0.spaces.isEmpty }
        if shown.contains(where: { !currentSpaces.isDisjoint(with: $0.spaces) }) { return nil }
        for window in shown {
            for space in window.spaces {
                if let display = displays.first(where: { $0.spaces.contains { $0.id == space } }) {
                    return (space, display)
                }
            }
        }
        return nil
    }
}

/// Tells whether a Space change is in progress, so that an app activation
/// can be told apart from the user's: making a Space current also makes
/// WindowServer bring an app of the new Space to the front (macOS 27.0.1),
/// often one with no window there, such as Finder. That activation arrived
/// 6–14 ms before `activeSpaceDidChangeNotification`, whatever started the
/// change (SpaceJumper, the Dock, Mission Control).
public struct SpaceChangeTracker: Sendable {
    /// How long after the announcement an activation still counts as part of
    /// the change, in case it arrives late.
    public static let grace: TimeInterval = 0.1

    /// The current Spaces of all displays as of the last announcement.
    public private(set) var announced: Set<UInt64>
    private var announcedAt: Date?

    public init(current: Set<UInt64>) {
        announced = current
    }

    /// Records `activeSpaceDidChangeNotification`.
    public mutating func spaceDidChange(to current: Set<UInt64>, at time: Date) {
        announced = current
        announcedAt = time
    }

    /// Takes WindowServer's current Spaces without a grace period, for a
    /// periodic check in case an announcement was missed.
    public mutating func resynchronize(_ current: Set<UInt64>) {
        announced = current
    }

    /// Whether a Space change is in progress: WindowServer reports other
    /// current Spaces than the last announcement, or the announcement came
    /// less than `grace` ago.
    public func isChanging(current: Set<UInt64>, at time: Date) -> Bool {
        if current != announced { return true }
        guard let announcedAt else { return false }
        return time.timeIntervalSince(announcedAt) < Self.grace
    }
}
