/// The Space each display showed before its current one, for the shortcut
/// that goes back to the previous Space (issue #2). Each display keeps its
/// own; a Space change is noted whoever made it (SpaceJumper, the Dock,
/// Mission Control, a click on a window of another Space).
///
/// A Space counts as visited only if the user clicked or typed while it was
/// current (user, 2026-12-05): swipes and SpaceJumper's own shortcuts are not
/// such input, so walking from Space 1 through 2 and 3 to 4 and then working
/// there makes 1 the previous Space, not 3. `input` is the count of the
/// user's clicks and key presses; nil (no Accessibility access, so no count)
/// makes every Space count.
public struct SpaceHistory: Equatable, Sendable {
    private var current: [String: UInt64] = [:]
    private var previous: [String: UInt64] = [:]
    /// The input count when the current Space became current; nil when not
    /// known, which counts as visited.
    private var arrival: [String: UInt64] = [:]

    public init() {}

    /// Notes that `display` shows `space`, with the user's input count now.
    /// When the display leaves a Space on which the user clicked or typed,
    /// that Space becomes the previous one; with `leavingCounts` it does in
    /// any case (a jump back with the shortcut, so that it toggles).
    public mutating func note(_ space: UInt64, on display: String, input: UInt64?, leavingCounts: Bool = false) {
        guard let last = current[display] else {
            current[display] = space
            arrival[display] = nil
            return
        }
        guard last != space else { return }
        let visited = if leavingCounts { true } else if let input, let arrived = arrival[display] { input != arrived } else { true }
        if visited { previous[display] = last }
        current[display] = space
        arrival[display] = input
    }

    /// The Space `display` showed before its current one; nil before the
    /// first change.
    public func previous(on display: String) -> UInt64? { previous[display] }
}
