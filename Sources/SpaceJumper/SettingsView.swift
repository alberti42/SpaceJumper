import AppKit
import SpaceJumperCore
import SwiftUI

/// The Settings window, opened from the menu with Settings… (⌘,).
struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralPane(model: model) }
            Tab("Spaces", systemImage: "rectangle.split.3x1") { SpacesPane(model: model) }
            Tab("Apps", systemImage: "square.grid.2x2") { AppsPane(model: model) }
            Tab("macOS", systemImage: "macwindow") { MacOSPane(model: model) }
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { model.refreshMacOSSettings() }
    }
}

// MARK: Spaces

private struct SpacesPane: View {
    @ObservedObject var model: AppModel

    private var prefix: String { KeyCombination.symbols(model.spaceModifiers) }

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    HStack {
                        // No `step`: it draws a tick per step. The value is rounded
                        // to 10 ms instead.
                        Slider(value: Binding(
                            get: { Double(model.animationMilliseconds) },
                            set: { model.animationMilliseconds = Int(($0 / 10).rounded()) * 10 }),
                               in: 0...500)
                            .frame(width: 160)
                        Text(model.animationMilliseconds == 0 ? "Off" : "\(model.animationMilliseconds) ms")
                            .monospacedDigit()
                            .frame(width: 56, alignment: .trailing)
                    }
                } label: {
                    Text("Duration")
                    Text("How long a switch takes, for the shortcuts, swipes and ⌘Tab. Off switches at once.")
                }
                Toggle(isOn: $model.wrapsAround) {
                    Text("Wrap around from the last Space to the first")
                    Text("For \(prefix)← \(prefix)→ and trackpad swipes. macOS stops at the first and last Space.")
                }
                Toggle(isOn: $model.followsReduceMotion) {
                    Text("Cross-fade when Reduce motion is on")
                    Text("Turn it off to keep the slide while Reduce motion stays on for the rest of macOS.")
                }
                LabeledContent {
                    HStack {
                        Text(model.macOSSettings.reducesMotion ? "On" : "Off")
                        Button("System Settings…") { model.openReduceMotionSettings() }
                    }
                } label: {
                    Label {
                        Text("Reduce motion")
                        Text(model.macOSSettings.reduceMotionExplanation(followingReduceMotion: model.followsReduceMotion))
                    } icon: {
                        Image(systemName: "info.circle")
                    }
                    .hoverHint(MacOSHint.text(changesIt: false))
                }
            } header: {
                Text("Transition")
            }

            Section {
                LabeledContent {
                    ModifierField(modifiers: model.spaceModifiers) { model.setSpaceModifiers($0) }
                        .frame(width: 130, height: 22)
                } label: {
                    Text("Modifier keys")
                    Text("For ← → and 1 … 9. Click the field, hold the modifier keys, then let go.")
                }
                if let refusal = model.spaceModifiersRefusal {
                    Label(refusal, systemImage: "exclamationmark.triangle")
                }
                if let problem = SpaceModifiers.problem(model.spaceModifiers) {
                    Label(problem == .commandAlone
                          ? "Without ⌃ or ⌥, the shortcuts take keys from every app: ⌘← ⌘→ go to the start and end of a line, and ⌘1 … ⌘9 are menu shortcuts in many apps (tabs in browsers such as Safari and Firefox, views in Finder)."
                          : "Without ⌃ or ⌘, the shortcuts take keys from every app: ⌥← ⌥→ move by word, and ⌥1 … ⌥9 type characters (⌥2 types ™).",
                          systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
                Toggle(isOn: $model.arrowKeysEnabled) {
                    Text("Move between Spaces")
                    Text("\(prefix)←  \(prefix)→")
                }
                Toggle(isOn: $model.desktopKeysEnabled) {
                    Text("Go to a Space by number")
                    Text("\(prefix)1 … \(prefix)9")
                }
                LabeledContent {
                    HStack {
                        ShortcutField(keys: model.previousSpaceShortcut?.keys,
                                      onBegin: { model.beginRecording() },
                                      onEnd: { model.endRecording() },
                                      onRecord: { model.record($0, for: .previousSpace) })
                            .frame(width: 130, height: 22)
                        Button {
                            model.removePreviousSpaceShortcut()
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .disabled(model.previousSpaceShortcut == nil)
                        .help("Remove the shortcut")
                    }
                } label: {
                    Text("Go to the previous Space")
                    Text("Back to the last Space where you clicked or typed, on the display under the pointer; Spaces you only swiped or switched through do not count. Pressed again, it returns. Click the field and press keys to set it.")
                }
                ShortcutStatus(model: model, target: .previousSpace, shortcut: model.previousSpaceShortcut)
                if model.inputNeedsAccess, model.previousSpaceShortcut != nil {
                    HStack {
                        Label("Without Accessibility access, SpaceJumper cannot see clicks and key presses, and every Space you pass through counts.", systemImage: "exclamationmark.triangle")
                        Spacer()
                        Button("Open Accessibility Settings…") { model.openAccessibilitySettings() }
                    }
                }
                Picker(selection: $model.spaceNumbering) {
                    ForEach(SpaceNumbering.allCases, id: \.self) { numbering in
                        Text(numbering.title).tag(numbering)
                    }
                } label: {
                    Text("Numbering")
                    Text(model.spaceNumbering == .allSpaces
                         ? "Every Space by its position in Mission Control, full-screen apps included. The menu bar shows the same number."
                         : "Only desktops, as macOS's \"Switch to Desktop N\" shortcuts count them. The menu bar shows F on a full-screen Space.")
                }
            } header: {
                Text("Shortcuts")
            }

            Section {
                Toggle(isOn: $model.swipesEnabled) {
                    Text("Switch instantly on trackpad swipes")
                    Text("Swiping left or right between Spaces")
                }
                LabeledContent {
                    HStack {
                        if let setting = model.macOSSettings.swipeSetting {
                            Text(setting)
                        }
                        Button("System Settings…") { model.openTrackpadSettings() }
                    }
                } label: {
                    Label {
                        Text("Swipe set in macOS")
                        Text("SpaceJumper reacts to the swipe macOS uses between Spaces: Trackpad → More Gestures → Swipe between full-screen applications.")
                    } icon: {
                        Image(systemName: "info.circle")
                    }
                    .hoverHint(MacOSHint.text(changesIt: false))
                }
                if model.swipesNeedAccess {
                    Label("SpaceJumper needs Accessibility access to intercept swipes.", systemImage: "exclamationmark.triangle")
                    HStack {
                        Button("Open Accessibility Settings…") { model.openAccessibilitySettings() }
                        Button("Ask Again") { model.requestAccessibilityPermission() }
                    }
                }
            } header: {
                Text("Trackpad")
            } footer: {
                Text("Turn it off to keep macOS's swipe with its animation; SpaceJumper then needs no Accessibility access.")
                    .foregroundStyle(.secondary)
                    .formFooter()
            }

            if !model.spaceShortcutClashes.isEmpty {
                Section {
                    ForEach(model.spaceShortcutClashes, id: \.description) { clash in
                        Label(clash.description, systemImage: "exclamationmark.triangle")
                    }
                    LabeledContent {
                        Button("Open Keyboard Shortcuts…") { model.openKeyboardShortcutsSettings() }
                    } label: {
                        Text("Turn the macOS shortcut off")
                        Text("When macOS uses the same keys, both macOS and SpaceJumper react. Turn the macOS shortcut off in System Settings → Keyboard → Keyboard Shortcuts, or choose other modifier keys.")
                    }
                } header: {
                    Text("Conflicts")
                }
            }
        }
        .formStyle(.grouped)
        // The window grows to fit the pane instead of scrolling it.
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: Apps

private struct AppsPane: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            if model.inputNeedsAccess, !model.appShortcuts.isEmpty {
                Section {
                    Label("Without Accessibility access, another app can keep the focus after a shortcut switches Spaces: WindowServer brings an app of the new Space forward, and SpaceJumper cannot tell it apart from your choice.", systemImage: "exclamationmark.triangle")
                    HStack {
                        Button("Open Accessibility Settings…") { model.openAccessibilitySettings() }
                        Button("Ask Again") { model.requestAccessibilityPermission() }
                    }
                }
            }
            Section {
                let unchecked = model.appShortcuts.filter { $0.probe == .unchecked && !model.probing.contains(.app($0.bundleIdentifier)) }
                if !unchecked.isEmpty {
                    HStack {
                        Text(GestureTap.hasAccessibilityPermission
                             ? "\(unchecked.count == 1 ? "1 shortcut is" : "\(unchecked.count) shortcuts are") not checked against other apps. Checking presses each one for you; an app that uses it reacts."
                             : "\(unchecked.count == 1 ? "1 shortcut is" : "\(unchecked.count) shortcuts are") not checked against other apps: checking needs Accessibility access.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(unchecked.count == 1 ? "Check" : "Check All") {
                            unchecked.forEach { model.probe(.app($0.bundleIdentifier)) }
                        }
                        .disabled(!GestureTap.hasAccessibilityPermission)
                    }
                }
                ForEach(model.appShortcuts) { shortcut in
                    VStack(alignment: .leading, spacing: 6) {
                        // An HStack, not LabeledContent: inside the VStack,
                        // LabeledContent put the field on a line of its own.
                        HStack {
                            Label {
                                Text(shortcut.name)
                            } icon: {
                                Image(nsImage: AppIcon.of(shortcut.bundleIdentifier))
                            }
                            Spacer()
                            ShortcutField(keys: shortcut.keys,
                                          onBegin: { model.beginRecording() },
                                          onEnd: { model.endRecording() },
                                          onRecord: { model.record($0, for: .app(shortcut.bundleIdentifier)) })
                                .frame(width: 130, height: 22)
                            Button {
                                model.removeAppShortcut(shortcut)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove the shortcut for \(shortcut.name)")
                        }
                        ShortcutStatus(model: model, target: .app(shortcut.bundleIdentifier), shortcut: shortcut.recorded)
                    }
                }
                HStack {
                    Spacer()
                    Button("Add App…") { model.addAppShortcut() }
                }
            } header: {
                Text("Jump to an app")
            } footer: {
                Text("A shortcut switches to the Space with the app's frontmost window, full-screen or not, and brings the app forward. An app that is not open is opened. Click a shortcut and press other keys to change it; Esc cancels.")
                    .foregroundStyle(.secondary)
                    .formFooter()
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// What SpaceJumper knows about a recorded shortcut, below its row: a
/// refused recording, the check against other apps, and keys that other apps
/// need.
private struct ShortcutStatus: View {
    @ObservedObject var model: AppModel
    let target: ShortcutTarget
    let shortcut: RecordedShortcut?

    var body: some View {
        if let refusal = model.recordingRefusals[target] {
            Label(refusal, systemImage: "exclamationmark.triangle")
        }
        if let shortcut { status(shortcut) }
        let clashes = model.clashes(of: target)
        if !clashes.isEmpty {
            ForEach(clashes, id: \.description) { clash in
                Label(clash.description, systemImage: "exclamationmark.triangle")
            }
            HStack {
                Text("macOS reacts to the same keys. Turn its shortcut off in System Settings → Keyboard → Keyboard Shortcuts, or record other keys.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Open Keyboard Shortcuts…") { model.openKeyboardShortcutsSettings() }
            }
        }
    }

    @ViewBuilder
    private func status(_ shortcut: RecordedShortcut) -> some View {
        let keys = shortcut.keys.name
        if model.probing.contains(target) {
            HStack {
                ProgressView().controlSize(.small)
                Text("Checking whether another app uses \(keys)…").foregroundStyle(.secondary)
            }
        } else {
            switch shortcut.probe {
            case .taken:
                Label("Another app uses \(keys), so SpaceJumper does not listen for it. Checking again presses \(keys) for you, and that app reacts.",
                      systemImage: "exclamationmark.triangle")
                HStack {
                    Toggle("Force \(keys) to take priority over the other app", isOn: Binding(
                        get: { shortcut.takesFromOtherApps },
                        set: { model.setTakesFromOtherApps($0, for: target) }))
                    Spacer()
                    Button("Check Again") { model.probe(target) }
                }
                if shortcut.takesFromOtherApps, model.forceTapNeedsAccess {
                    HStack {
                        Label("Forcing a shortcut to take priority needs Accessibility access.", systemImage: "exclamationmark.triangle")
                        Spacer()
                        Button("Open Accessibility Settings…") { model.openAccessibilitySettings() }
                    }
                }
            case .unchecked, .free:
                // Unchecked shortcuts are counted in one row above the list.
                EmptyView()
            }
        }
        if let problem = shortcut.keys.problem {
            Label(Self.text(problem), systemImage: "info.circle")
                .foregroundStyle(.secondary)
        }
    }

    private static func text(_ problem: KeyCombination.Problem) -> String {
        switch problem {
        case .needsModifier: "Without ⌘, ⌃ or ⌥ the key no longer types in any app."
        case .menuShortcut: "Without ⌃ or ⌥, the shortcut takes the menu shortcut with the same keys from every app (⌘Q quits, ⌘W closes)."
        case .typesCharacter: "Without ⌃ or ⌘, the shortcut takes a key that types a character from every app (⌥E types an accent)."
        case .textNavigation: "Without ⌃, the shortcut takes text navigation from every app (⌥← moves by word, ⌘← goes to the start of the line)."
        case .textEditing: "Without ⌥ or ⌘, the shortcut takes a text editing key from every app (⌃A and ⌃E go to the start and end of a line)."
        }
    }
}

/// The icon of an installed app, 16 points; a generic app icon when it is not found.
private enum AppIcon {
    static func of(_ bundleIdentifier: String) -> NSImage {
        let image = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSWorkspace.shared.icon(for: .application)
        image.size = NSSize(width: 16, height: 16)
        return image
    }
}

// MARK: macOS settings

/// A macOS setting that SpaceJumper changes: a switch, and a button to the
/// System Settings pane where macOS shows it. The icon is a warning while the
/// setting works against one of SpaceJumper's.
/// The hint for rows that show one of macOS's own settings (user,
/// 2026-12-04: the rows looked like SpaceJumper's features).
private enum MacOSHint {
    static func text(changesIt: Bool) -> String {
        changesIt
            ? "A macOS setting, not a SpaceJumper feature. SpaceJumper shows it here for convenience; changing it here changes it in macOS, as System Settings does."
            : "A macOS setting, not a SpaceJumper feature. SpaceJumper shows its value here for convenience; change it in System Settings."
    }
}

extension View {
    /// Shows `text` in a popover after the pointer has rested on the view for
    /// 0.3 s, until it leaves. SpaceJumper draws this tooltip itself:
    /// `.help` and AppKit tool tips showed nothing in the Settings window
    /// (2026-12-04), which is often in front while SpaceJumper is not the
    /// active app; the tracking area reports the pointer in any case.
    fileprivate func hoverHint(_ text: String) -> some View {
        modifier(HoverHint(text: text))
    }
}

private struct HoverHint: ViewModifier {
    let text: String
    @State private var shown = false
    @State private var pending: DispatchWorkItem?

    func body(content: Content) -> some View {
        content
            .background(HoverArea { inside in
                pending?.cancel()
                if inside {
                    let show = DispatchWorkItem { shown = true }
                    pending = show
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: show)
                } else {
                    shown = false
                }
            })
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                Text(text)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 280, alignment: .leading)
                    .padding(10)
            }
    }
}

/// Reports the pointer entering and leaving, also while SpaceJumper is not
/// the active app. Lets clicks through.
private struct HoverArea: NSViewRepresentable {
    let onChange: (Bool) -> Void

    final class TrackingView: NSView {
        var onChange: (Bool) -> Void = { _ in }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self))
        }

        override func mouseEntered(with event: NSEvent) { onChange(true) }
        override func mouseExited(with event: NSEvent) { onChange(false) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.onChange = onChange
    }
}

