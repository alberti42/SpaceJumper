import Carbon.HIToolbox
import Foundation
import Testing
@testable import SpaceJumperCore

@Suite struct AppShortcutTests {
    private static let controlCommand = controlKey | cmdKey
    private let mail = AppShortcut(keys: KeyCombination(.character("M"), modifiers: controlCommand),
                                   bundleIdentifier: "com.freron.MailMate", name: "MailMate")
    private let music = AppShortcut(keys: KeyCombination(.code(kVK_F5, label: "F5"), modifiers: optionKey),
                                    bundleIdentifier: "com.apple.Music", name: "Music")

    private func letter(_ keys: KeyCombination?) -> Character? {
        guard let keys, keys.modifiers == Self.controlCommand, case .character(let c) = keys.key else { return nil }
        return c
    }

    @Test func suggestsControlCommandAndTheFirstFreeLetterOfTheName() {
        #expect(letter(AppShortcut.suggestedKeys(for: "Mail", taken: [])) == "M")
        #expect(letter(AppShortcut.suggestedKeys(for: "Music", taken: [mail])) == "U")
        #expect(letter(AppShortcut.suggestedKeys(for: "Mm", taken: [mail])) == "A")
        #expect(letter(AppShortcut.suggestedKeys(for: "Ö", taken: [])) == "A")
    }

    /// Only a shortcut with the same modifiers takes a letter away.
    @Test func aLetterWithOtherModifiersIsStillFree() {
        let optionM = AppShortcut(keys: KeyCombination(.character("M"), modifiers: optionKey | cmdKey),
                                  bundleIdentifier: "x", name: "X")
        #expect(letter(AppShortcut.suggestedKeys(for: "Mail", taken: [optionM])) == "M")
    }

    @Test func suggestsNothingWhenAllLettersAreTaken() {
        let all = AppShortcut.letters.map {
            AppShortcut(keys: KeyCombination(.character($0), modifiers: Self.controlCommand), bundleIdentifier: "\($0)", name: "\($0)")
        }
        #expect(AppShortcut.suggestedKeys(for: "Mail", taken: all) == nil)
    }

    @Test func findsAnotherShortcutWithTheSameKeys() {
        let user = RecordedShortcut.user(of: mail.keys, among: [(mail.name, mail.keys), (music.name, music.keys)],
                                         spaceBindings: [], keyCode: { _ in nil })
        #expect(user == "MailMate")
        #expect(RecordedShortcut.user(of: mail.keys, among: [(music.name, music.keys)],
                                      spaceBindings: [], keyCode: { _ in nil }) == nil)
    }

    @Test func findsASpaceShortcutWithTheSameKey() {
        let keys = KeyCombination(.character("2"), modifiers: controlKey)
        let user = RecordedShortcut.user(of: keys, among: [], spaceBindings: HotKeyBinding.desktopKeys(.control),
                                         keyCode: { $0 == .character("2") ? kVK_ANSI_2 : nil })
        #expect(user == "SpaceJumper's ⌃2")
    }

    @Test func previousSpaceBindingFollowsTheRegistration() {
        let keys = KeyCombination(.code(kVK_ANSI_Grave, label: "`"), modifiers: controlKey)
        let shortcut = RecordedShortcut(keys: keys, probe: .free)
        let keyCode: (KeyCombination.Key) -> Int? = { if case .code(let c, _) = $0 { c } else { nil } }
        #expect(HotKeyBinding.previousSpace(shortcut, registration: .hotKey, keyCode: keyCode)
            == [HotKeyBinding(name: "⌃`", keyCode: kVK_ANSI_Grave, modifiers: controlKey, action: .previousSpace)])
        #expect(HotKeyBinding.previousSpace(shortcut, registration: .tap, keyCode: keyCode).isEmpty)
        #expect(HotKeyBinding.previousSpace(nil, registration: .hotKey, keyCode: keyCode).isEmpty)
    }

    @Test func registrationFollowsTheProbe() {
        var shortcut = mail
        #expect(shortcut.registration == .hotKey)
        shortcut.probe = .free
        #expect(shortcut.registration == .hotKey)
        shortcut.probe = .taken
        #expect(shortcut.registration == .none)
        shortcut.takesFromOtherApps = true
        #expect(shortcut.registration == .tap)
    }

    @Test func survivesEncoding() throws {
        var taken = music
        taken.probe = .taken
        taken.takesFromOtherApps = true
        let data = try JSONEncoder().encode([mail, taken])
        #expect(AppShortcut.decodeList(data, legacyModifiers: 0) == [mail, taken])
    }

    /// Up to v0.9.0-beta.1: a letter, and one modifier setting for all shortcuts.
    @Test func readsTheLetterFormat() {
        let data = Data(#"[{"letter":"M","bundleIdentifier":"com.freron.MailMate","name":"MailMate"}]"#.utf8)
        let list = AppShortcut.decodeList(data, legacyModifiers: optionKey | cmdKey)
        #expect(list == [AppShortcut(keys: KeyCombination(.character("M"), modifiers: optionKey | cmdKey),
                                     bundleIdentifier: "com.freron.MailMate", name: "MailMate", probe: .unchecked)])
    }

    @Test func bindingsFollowTheRegistrationAndTheLayout() {
        var taken = music
        taken.probe = .taken
        taken.takesFromOtherApps = true
        let keyCodes: [KeyCombination.Key: Int] = [.character("M"): kVK_ANSI_M]
        let keyCode: (KeyCombination.Key) -> Int? = { key in
            if case .code(let code, _) = key { return code }
            return keyCodes[key]
        }
        #expect(HotKeyBinding.appKeys([mail, taken], registration: .hotKey, keyCode: keyCode)
            == [HotKeyBinding(name: "⌃⌘M", keyCode: kVK_ANSI_M, modifiers: Self.controlCommand, action: .app("com.freron.MailMate"))])
        #expect(HotKeyBinding.appKeys([mail, taken], registration: .tap, keyCode: keyCode)
            == [HotKeyBinding(name: "⌥F5", keyCode: kVK_F5, modifiers: optionKey, action: .app("com.apple.Music"))])
    }
}
