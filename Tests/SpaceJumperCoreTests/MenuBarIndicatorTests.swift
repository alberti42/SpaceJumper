import Testing
@testable import SpaceJumperCore

private let left = DisplaySpaces(identifier: "A", current: 2,
                                 spaces: [Space(id: 1, type: 0), Space(id: 2, type: 0)])
private let right = DisplaySpaces(identifier: "B", current: 10,
                                  spaces: [Space(id: 10, type: 0), Space(id: 11, type: 4), Space(id: 12, type: 0)])

private func labels(_ indicator: MenuBarIndicator, _ displays: [DisplaySpaces], active: String? = "A",
                    numbering: SpaceNumbering = .allSpaces, underlines: Bool = true,
                    current: (DisplaySpaces) -> UInt64 = { $0.current }) -> [[MenuBarLabel]] {
    MenuBarLabel.make(indicator, displays: displays, current: current, activeDisplay: active,
                      numbering: numbering, underlinesActive: underlines)
}

@Suite struct MenuBarIndicatorTests {
    @Test func currentSpaceHasNoLabels() {
        #expect(labels(.currentSpace, [left, right]).isEmpty)
    }

    @Test func perDisplayShowsEachCurrentSpaceUndimmed() {
        #expect(labels(.perDisplay, [left, right]) == [
            [MenuBarLabel(title: "2", isUnderlined: true)],
            [MenuBarLabel(title: "1")],
        ])
    }

    @Test func everySpaceDimsSpacesThatAreNotCurrent() {
        #expect(labels(.everySpace, [left, right]) == [
            [MenuBarLabel(title: "1", isDimmed: true), MenuBarLabel(title: "2", isUnderlined: true)],
            [MenuBarLabel(title: "1"), MenuBarLabel(title: "2", isDimmed: true), MenuBarLabel(title: "3", isDimmed: true)],
        ])
    }

    @Test func eachDisplayCountsFromOneAsTheShortcutsDo() {
        let titles = labels(.everySpace, [left, right], numbering: .desktopsOnly).map { $0.map(\.title) }
        #expect(titles == [["1", "2"], ["1", "F", "2"]])
    }

    @Test func oneDisplayIsNeverUnderlined() {
        #expect(labels(.everySpace, [left]) == [
            [MenuBarLabel(title: "1", isDimmed: true), MenuBarLabel(title: "2")],
        ])
    }

    @Test func underlineCanBeSwitchedOff() {
        let all = labels(.everySpace, [left, right], underlines: false).flatMap { $0 }
        #expect(all.allSatisfy { !$0.isUnderlined })
    }

    @Test func underlineFollowsTheActiveMenuBar() {
        #expect(labels(.perDisplay, [left, right], active: "B") == [
            [MenuBarLabel(title: "2")],
            [MenuBarLabel(title: "1", isUnderlined: true)],
        ])
    }

    @Test func pendingSwitchCountsOverWindowServersReport() {
        let result = labels(.perDisplay, [left, right], current: { $0.identifier == "A" ? 1 : $0.current })
        #expect(result.first == [MenuBarLabel(title: "1", isUnderlined: true)])
    }
}