private struct MacOSSettingRow<Control: View>: View {
    let title: String
    let explanation: String
    var warns = false
    let open: () -> Void
    @ViewBuilder let control: Control

    var body: some View {
        LabeledContent {
            HStack {
                control
                Button("System Settings…", action: open)
            }
        } label: {
            Label {
                Text(title)
                Text(explanation)
            } icon: {
                Image(systemName: warns ? "exclamationmark.triangle" : "info.circle")
            }
            .hoverHint(MacOSHint.text(changesIt: true))
        }
    }
}

extension MacOSSettingRow where Control == AnyView {
    /// A row with a switch.
    init(title: String, explanation: String, warns: Bool = false, isOn: Binding<Bool>, open: @escaping () -> Void) {
        self.init(title: title, explanation: explanation, warns: warns, open: open) {
            AnyView(Toggle(title, isOn: isOn).toggleStyle(.switch).labelsHidden())
        }
    }
}

// MARK: Menu bar

/// macOS's "Automatically hide and show the menu bar", and SpaceJumper's
/// sooner reveal (`MenuBarRevealer`).
private struct MenuBarSection: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Section {
            MacOSSettingRow(title: "Automatically hide and show the menu bar",
                            explanation: "The macOS setting in Menu Bar.",
                            open: model.openMenuBarSettings) {
                Picker("Automatically hide and show the menu bar", selection: Binding(
                    get: { model.macOSSettings.menuBarHiding },
                    set: { model.setMenuBarHiding($0) })) {
                    ForEach(MenuBarHiding.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            if model.macOSSettings.menuBarHiding != .never {
                Toggle(isOn: $model.menuBarRevealsSooner) {
                    Text("Show the menu bar sooner")
                    Text("The menu bar slides in when the pointer reaches the top edge, and hides 0.2 s after the pointer leaves it. An open menu keeps it shown.")
                }
                if model.menuBarRevealsSooner {
                    TimingSlider(title: "Wait before showing",
                               explanation: "How long the pointer stays at the top edge before the menu bar slides in. macOS waits 350 ms or longer.",
                               value: Binding(get: { Double(model.menuBarRevealWaitMilliseconds) },
                                              set: { model.menuBarRevealWaitMilliseconds = Int(($0 / 10).rounded()) * 10 }),
                               range: 0...300, label: { $0 == 0 ? "Off" : "\(Int($0)) ms" },
                               onEditingChanged: { _ in })
                }
            }
        } header: {
            Text("Menu Bar")
        }
    }
}

// MARK: Dock

/// A slider of the macOS tab, laid out like Duration in the Spaces tab.
private struct TimingSlider: View {
    let title: String
    let explanation: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let label: (Double) -> String
    let onEditingChanged: (Bool) -> Void

