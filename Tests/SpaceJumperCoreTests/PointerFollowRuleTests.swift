import Testing
@testable import SpaceJumperCore

@Suite struct PointerFollowRuleTests {
    @Test func followsWithoutInput() {
        #expect(PointerFollowRule().follows(focusIn: 7))
    }

    /// A click on an app's window gives it the focus; the pointer stays.
    @Test func staysAfterAClickOnTheSameApp() {
        var rule = PointerFollowRule()
        rule.record(.click(pid: 7))
        #expect(!rule.follows(focusIn: 7))
    }

    /// A click in the Dock or Mission Control (windows of the Dock) chooses
    /// another app, as ⌘Tab does.
    @Test func followsAfterAClickOnAnotherApp() {
        var rule = PointerFollowRule()
        rule.record(.click(pid: 90))
        #expect(rule.follows(focusIn: 7))
        #expect(rule.lastInputWasClick(on: 90))
        #expect(!rule.lastInputWasClick(on: 7))
    }

    /// After a click into Emacs, ⌘` (a key) is the last input: the pointer
    /// follows the window it focuses.
    @Test func aKeyAfterTheClickDecides() {
        var rule = PointerFollowRule()
        rule.record(.click(pid: 7))
        rule.record(.key)
        #expect(rule.follows(focusIn: 7))
    }

    @Test func aClickWithoutWindowDoesNotHold() {
        var rule = PointerFollowRule()
        rule.record(.click(pid: nil))
        #expect(rule.follows(focusIn: 7))
        #expect(!rule.lastInputWasClick(on: nil))
    }

    /// ⌘Q or ⌘H: macOS activates another app, which does not get the
    /// pointer; the next key press does.
    @Test func staysAfterTheActiveAppClosed() {
        var rule = PointerFollowRule()
        rule.record(.key)
        rule.record(.appClosed)
        #expect(!rule.follows(focusIn: 7))
        rule.record(.key)
        #expect(rule.follows(focusIn: 7))
    }

    /// ⌃→ or a swipe: WindowServer activates an app of the new Space, which
    /// does not get the pointer.
    @Test func staysAfterASpaceChange() {
        var rule = PointerFollowRule()
        rule.record(.key)
        rule.recordSpaceChange(dock: 90)
        #expect(!rule.follows(focusIn: 7))
        rule.record(.click(pid: 90))
        #expect(rule.follows(focusIn: 7))
    }

    /// A click in Mission Control on a window of another Space: the Space
    /// change keeps the click.
    @Test func aClickOnTheDockOutlastsTheSpaceChange() {
        var rule = PointerFollowRule()
        rule.record(.click(pid: 90))
        rule.recordSpaceChange(dock: 90)
        #expect(rule.follows(focusIn: 7))
    }

    /// An app shortcut to an app on another Space: the pointer follows that
    /// app, not the one WindowServer activates during the change.
    @Test func anAppShortcutChoosesItsApp() {
        var rule = PointerFollowRule()
        rule.record(.appChosen(pid: 7))
        rule.recordSpaceChange(dock: 90)
        #expect(rule.follows(focusIn: 7))
        #expect(!rule.follows(focusIn: 8))
    }

    /// ⌘Tab to an app whose window is on another Space: the activation is
    /// the user's choice, and the Space change it causes does not cancel it.
    @Test func anActivationOutlastsItsSpaceChange() {
        var rule = PointerFollowRule()
        rule.record(.key)
        rule.recordActivation(of: 7)
        rule.recordSpaceChange(dock: 90)
        #expect(rule.follows(focusIn: 7))
        #expect(!rule.follows(focusIn: 8))
    }

    /// The activation of a clicked app is no choice that moves the pointer.
    @Test func anActivationAfterAClickKeepsTheClick() {
        var rule = PointerFollowRule()
        rule.record(.click(pid: 7))
        rule.recordActivation(of: 7)
        #expect(!rule.follows(focusIn: 7))
        rule.record(.appClosed)
        rule.recordActivation(of: 8)
        #expect(!rule.follows(focusIn: 8))
    }
}
