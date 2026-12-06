import Testing
@testable import SpaceJumperCore

@Suite struct FocusDisplayTests {
    @Test func startsOnTheMenuBarsDisplay() {
        var focus = FocusDisplay()
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1, "B": 10])
        #expect(focus.display == "A")
    }

    @Test func spaceChangeOnAnotherDisplayMovesTheFocus() {
        var focus = FocusDisplay()
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1, "B": 10])
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1, "B": 11])
        #expect(focus.display == "B")
        // The menu bar has not moved: B keeps the focus.
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1, "B": 11])
        #expect(focus.display == "B")
    }

    @Test func menuBarMovingTakesTheFocusBack() {
        var focus = FocusDisplay()
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1, "B": 10])
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1, "B": 11])
        focus.update(menuBarDisplay: "B", currentSpaces: ["A": 1, "B": 11])
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1, "B": 11])
        #expect(focus.display == "A")
    }

    @Test func spaceChangeOnTheMenuBarsDisplayKeepsIt() {
        var focus = FocusDisplay()
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1, "B": 10])
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 2, "B": 10])
        #expect(focus.display == "A")
    }

    @Test func goneDisplayFallsBackToTheMenuBars() {
        var focus = FocusDisplay()
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1, "B": 10])
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1, "B": 11])
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1])
        #expect(focus.display == "A")
    }

    @Test func activationOnTheMenuBarsDisplayTakesTheFocusWhenSettled() {
        var focus = FocusDisplay()
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1, "B": 10])
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1, "B": 11])
        focus.appActivated()
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1, "B": 11])
        #expect(focus.display == "B")
        focus.activationSettled()
        #expect(focus.display == "A")
    }

    @Test func menuBarMovingAfterActivationIsTakenAtOnce() {
        var focus = FocusDisplay()
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1, "B": 10])
        focus.appActivated()
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1, "B": 10])
        focus.update(menuBarDisplay: "B", currentSpaces: ["A": 1, "B": 10])
        #expect(focus.display == "B")
        focus.activationSettled()
        #expect(focus.display == "B")
    }

    @Test func spaceChangeAfterActivationWins() {
        var focus = FocusDisplay()
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1, "B": 10])
        focus.appActivated()
        focus.update(menuBarDisplay: "A", currentSpaces: ["A": 1, "B": 11])
        focus.activationSettled()
        #expect(focus.display == "B")
    }
}