    var body: some View {
        LabeledContent {
            HStack {
                Slider(value: $value, in: range, onEditingChanged: onEditingChanged)
                    .frame(width: 160)
                Text(label(value))
                    .monospacedDigit()
                    .frame(width: 56, alignment: .trailing)
            }
        } label: {
            Text(title)
            Text(explanation)
        }
    }
}

/// The hidden Dock: macOS's auto-hide, and the keys of `com.apple.dock` that
/// System Settings does not show (see `DockPreferences`).
private struct DockSection: View {
    @ObservedObject var model: AppModel

    private var settings: MacOSSettings { model.macOSSettings }

    var body: some View {
        Section {
            MacOSSettingRow(
                title: "Automatically hide and show the Dock",
                explanation: "The macOS setting in Desktop & Dock.",
                isOn: Binding(get: { settings.dockAutohidesEffectively },
                              set: { model.setDockAutohides($0) }),
                open: model.openMissionControlSettings)
            if settings.dockAutohidesEffectively {
                // No `step` on the sliders: it draws a tick per step. The values
                // are rounded to 10 ms and 5 % instead.
                TimingSlider(title: "Wait on desktops", explanation: "How long the pointer rests at the edge of a desktop before the Dock appears. macOS default duration: 150 ms.",
                           value: Binding(get: { Double(settings.dockDesktopWaitMilliseconds) },
                                          set: { model.setDockDesktopWait(milliseconds: $0) }),
                           range: 0...300, label: Self.milliseconds,
                           onEditingChanged: model.dockSliderEditing)
                TimingSlider(title: "Push in full-screen apps", explanation: "How long the pointer has to keep pushing against the edge of a full-screen app before the Dock appears. A pause starts the count again, and resting at the edge never shows it. macOS default duration: 250 ms.",
                           value: Binding(get: { Double(settings.dockPushMilliseconds) },
                                          set: { model.setDockPush(milliseconds: $0) }),
                           range: 0...500, label: Self.milliseconds,
                           onEditingChanged: model.dockSliderEditing)
                TimingSlider(title: "Slide duration", explanation: "How long the Dock takes to slide in and out, compared with macOS. Off: no slide.",
                           value: Binding(get: { settings.dockAnimationShare },
                                          set: { model.setDockAnimationShare($0) }),
                           range: 0...1, label: Self.share,
                           onEditingChanged: model.dockSliderEditing)
                if settings.changesDockTiming {
                    LabeledContent {
                        Button("Restore Defaults") { model.restoreDockDefaults() }
                    } label: {
                        Text("macOS's own timing")
                        Text("Removes the settings SpaceJumper made for the Dock.")
                    }
                }
            }
        } header: {
            Text("Dock")
        } footer: {
            Text("The Dock restarts after a change to a slider, as it reads these settings only when it starts. System Settings does not show them; the README lists them.")
                .foregroundStyle(.secondary)
                .formFooter()
        }
    }

