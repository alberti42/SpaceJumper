/// The Space each display showed before its current one, for the shortcut
/// that goes back to the previous Space (issue #2). Each display keeps its
/// own; a Space change is noted whoever made it (SpaceJumper, the Dock,
/// Mission Control, a click on a window of another Space).
public struct SpaceHistory: Equatable, Sendable {
    private var current: [String: UInt64] = [:]
    private var previous: [String: UInt64] = [:]

    public init() {}

    /// Notes that `display` shows `space`. A change makes the Space it
    /// showed before the previous one.
    public mutating func note(_ space: UInt64, on display: String) {
        if let last = current[display], last != space { previous[display] = last }
        current[display] = space
    }

    /// The Space `display` showed before its current one; nil before the
    /// first change.
    public func previous(on display: String) -> UInt64? { previous[display] }
}
