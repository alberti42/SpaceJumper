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
}