    private static func milliseconds(_ value: Double) -> String {
        value == 0 ? "Off" : "\(Int(value)) ms"
    }

    private static func share(_ value: Double) -> String {
        value == 0 ? "Off" : "\(Int((value * 100).rounded())) %"
    }
}

// MARK: macOS

/// The macOS settings that SpaceJumper works with or changes: Mission Control
/// and the hidden Dock.
private struct MacOSPane: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $model.switchesOnActivation) {
                    Text("Switch instantly with ⌘Tab")
                    Text("When ⌘Tab or the Dock activates an app with no window on this Space, SpaceJumper switches to a Space where it has one. macOS's option below has to be off. Needs Accessibility access.")
                }
                Toggle(isOn: $model.pointerFollowsActivation) {
                    Text("Move the pointer to the app you switch to")
                    Text("When a window gets the keyboard focus, the pointer moves to its centre, unless your last click was on that app. Needs Accessibility access.")
                }
                if model.inputNeedsAccess, model.switchesOnActivation || model.pointerFollowsActivation {
                    Label("SpaceJumper needs Accessibility access to see your key presses and clicks.", systemImage: "exclamationmark.triangle")
                    HStack {
                        Button("Open Accessibility Settings…") { model.openAccessibilitySettings() }
                        Button("Ask Again") { model.requestAccessibilityPermission() }
                    }
                }
                MacOSSettingRow(
                    title: "When switching to an application, switch to a Space with open windows for the application",
                    explanation: model.macOSSettings.switchOnActivateExplanation(spaceJumperSwitches: model.switchesOnActivation),
                    warns: model.macOSSettings.switchOnActivateNeeded(spaceJumperSwitches: model.switchesOnActivation) == false,
                    isOn: Binding(get: { model.macOSSettings.switchesOnActivateEffectively },
                                  set: { model.setMacOSSwitchesOnActivate($0) }),
                    open: model.openMissionControlSettings)
                MacOSSettingRow(
                    title: "Automatically rearrange Spaces based on most recent use",
                    explanation: model.macOSSettings.rearrangeExplanation,
                    isOn: Binding(get: { model.macOSSettings.rearrangesSpacesEffectively },
                                  set: { model.setMacOSRearrangesSpaces($0) }),
                    open: model.openMissionControlSettings)
            } header: {
                Text("Mission Control")
            }
            MenuBarSection(model: model)
            DockSection(model: model)
        }
        .formStyle(.grouped)
        // The window grows to fit the pane instead of scrolling it.
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private extension View {
    /// Grouped forms on macOS 15 otherwise right-align section footers.
    func formFooter() -> some View {
        multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: General

private struct GeneralPane: View {
    @ObservedObject var model: AppModel
    @Bindable private var updater = Updater.shared

    private var indicatorExplanation: String {
        switch model.menuBarIndicator {
        case .currentSpace: "The number of the current Space on the display under the pointer."
        case .perDisplay: "The number of each display's current Space."
        case .everySpace: "A number for every Space; Spaces not shown on their display are dimmed."
        }
    }

    var body: some View {
        Form {
            Section {
                Picker(selection: $model.menuBarIndicator) {
                    ForEach(MenuBarIndicator.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    Text("Show")
                    Text(indicatorExplanation)
                }
                Toggle(isOn: $model.menuBarUnderlinesActiveDisplay) {
                    Text("Underline the Space of the active display")
                    Text("With more than one display: the display with the active menu bar, where the app you are typing in is.")
                }
                .disabled(model.menuBarIndicator == .currentSpace)
                Picker("Frame", selection: $model.menuBarFrame) {
                    ForEach(MenuBarFrame.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Shape", selection: $model.menuBarFrameShape) {
                    ForEach(MenuBarFrameShape.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .disabled(model.menuBarFrame == .none)
                Toggle(isOn: $model.menuBarShowsSpaceName) {
                    Text("Show the name of full-screen Spaces")
                    Text("The name Mission Control shows: the app, or both apps in split view. Desktops show their number alone.")
                }
                .disabled(model.menuBarIndicator != .currentSpace)
            } header: {
                Text("Menu Bar")
            } footer: {
                Text("A frame tells the Space's number apart from other numbers in the menu bar. Filled cuts the number out of the shape; a capsule around one digit is a circle.")
                    .foregroundStyle(.secondary)
                    .formFooter()
            }
            Section("Startup") {
                Toggle("Open at login", isOn: Binding(
                    get: { model.opensAtLogin },
                    set: { model.setOpensAtLogin($0) }))
            }
            Section {
                Toggle("Check for updates automatically", isOn: $updater.automaticallyChecks)
                Button("Check Now") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
            } header: {
                Text("Updates")
            } footer: {
                Text(updater.isAvailable
                     ? "SpaceJumper checks once a week."
                     : "Updates are only available in SpaceJumper.app.")
                    .foregroundStyle(.secondary)
                    .formFooter()
            }
            .disabled(!updater.isAvailable)
        }
        .formStyle(.grouped)
        // The window grows to fit the pane instead of scrolling it.
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}
