import Foundation
import Testing
@testable import SpaceJumperCore

private let displayA = DisplaySpaces(identifier: "A", current: 1,
                                     spaces: [Space(id: 1, type: 0), Space(id: 475, type: 0), Space(id: 600, type: 4)])
private let displayB = DisplaySpaces(identifier: "B", current: 10, spaces: [Space(id: 10, type: 0), Space(id: 11, type: 0)])

private func target(_ windows: [AppWindow], current: Set<UInt64> = [1, 10]) -> UInt64? {
    ActivationTarget.find(windows: windows, displays: [displayA, displayB], currentSpaces: current)?.space
}

@Test func goesToTheSpaceOfTheFrontmostShownWindow() {
    #expect(target([AppWindow(id: 1, spaces: [475], isShown: true),
                    AppWindow(id: 2, spaces: [600], isShown: true)]) == 475)
}

@Test func staysWhenAShownWindowIsOnTheCurrentSpace() {
    #expect(target([AppWindow(id: 1, spaces: [475], isShown: true),
                    AppWindow(id: 2, spaces: [1], isShown: true)]) == nil)
}

/// A window on another display's current Space counts as visible.
@Test func staysWhenAShownWindowIsOnAnotherDisplaysCurrentSpace() {
    #expect(target([AppWindow(id: 1, spaces: [475], isShown: true),
                    AppWindow(id: 2, spaces: [10], isShown: true)]) == nil)
}

/// Minimized windows, windows of a hidden app and ordered-out windows keep a
/// Space but are not shown; macOS does not switch to them.
@Test func ignoresWindowsThatAreNotShown() {
    #expect(target([AppWindow(id: 1, spaces: [475], isShown: false)]) == nil)
    #expect(target([AppWindow(id: 1, spaces: [475], isShown: false),
                    AppWindow(id: 2, spaces: [600], isShown: true)]) == 600)
}

@Test func ignoresWindowsWithoutASpace() {
    #expect(target([AppWindow(id: 1, spaces: [], isShown: true)]) == nil)
    #expect(target([]) == nil)
}

/// A window on a current Space that is not shown (minimized there) does not
/// keep SpaceJumper from switching to a shown window elsewhere.
@Test func aMinimizedWindowOnTheCurrentSpaceDoesNotCount() {
    #expect(target([AppWindow(id: 1, spaces: [1], isShown: false),
                    AppWindow(id: 2, spaces: [475], isShown: true)]) == 475)
}

@Test func findsTheDisplayOfTheSpace() {
    let found = ActivationTarget.find(windows: [AppWindow(id: 1, spaces: [11], isShown: true)],
                                      displays: [displayA, displayB], currentSpaces: [1, 10])
    #expect(found?.space == 11)
    #expect(found?.display.identifier == "B")
}

@Test func ignoresSpacesThatNoDisplayHas() {
    #expect(target([AppWindow(id: 1, spaces: [999], isShown: true)]) == nil)
}

@Test func goesToAFullScreenSpace() {
    #expect(target([AppWindow(id: 1, spaces: [600], isShown: true)]) == 600)
}

@Suite struct SpaceChangeTrackerTests {
    @Test func stillWhenWindowServerMatchesTheAnnouncement() {
        let tracker = SpaceChangeTracker(current: [4])
        #expect(!tracker.isChanging(current: [4], input: 3))
    }

    /// WindowServer has made another Space current, and macOS has not
    /// announced it yet: the activation belongs to the change.
    @Test func changingBeforeTheAnnouncement() {
        let tracker = SpaceChangeTracker(current: [4])
        #expect(tracker.isChanging(current: [1], input: 3))
        #expect(tracker.isChanging(current: [1], input: nil))
    }

    /// After the announcement, until the user presses a key or clicks: an
    /// activation 20 ms or 1 s later is WindowServer's.
    @Test func changingUntilTheNextInput() {
        var tracker = SpaceChangeTracker(current: [4])
        tracker.spaceDidChange(to: [1], input: 3)
        #expect(tracker.isChanging(current: [1], input: 3))
        #expect(!tracker.isChanging(current: [1], input: 4))
    }

    /// Without the input tap only WindowServer's Spaces count.
    @Test func withoutInputOnlyTheSpacesCount() {
        var tracker = SpaceChangeTracker(current: [4])
        tracker.spaceDidChange(to: [1], input: nil)
        #expect(!tracker.isChanging(current: [1], input: nil))
        #expect(!tracker.isChanging(current: [1], input: 5))
    }

    @Test func resynchronizingKeepsTheInput() {
        var tracker = SpaceChangeTracker(current: [4])
        tracker.spaceDidChange(to: [1], input: 3)
        tracker.resynchronize([2])
        #expect(tracker.isChanging(current: [2], input: 3))
        #expect(!tracker.isChanging(current: [2], input: 4))
    }

    /// With several displays, a change on either counts.
    @Test func everyDisplayCounts() {
        let tracker = SpaceChangeTracker(current: [4, 10])
        #expect(tracker.isChanging(current: [4, 11], input: nil))
        #expect(!tracker.isChanging(current: [10, 4], input: nil))
    }
}

/// Zotero's Import dialog is in layer 8 (modal panel). Clicking it on the
/// current Space must not switch to the main window's Space.
@Test func countsDialogsAndFloatingWindows() {
    #expect(AppWindow.countsLayer(0))
    #expect(AppWindow.countsLayer(3))
    #expect(AppWindow.countsLayer(8))
    #expect(!AppWindow.countsLayer(25))
    #expect(!AppWindow.countsLayer(101))
    #expect(!AppWindow.countsLayer(1000))
    #expect(!AppWindow.countsLayer(-1))
}

@Suite struct ScreenWindowTests {
    private let dockBar = ScreenWindow(pid: 90, layer: 20, frame: CGRect(x: 0, y: 1340, width: 2560, height: 100))
    private let editor = ScreenWindow(pid: 7, layer: 0, frame: CGRect(x: 0, y: 0, width: 1200, height: 1400))

    @Test func theFrontmostWindowAtThePointTakesTheClick() {
        #expect(ScreenWindow.owner(at: CGPoint(x: 100, y: 1400), in: [dockBar, editor]) == 90)
        #expect(ScreenWindow.owner(at: CGPoint(x: 100, y: 100), in: [dockBar, editor]) == 7)
    }

    /// A transparent overlay does not take the click.
    @Test func skipsInvisibleWindows() {
        let overlay = ScreenWindow(pid: 3, layer: 25, frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), alpha: 0)
        #expect(ScreenWindow.owner(at: CGPoint(x: 100, y: 1400), in: [overlay, dockBar, editor]) == 90)
    }

    @Test func noWindowAtThePoint() {
        #expect(ScreenWindow.owner(at: CGPoint(x: 2000, y: 100), in: [dockBar, editor]) == nil)
    }
}
