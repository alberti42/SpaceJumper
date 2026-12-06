import AppKit
import Carbon.HIToolbox
import Combine
import SpaceJumperCore

/// A shortcut recorded in Settings: an app's, or the one that goes back to
/// the previous Space.
enum ShortcutTarget: Hashable {
    case app(String)
    case previousSpace
}

/// State behind the menu and the Settings window: the current desktop, the
/// shortcut settings and the login item. Owns the switcher and the hotkeys.
@MainActor
final class AppModel: ObservableObject {
    private enum Key {
        /// Up to 2026-12-06, the Space shortcuts' modifiers as a menu choice
        /// (`ModifierPrefix`); read when `spaceModifiers` is not set.
        static let modifierPrefix = "modifierPrefix"
        static let spaceModifiers = "spaceModifiers"
        static let arrowKeys = "arrowKeysEnabled"
        static let desktopKeys = "desktopKeysEnabled"
        static let swipes = "swipesEnabled"
        static let wrapsAround = "wrapsAround"
        static let spaceNumbering = "spaceNumbering"
        static let appShortcuts = "appShortcuts"
        static let previousSpaceShortcut = "previousSpaceShortcut"
        /// Up to v0.9.0-beta.1, the modifiers of all app shortcuts; read once
        /// to convert the shortcuts, then removed.
        static let legacyAppModifierPrefix = "appModifierPrefix"
        static let followsReduceMotion = "followsReduceMotion"
        static let switchesOnActivation = "switchesOnActivation"
        static let pointerFollowsActivation = "pointerFollowsActivation"
        static let animationDuration = "animationDurationMilliseconds"
        static let menuBarFrame = "menuBarFrame"
        static let menuBarFrameShape = "menuBarFrameShape"
        static let menuBarShowsSpaceName = "menuBarShowsSpaceName"
        static let menuBarIndicator = "menuBarIndicator"
        static let menuBarUnderlinesActiveDisplay = "menuBarUnderlinesActiveDisplay"
        static let menuBarRevealsSooner = "menuBarRevealsSooner"
        static let menuBarRevealWait = "menuBarRevealWaitMilliseconds"
        /// Not in Settings: `defaults write io.alberti42.SpaceJumper
        /// menuBarHideDelayMilliseconds -int N`. Read every 5 s.
        static let menuBarHideDelay = "menuBarHideDelayMilliseconds"
        /// Set once SpaceJumper has shown macOS's Accessibility dialog by itself.
        static let accessibilityRequested = "accessibilityRequested"
    }

    /// Menu-bar text: the Space's number, or "F" on a full-screen Space when
    /// only desktops are numbered.
    @Published private(set) var menuBarTitle = "–"
    /// Mission Control's name of the current full-screen Space; nil on a desktop.
    @Published private(set) var spaceName: String?
    /// The labels of the modes `perDisplay` and `everySpace`, one group per
    /// display; empty for `currentSpace`.
    @Published private(set) var menuBarLabels: [[MenuBarLabel]] = []
    /// The display the underline marks (see `FocusDisplay`).
    private var focusDisplay = FocusDisplay()
    @Published private(set) var statusLine = ""
    /// Bindings that a switched-on macOS shortcut also uses.
    @Published private(set) var clashes: [ShortcutClash] = []
    @Published private(set) var loadError: String?
    @Published private(set) var opensAtLogin = LoginItem.isEnabled
    /// Swipes are switched on but the app lacks Accessibility permission.
    @Published private(set) var swipesNeedAccess = false
    /// The macOS settings the Settings window reports.
    @Published private(set) var macOSSettings = MacOSSettings()

    /// The modifier keys of ← → and 1–9 (Carbon's), recorded in Settings.
    @Published private(set) var spaceModifiers: Int {
        didSet { UserDefaults.standard.set(spaceModifiers, forKey: Key.spaceModifiers); registerHotKeys() }
    }
    /// Why the modifiers just recorded were refused.
    @Published private(set) var spaceModifiersRefusal: String?
    @Published var arrowKeysEnabled: Bool {
        didSet { UserDefaults.standard.set(arrowKeysEnabled, forKey: Key.arrowKeys); registerHotKeys() }
    }
    @Published var desktopKeysEnabled: Bool {
        didSet { UserDefaults.standard.set(desktopKeysEnabled, forKey: Key.desktopKeys); registerHotKeys() }
    }
    /// Intercept trackpad swipes between Spaces and switch without animation.
    @Published var swipesEnabled: Bool {
        didSet { UserDefaults.standard.set(swipesEnabled, forKey: Key.swipes); updateGestureTap() }
    }
    /// Moving past the last Space goes to the first, and back; for the arrow
    /// keys and swipes.
    @Published var wrapsAround: Bool {
        didSet { UserDefaults.standard.set(wrapsAround, forKey: Key.wrapsAround); switcher?.wrapsAround = wrapsAround }
    }

    /// How the menu-bar number and the shortcuts 1 … 9 count Spaces.
    @Published var spaceNumbering: SpaceNumbering {
        didSet {
            UserDefaults.standard.set(spaceNumbering.rawValue, forKey: Key.spaceNumbering)
            switcher?.numbering = spaceNumbering
            refresh()
        }
    }

    /// Shortcuts that jump to an app, in the order they were added.
    @Published private(set) var appShortcuts: [AppShortcut] {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(appShortcuts), forKey: Key.appShortcuts)
            registerHotKeys()
            updateInputTap()
        }
    }

    /// The shortcut that goes back to the previous Space of the display under
    /// the pointer (issue #2); nil until the user records one.
    @Published private(set) var previousSpaceShortcut: RecordedShortcut? {
        didSet {
            UserDefaults.standard.set(previousSpaceShortcut.flatMap { try? JSONEncoder().encode($0) },
                                      forKey: Key.previousSpaceShortcut)
            registerHotKeys()
            updateInputTap()
        }
    }

    /// Switch to a Space with a window of an app when the app is activated
    /// (⌘Tab, the Dock). Acts only while macOS's own option is off; off by
    /// default.
    @Published var switchesOnActivation: Bool {
        didSet {
            UserDefaults.standard.set(switchesOnActivation, forKey: Key.switchesOnActivation)
            updateInputTap()
        }
    }

    /// Move the pointer to the centre of the window that gets the keyboard
    /// focus, unless the user clicked that app (`PointerFollower`); off by default.
    @Published var pointerFollowsActivation: Bool {
        didSet {
            UserDefaults.standard.set(pointerFollowsActivation, forKey: Key.pointerFollowsActivation)
            updateInputTap()
        }
    }
    /// The ⌘Tab switch, the pointer setting or an app shortcut needs the input
    /// tap, and it does not run: the app lacks Accessibility access.
    @Published private(set) var inputNeedsAccess = false
    /// An app shortcut is to be taken from another app, and the force tap
    /// does not run: the app lacks Accessibility access.
    @Published private(set) var forceTapNeedsAccess = false
    /// Why a combination just recorded was refused: another shortcut of
    /// SpaceJumper uses it.
    @Published private(set) var recordingRefusals: [ShortcutTarget: String] = [:]
    /// The shortcuts being checked against other apps.
    @Published private(set) var probing: Set<ShortcutTarget> = []

    /// How long a switch slides, in milliseconds; 0 switches at once. For the
    /// shortcuts and swipes.
    @Published var animationMilliseconds: Int {
        didSet {
            UserDefaults.standard.set(animationMilliseconds, forKey: Key.animationDuration)
            switcher?.animationDuration = Double(animationMilliseconds) / 1000
        }
    }

    /// Cross-fade instead of sliding while macOS's Reduce motion is on.
    @Published var followsReduceMotion: Bool {
        didSet {
            UserDefaults.standard.set(followsReduceMotion, forKey: Key.followsReduceMotion)
            switcher?.transition = macOSSettings.transition(followingReduceMotion: followsReduceMotion)
        }
    }

    /// The frame around the desktop number in the menu bar.
    @Published var menuBarFrame: MenuBarFrame {
        didSet { UserDefaults.standard.set(menuBarFrame.rawValue, forKey: Key.menuBarFrame) }
    }
    @Published var menuBarFrameShape: MenuBarFrameShape {
        didSet { UserDefaults.standard.set(menuBarFrameShape.rawValue, forKey: Key.menuBarFrameShape) }
    }
    /// What the menu-bar item shows: one number, one per display, or every Space.
    @Published var menuBarIndicator: MenuBarIndicator {
        didSet {
            UserDefaults.standard.set(menuBarIndicator.rawValue, forKey: Key.menuBarIndicator)
            updateClickMonitor()
            refresh()
        }
    }
    /// Underlines the current Space of the display with the active menu bar,
    /// with more than one display.
    @Published var menuBarUnderlinesActiveDisplay: Bool {
        didSet {
            UserDefaults.standard.set(menuBarUnderlinesActiveDisplay, forKey: Key.menuBarUnderlinesActiveDisplay)
            updateClickMonitor()
            refresh()
        }
    }
    /// Shows Mission Control's name of a full-screen Space next to its number.
    @Published var menuBarShowsSpaceName: Bool {
        didSet { UserDefaults.standard.set(menuBarShowsSpaceName, forKey: Key.menuBarShowsSpaceName) }
    }

    /// Show the hidden menu bar as soon as the pointer touches the top edge
    /// (`MenuBarRevealer`); off by default.
    @Published var menuBarRevealsSooner: Bool {
        didSet { UserDefaults.standard.set(menuBarRevealsSooner, forKey: Key.menuBarRevealsSooner); updateMenuBarRevealer() }
    }
    /// How long the pointer stays at the top edge before the menu bar shows, 0 … 300 ms.
    @Published var menuBarRevealWaitMilliseconds: Int {
        didSet { UserDefaults.standard.set(menuBarRevealWaitMilliseconds, forKey: Key.menuBarRevealWait); updateMenuBarRevealer() }
    }

    private let switcher: SpaceSwitcher?
    private var menuBarRevealer: MenuBarRevealer?
    private let hotKeys = HotKeyCenter()
    private let prober = ShortcutProber()
    private let forceTap = ForceTap()
    /// While a shortcut field records, SpaceJumper's hotkeys are unregistered
    /// and every other hotkey is switched off (`PushSymbolicHotKeyMode`).
    private var isRecording = false
    private var symbolicHotKeyMode: UnsafeMutableRawPointer?
    private let gestureTap = GestureTap()
    private var accessTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var refreshTimer: Timer?
    /// The app SpaceJumper switched to after its activation, with the user's
    /// input count then. It is activated again, once, if WindowServer makes
    /// another app frontmost during that switch before the user's next input.
    private var followedApp: (app: NSRunningApplication, input: UInt64)?
    /// The user's input, for the ⌘Tab switch, the pointer and the app
    /// shortcuts' re-activation; runs while one of them is in use and
    /// Accessibility access is granted.
    private let inputTap = InputTap()
    /// Tells activations that come with a Space change from the user's.
    private var spaceChanges = SpaceChangeTracker(current: [])
    /// Runs on its own thread; asks the switcher for WindowServer's current
    /// Spaces from there (`SLSCopyManagedDisplaySpaces`, no state).
    private lazy var pointerFollower = PointerFollower(tap: inputTap) { [switcher] in
        Set(switcher?.displays().map(\.current) ?? [])
    }
    /// The app that was active before the latest activation.
    private var frontApp = NSWorkspace.shared.frontmostApplication
    /// The pending restart of the Dock after its preferences changed.
    private var dockRestart: DispatchWorkItem?
    /// A Dock slider is held; its changes wait for the release.
    private var isAdjustingDock = false
    private var dockChangedWhileAdjusting = false

    init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [Key.arrowKeys: true, Key.desktopKeys: true, Key.swipes: true,
                                     Key.wrapsAround: false, Key.switchesOnActivation: false,
                                     Key.pointerFollowsActivation: false,
                                     Key.animationDuration: 0, Key.followsReduceMotion: true,
                                     Key.menuBarShowsSpaceName: false, Key.menuBarUnderlinesActiveDisplay: true,
                                     Key.menuBarRevealsSooner: false,
                                     Key.menuBarRevealWait: 0])
        spaceModifiers = SpaceModifiers.stored(modifiers: defaults.object(forKey: Key.spaceModifiers) as? Int,
                                               legacyPrefix: defaults.string(forKey: Key.modifierPrefix))
        arrowKeysEnabled = defaults.bool(forKey: Key.arrowKeys)
        desktopKeysEnabled = defaults.bool(forKey: Key.desktopKeys)
        swipesEnabled = defaults.bool(forKey: Key.swipes)
        wrapsAround = defaults.bool(forKey: Key.wrapsAround)
        spaceNumbering = SpaceNumbering(rawValue: defaults.string(forKey: Key.spaceNumbering) ?? "") ?? .allSpaces
        let legacyModifiers = (ModifierPrefix(rawValue: defaults.string(forKey: Key.legacyAppModifierPrefix) ?? "")
            ?? .appDefault).carbonModifiers
        let stored = defaults.data(forKey: Key.appShortcuts)
            .flatMap { AppShortcut.decodeList($0, legacyModifiers: legacyModifiers) }
        appShortcuts = stored ?? []
        // Stores the letter format in the current one; data that cannot be
        // read is left alone.
        if let stored {
            defaults.set(try? JSONEncoder().encode(stored), forKey: Key.appShortcuts)
            defaults.removeObject(forKey: Key.legacyAppModifierPrefix)
        }
        previousSpaceShortcut = defaults.data(forKey: Key.previousSpaceShortcut)
            .flatMap { try? JSONDecoder().decode(RecordedShortcut.self, from: $0) }
        switchesOnActivation = defaults.bool(forKey: Key.switchesOnActivation)
        pointerFollowsActivation = defaults.bool(forKey: Key.pointerFollowsActivation)
        animationMilliseconds = defaults.integer(forKey: Key.animationDuration)
        followsReduceMotion = defaults.bool(forKey: Key.followsReduceMotion)
        menuBarFrame = MenuBarFrame(rawValue: defaults.string(forKey: Key.menuBarFrame) ?? "") ?? .none
        menuBarFrameShape = MenuBarFrameShape(rawValue: defaults.string(forKey: Key.menuBarFrameShape) ?? "") ?? .roundedRectangle
        menuBarShowsSpaceName = defaults.bool(forKey: Key.menuBarShowsSpaceName)
        menuBarIndicator = MenuBarIndicator(rawValue: defaults.string(forKey: Key.menuBarIndicator) ?? "") ?? .everySpace
        menuBarUnderlinesActiveDisplay = defaults.bool(forKey: Key.menuBarUnderlinesActiveDisplay)
        menuBarRevealsSooner = defaults.bool(forKey: Key.menuBarRevealsSooner)
        menuBarRevealWaitMilliseconds = defaults.integer(forKey: Key.menuBarRevealWait)

        do {
            switcher = try SpaceSwitcher()
            switcher?.wrapsAround = wrapsAround
            switcher?.numbering = spaceNumbering
            switcher?.animationDuration = Double(animationMilliseconds) / 1000
            switcher?.userInput = { [inputTap] in inputTap.isRunning ? inputTap.clicksAndKeys : nil }
        } catch {
            switcher = nil
            loadError = "\(error)"
        }

        switcher?.noteSpaces()
        registerHotKeys()
        refresh()
        forceTap.onPress = { [weak self] binding in
            log.info("hotkey \(binding.name, privacy: .public) (forced to take priority)")
            self?.perform(binding)
        }
        gestureTap.onSwitch = { [weak self] direction in
            guard let self, let switcher = self.switcher else { return }
            log.info("swipe \(direction.rawValue, privacy: .public)")
            switcher.move(direction)
            self.refresh()
        }
        updateGestureTap()
        updateInputTap()
        updateClickMonitor()
        refreshMacOSSettings()
        if switcher != nil { menuBarRevealer = MenuBarRevealer() }
        updateMenuBarRevealer()

        // Also posted when another tool, or the Dock, changes the Space.
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            log.info("activeSpaceDidChange")
            MainActor.assumeIsolated {
                guard let self else { return }
                let current = self.windowServerCurrentSpaces()
                self.switcher?.noteSpaces()
                self.spaceChanges.spaceDidChange(to: current, input: self.userInput)
                self.pointerFollower.spaceChanged(to: current)
                self.refresh()
            }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                self?.applicationDidActivate(app)
                self?.followMenuBarDisplay()
            }
        })
        // A letter's key depends on the keyboard layout (see KeyboardLayout).
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.registerHotKeys() }
        })
        // Reduce motion can be switched on or off in System Settings at any time.
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshMacOSSettings() }
        })
        // macOS shortcuts can be switched on or off in System Settings at any time.
        spaceChanges = SpaceChangeTracker(current: windowServerCurrentSpaces())
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                // In case an announcement of a Space change was missed.
                if let self {
                    let current = self.windowServerCurrentSpaces()
                    self.switcher?.noteSpaces()
                    self.spaceChanges.resynchronize(current)
                    self.pointerFollower.spacesResynchronized(current)
                }
                self?.refreshClashes()
                self?.refreshMacOSSettings()
                self?.updateMenuBarRevealer()
                self?.updateInputTap()
                self?.updateForceTap()
            }
        }
    }

    /// Whether SpaceJumper switches when an app is activated: the setting is
    /// on and macOS's own switch is off, so that only one of them switches.
    var switchesOnActivationEffectively: Bool {
        switchesOnActivation && !macOSSettings.switchesOnActivateEffectively
    }

    /// Switches to a Space with a window of the activated app, as macOS does
    /// with its option on. A hidden app is left to the Dock: when the app is
    /// unhidden on another Space, the Dock switches by itself, with its slide,
    /// even with the option off, and its trigger (WindowServer notification
    /// 1415) can come before the activation reaches SpaceJumper (macOS 27.0.1).
    private func applicationDidActivate(_ app: NSRunningApplication?) {
        let previous = frontApp
        frontApp = app
        guard let app, app.processIdentifier != getpid(), let switcher else { return }
        let name = app.localizedName ?? "pid \(app.processIdentifier)"
        let input = userInput
        // WindowServer brings an app of the new Space to the front when the
        // Space changes (see SpaceChangeTracker). Following it could switch
        // away from the Space just reached; after a switch on activation it
        // would also take the focus from the app the user chose.
        if spaceChanges.isChanging(current: windowServerCurrentSpaces(), input: input) {
            if let followed = followedApp, followed.app != app, input == followed.input {
                log.info("activate \(name, privacy: .public) during the Space change; activating \(followed.app.localizedName ?? "?", privacy: .public) again")
                followedApp = nil
                followed.app.activate()
            } else {
                if followedApp?.app == app {
                    // WindowServer activated the chosen app itself.
                    followedApp = nil
                } else {
                    log.info("activate \(name, privacy: .public) during the Space change; not followed")
                }
                pointerFollower.appActivated(app, spaces: windowServerCurrentSpaces())
            }
            return
        }
        followedApp = nil
        focusDisplay.userActed()
        // When the active app is hidden or quits, macOS activates another
        // app and does not change the Space. The activation arrives 10–16 ms
        // before the hide or quit is announced, but the previous app already
        // reports itself hidden, or its process is gone (macOS 27.0.1).
        let previousClosed = if let previous, previous != app {
            previous.isHidden || previous.isTerminated || kill(previous.processIdentifier, 0) != 0
        } else { false }
        pointerFollower.appActivated(app, afterClose: previousClosed, spaces: windowServerCurrentSpaces())
        if previousClosed, let previous {
            log.info("activate \(name, privacy: .public) after \(previous.localizedName ?? "?", privacy: .public) was hidden or quit; not followed")
            return
        }
        refreshMacOSSettings()
        if switchesOnActivationEffectively, input != nil {
            if app.isHidden {
                log.info("activate \(name, privacy: .public): hidden, left to the Dock")
            } else {
                log.info("activate \(name, privacy: .public)")
                follow(app, switcher)
            }
        }
    }

    /// The user's input count, or nil while the input tap does not run.
    private var userInput: UInt64? {
        inputTap.isRunning ? inputTap.inputCount : nil
    }

    /// Runs the input tap while the ⌘Tab switch or the pointer setting is on,
    /// or an app shortcut or the previous-Space shortcut exists, and
    /// Accessibility access is granted; and the
    /// pointer follower while its setting is on. Called again every 5 s until
    /// access is granted.
    private func updateInputTap() {
        guard switchesOnActivation || pointerFollowsActivation || !appShortcuts.isEmpty
                || previousSpaceShortcut != nil else {
            pointerFollower.stop()
            inputTap.stop()
            inputNeedsAccess = false
            return
        }
        inputNeedsAccess = !(AXIsProcessTrusted() && inputTap.start())
        if pointerFollowsActivation, !inputNeedsAccess {
            pointerFollower.start()
        } else {
            pointerFollower.stop()
        }
    }

    /// An app shortcut: switches to the Space of the app's frontmost window,
    /// then opens the app through Launch Services, whose window is then on the
    /// current Space, so the Dock does not switch as well. Opening a running
    /// app sends it the reopen event that a click on its Dock icon sends: the
    /// app is activated and opens a window if it has none. An app that is not
    /// open is launched; a hidden app is shown and left to the Dock, as with ⌘Tab.
    /// A second press while the app is active does nothing, unless the app has
    /// no window on screen (its window closed or minimized): then it gets the
    /// reopen event too, as from a Dock click.
    private func jump(toApp bundleIdentifier: String) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first else {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
                log.error("app \(bundleIdentifier, privacy: .public) not found")
                NSSound.beep()
                return
            }
            log.info("open \(bundleIdentifier, privacy: .public)")
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return
        }
        guard !app.isActive || !Self.hasWindowOnScreen(app.processIdentifier) else { return }
        pointerFollower.appShortcutChose(app.processIdentifier)
        if !app.isHidden, let switcher { follow(app, switcher) }
        guard let url = app.bundleURL else {
            log.info("activate \(bundleIdentifier, privacy: .public): no bundle URL")
            app.activate()
            return
        }
        log.info("reopen \(bundleIdentifier, privacy: .public)")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Whether the process has a normal window (layer 0) on screen, on the
    /// current Space; minimized windows are not on screen.
    private static func hasWindowOnScreen(_ pid: pid_t) -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return windows.contains {
            ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
                && ($0[kCGWindowAlpha as String] as? Double ?? 1) > 0
        }
    }

    /// Asks for an app and adds a shortcut for it: ⌃⌘ and a free letter,
    /// checked against other apps like a recorded one.
    func addAppShortcut() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add"
        AppActivation.activate()
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url),
              let identifier = bundle.bundleIdentifier,
              !appShortcuts.contains(where: { $0.bundleIdentifier == identifier })
        else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        let spaceBindings = HotKeyBinding.enabled(modifiers: spaceModifiers, arrowKeys: arrowKeysEnabled,
                                                  desktopKeys: desktopKeysEnabled)
        var taken = appShortcuts
        var keys = AppShortcut.suggestedKeys(for: name, taken: taken)
        // A suggestion that a Space shortcut uses (⌃⌘ as their prefix) is skipped.
        while let candidate = keys, RecordedShortcut.user(of: candidate, among: otherShortcuts(than: .app(identifier)),
                                                          spaceBindings: spaceBindings,
                                                          keyCode: KeyboardLayout.keyCode(for:)) != nil {
            taken.append(AppShortcut(keys: candidate, bundleIdentifier: "", name: ""))
            keys = AppShortcut.suggestedKeys(for: name, taken: taken)
        }
        guard let keys else { return }
        appShortcuts.append(AppShortcut(keys: keys, bundleIdentifier: identifier, name: name))
        probe(.app(identifier))
    }

    func removeAppShortcut(_ shortcut: AppShortcut) {
        appShortcuts.removeAll { $0.bundleIdentifier == shortcut.bundleIdentifier }
        recordingRefusals[.app(shortcut.bundleIdentifier)] = nil
    }

    func removePreviousSpaceShortcut() {
        previousSpaceShortcut = nil
        recordingRefusals[.previousSpace] = nil
    }

    /// A shortcut field starts recording: SpaceJumper's hotkeys are
    /// unregistered so that the field receives them, and every other hotkey is
    /// switched off, other apps' included, so that a combination another app
    /// uses reaches the field too. That works only with Accessibility access
    /// (HotKeyProbe, macOS 27.2, 2026-12-05: without it ⌃⌘B, which another
    /// app takes, never reached the field).
    func beginRecording() {
        guard !isRecording else { return }
        isRecording = true
        hotKeys.unregisterAll()
        forceTap.update([])
        if AXIsProcessTrusted() {
            symbolicHotKeyMode = PushSymbolicHotKeyMode(OptionBits(kHIHotKeyModeAllDisabled))
        }
    }

    func endRecording() {
        guard isRecording else { return }
        isRecording = false
        if let symbolicHotKeyMode { PopSymbolicHotKeyMode(symbolicHotKeyMode) }
        symbolicHotKeyMode = nil
        registerHotKeys()
    }

    /// Sets the modifier keys of the Space shortcuts, unless a recorded
    /// shortcut (an app's, the previous Space's) would then share keys with
    /// one of them. Returns the reason for a refusal, also published in
    /// `spaceModifiersRefusal`.
    func setSpaceModifiers(_ modifiers: Int) -> String? {
        let bindings = HotKeyBinding.enabled(modifiers: modifiers, arrowKeys: arrowKeysEnabled,
                                             desktopKeys: desktopKeysEnabled)
        var refusal: String?
        if SpaceModifiers.problem(modifiers) == .needsModifier {
            refusal = "The Space shortcuts need ⌃, ⌥ or ⌘."
        } else if let other = otherShortcuts(than: nil).first(where: {
            RecordedShortcut.user(of: $0.keys, among: [], spaceBindings: bindings,
                                  keyCode: KeyboardLayout.keyCode(for:)) != nil
        }) {
            refusal = "\(KeyCombination.symbols(modifiers)) not recorded: \(other.keys.name) is already the shortcut of \(other.name)."
        }
        spaceModifiersRefusal = refusal
        if refusal == nil, modifiers != spaceModifiers { spaceModifiers = modifiers }
        return refusal
    }

    /// The clashes with macOS shortcuts of ← → and 1–9, for the Spaces pane.
    var spaceShortcutClashes: [ShortcutClash] {
        clashes.filter {
            switch $0.binding.action {
            case .move, .desktop: true
            case .app, .previousSpace: false
            }
        }
    }

    /// The clashes with macOS shortcuts of a recorded shortcut, for its row.
    func clashes(of target: ShortcutTarget) -> [ShortcutClash] {
        clashes.filter {
            switch ($0.binding.action, target) {
            case (.app(let identifier), .app(let wanted)): identifier == wanted
            case (.previousSpace, .previousSpace): true
            default: false
            }
        }
    }

    /// The recorded shortcut of `target`.
    func recorded(_ target: ShortcutTarget) -> RecordedShortcut? {
        switch target {
        case .app(let identifier): appShortcuts.first { $0.bundleIdentifier == identifier }?.recorded
        case .previousSpace: previousSpaceShortcut
        }
    }

    private func setRecorded(_ shortcut: RecordedShortcut, for target: ShortcutTarget) {
        switch target {
        case .app(let identifier):
            guard let index = appShortcuts.firstIndex(where: { $0.bundleIdentifier == identifier }) else { return }
            appShortcuts[index].recorded = shortcut
        case .previousSpace:
            previousSpaceShortcut = shortcut
        }
    }

    /// The name shown for `target` in a refusal and the log.
    private func name(of target: ShortcutTarget) -> String {
        switch target {
        case .app(let identifier): appShortcuts.first { $0.bundleIdentifier == identifier }?.name ?? identifier
        case .previousSpace: "Go to the previous Space"
        }
    }

    /// Every recorded shortcut except `target`'s, by name.
    private func otherShortcuts(than target: ShortcutTarget?) -> [(name: String, keys: KeyCombination)] {
        var others = appShortcuts.filter { target != .app($0.bundleIdentifier) }.map { ($0.name, $0.keys) }
        if target != .previousSpace, let previousSpaceShortcut {
            others.append(("Go to the previous Space", previousSpaceShortcut.keys))
        }
        return others
    }

    /// Gives a shortcut the combination recorded for it, unless another
    /// shortcut of SpaceJumper uses it, and checks it against other apps.
    /// Returns false when it was refused (`recordingRefusals` says why).
    @discardableResult
    func record(_ keys: KeyCombination, for target: ShortcutTarget) -> Bool {
        if case .app(let identifier) = target, !appShortcuts.contains(where: { $0.bundleIdentifier == identifier }) {
            return false
        }
        let spaceBindings = HotKeyBinding.enabled(modifiers: spaceModifiers, arrowKeys: arrowKeysEnabled,
                                                  desktopKeys: desktopKeysEnabled)
        if let user = RecordedShortcut.user(of: keys, among: otherShortcuts(than: target), spaceBindings: spaceBindings,
                                            keyCode: KeyboardLayout.keyCode(for:)) {
            recordingRefusals[target] = "\(keys.name) is already the shortcut of \(user)."
            return false
        }
        recordingRefusals[target] = nil
        guard recorded(target)?.keys != keys else { return true }
        setRecorded(RecordedShortcut(keys: keys), for: target)
        probe(target)
        return true
    }

    /// Checks a shortcut against other apps (`ShortcutProber`). While the
    /// check runs, SpaceJumper's hotkeys are unregistered, so that its own
    /// does not take the press. When another app takes it, that app acts on
    /// the press.
    func probe(_ target: ShortcutTarget) {
        guard let shortcut = recorded(target), let keyCode = KeyboardLayout.keyCode(for: shortcut.keys.key) else { return }
        probing.insert(target)
        hotKeys.unregisterAll()
        forceTap.update([])
        prober.probe(keyCode: keyCode,
                     flags: HotKeyBinding.keyboardEventFlags(keyCode: keyCode, modifiers: shortcut.keys.modifiers)) { [weak self] free in
            guard let self else { return }
            probing.remove(target)
            if var current = recorded(target), current.keys == shortcut.keys {
                let result: RecordedShortcut.Probe = switch free {
                case true?: .free
                case false?: .taken
                case nil: .unchecked
                }
                log.info("shortcut \(shortcut.keys.name, privacy: .public) for \(self.name(of: target), privacy: .public): \(result.rawValue, privacy: .public)")
                current.probe = result
                if result != .taken { current.takesFromOtherApps = false }
                setRecorded(current, for: target)
            }
            registerHotKeys()
        }
    }

    /// The user's choice to force a shortcut to take priority over the other
    /// app that uses it.
    func setTakesFromOtherApps(_ takes: Bool, for target: ShortcutTarget) {
        guard var shortcut = recorded(target) else { return }
        shortcut.takesFromOtherApps = takes
        setRecorded(shortcut, for: target)
    }

    private func follow(_ app: NSRunningApplication, _ switcher: SpaceSwitcher) {
        guard switcher.followActivation(ofProcess: app.processIdentifier) != nil else { return }
        if let input = userInput { followedApp = (app, input) }
        refresh()
    }

    /// The current Space of every display as WindowServer reports it, without
    /// the switcher's record of a switch in progress.
    private func windowServerCurrentSpaces() -> Set<UInt64> {
        Set(switcher?.displays().map(\.current) ?? [])
    }

    /// The shortcuts registered with `RegisterEventHotKey`.
    private var hotKeyBindings: [HotKeyBinding] {
        HotKeyBinding.enabled(modifiers: spaceModifiers, arrowKeys: arrowKeysEnabled, desktopKeys: desktopKeysEnabled)
            + HotKeyBinding.previousSpace(previousSpaceShortcut, registration: .hotKey, keyCode: KeyboardLayout.keyCode(for:))
            + HotKeyBinding.appKeys(appShortcuts, registration: .hotKey, keyCode: KeyboardLayout.keyCode(for:))
    }

    /// The recorded shortcuts forced to take priority, for the force tap.
    private var tappedBindings: [HotKeyBinding] {
        HotKeyBinding.previousSpace(previousSpaceShortcut, registration: .tap, keyCode: KeyboardLayout.keyCode(for:))
            + HotKeyBinding.appKeys(appShortcuts, registration: .tap, keyCode: KeyboardLayout.keyCode(for:))
    }

    /// The shortcuts in use, as the Settings window lists them.
    var enabledBindings: [HotKeyBinding] { hotKeyBindings + tappedBindings }

    /// What the menu shows to point to the Settings window, if anything.
    var attentionMessage: String? {
        if swipesNeedAccess { return "Swipes need Accessibility access; see Settings." }
        if switchesOnActivation, inputNeedsAccess { return "⌘Tab needs Accessibility access; see Settings." }
        if forceTapNeedsAccess { return "A shortcut forced to take priority needs Accessibility access; see Settings." }
        if !clashes.isEmpty { return "Some shortcuts conflict; see Settings." }
        if macOSSettings.switchOnActivateNeeded(spaceJumperSwitches: switchesOnActivation) == false {
            return "⌘Tab needs a macOS option turned off; see Settings."
        }
        return nil
    }

    func requestAccessibilityPermission() {
        GestureTap.requestAccessibilityPermission()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func setOpensAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.setEnabled(enabled)
        } catch {
            NSLog("SpaceJumper: could not change the login item: \(error.localizedDescription)")
        }
        opensAtLogin = LoginItem.isEnabled
        if LoginItem.status == .requiresApproval { LoginItem.openSystemSettings() }
    }

    /// Reads the trackpad and Mission Control preferences again; System
    /// Settings can change them at any time.
    func refreshMacOSSettings() {
        func value(_ key: String, _ domain: String) -> CFPropertyList? {
            CFPreferencesAppSynchronize(domain as CFString)
            return CFPreferencesCopyAppValue(key as CFString, domain as CFString)
        }
        let trackpad = "com.apple.AppleMultitouchTrackpad"
        let settings = MacOSSettings(
            threeFingerHorizontalSwipe: value("TrackpadThreeFingerHorizSwipeGesture", trackpad) as? Int,
            fourFingerHorizontalSwipe: value("TrackpadFourFingerHorizSwipeGesture", trackpad) as? Int,
            rearrangesSpaces: value("mru-spaces", "com.apple.dock") as? Bool,
            switchesOnActivate: value("AppleSpacesSwitchOnActivate", kCFPreferencesAnyApplication as String) as? Bool,
            reducesMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            dockAutohides: DockPreferences.value("autohide") as? Bool,
            dockAutohideDelay: DockPreferences.value(DockPreferences.autohideDelay) as? Double,
            dockDigDuration: DockPreferences.value(DockPreferences.digDuration) as? Double,
            dockAnimationModifier: DockPreferences.value(DockPreferences.animationModifier) as? Double,
            menuBarHiding: MenuBarPreferences.hiding())
        switcher?.transition = settings.transition(followingReduceMotion: followsReduceMotion)
        if settings != macOSSettings {
            let hidingChanged = settings.menuBarHiding != macOSSettings.menuBarHiding
            macOSSettings = settings
            if hidingChanged { updateMenuBarRevealer() }
        }
    }

    /// macOS's "Automatically hide and show the menu bar".
    func setMenuBarHiding(_ hiding: MenuBarHiding) {
        MenuBarPreferences.setHiding(hiding)
        refreshMacOSSettings()
    }

    /// The revealer runs while its setting is on and the menu bar hides somewhere.
    private func updateMenuBarRevealer() {
        menuBarRevealer?.update(enabled: menuBarRevealsSooner && macOSSettings.menuBarHiding != .never,
                                wait: Double(menuBarRevealWaitMilliseconds) / 1000,
                                hideDelay: Self.menuBarHideDelay)
    }

    /// The hidden setting `menuBarHideDelayMilliseconds`, or `MenuBarReveal`'s default.
    private static var menuBarHideDelay: TimeInterval {
        (UserDefaults.standard.object(forKey: Key.menuBarHideDelay) as? Int)
            .map { Double(max($0, 0)) / 1000 } ?? MenuBarReveal.defaultHideDelay
    }

    func openMenuBarSettings() {
        openSystemSettings("com.apple.ControlCenter-Settings.extension")
    }

    /// Sets macOS's "When switching to an application, switch to a Space with
    /// open windows for the application" and tells WindowServer, as System
    /// Settings does: the Dock passes the preference on only when it starts
    /// (macOS 27.0.1).
    func setMacOSSwitchesOnActivate(_ on: Bool) {
        CFPreferencesSetValue("AppleSpacesSwitchOnActivate" as CFString, on as CFBoolean,
                              kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let applied = switcher != nil && SkyLightServer.setSwitchesOnAppActivation(on)
        log.info("AppleSpacesSwitchOnActivate set to \(on, privacy: .public), WindowServer told: \(applied, privacy: .public)")
        refreshMacOSSettings()
    }

    /// Sets macOS's "Automatically rearrange Spaces based on most recent use"
    /// and restarts the Dock, as `defaults write com.apple.dock mru-spaces`
    /// followed by `killall Dock` does. Whether the Dock would follow without
    /// the restart was not tested.
    func setMacOSRearrangesSpaces(_ on: Bool) {
        CFPreferencesSetAppValue("mru-spaces" as CFString, on as CFBoolean, "com.apple.dock" as CFString)
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        log.info("mru-spaces set to \(on, privacy: .public)")
        dockDidChange()
    }

    /// "Automatically hide and show the Dock"; the Dock follows without a restart.
    func setDockAutohides(_ on: Bool) {
        DockPreferences.setAutohides(on)
        refreshMacOSSettings()
    }

    /// How long the pointer rests at the edge of a desktop before the hidden
    /// Dock appears, rounded to 10 ms; macOS's default deletes the key.
    func setDockDesktopWait(milliseconds: Double) {
        setDockWait(DockPreferences.autohideDelay, milliseconds,
                    current: macOSSettings.dockDesktopWaitMilliseconds,
                    default: MacOSSettings.defaultDockAutohideDelay)
    }

    /// How long the pointer pushes against the edge in a full-screen app
    /// before the hidden Dock appears, rounded to 10 ms; macOS's default
    /// deletes the key.
    func setDockPush(milliseconds: Double) {
        setDockWait(DockPreferences.digDuration, milliseconds,
                    current: macOSSettings.dockPushMilliseconds,
                    default: MacOSSettings.defaultDockDigDuration)
    }

    private func setDockWait(_ key: String, _ milliseconds: Double, current: Int, default seconds: Double) {
        let rounded = Int((milliseconds / 10).rounded()) * 10
        guard rounded != current else { return }
        let value = Double(rounded) / 1000
        DockPreferences.set([key: value == seconds ? nil : value])
        dockDidChange()
    }

    /// The hidden Dock's slide as a share of macOS's, rounded to 5 %; 1 deletes
    /// the key.
    func setDockAnimationShare(_ share: Double) {
        let rounded = (share * 20).rounded() / 20
        guard rounded != macOSSettings.dockAnimationShare else { return }
        DockPreferences.set([DockPreferences.animationModifier: rounded >= 1 ? nil : rounded])
        dockDidChange()
    }

    /// Deletes every key SpaceJumper writes for the hidden Dock.
    func restoreDockDefaults() {
        DockPreferences.set([DockPreferences.autohideDelay: nil, DockPreferences.digDuration: nil,
                             DockPreferences.animationModifier: nil])
        dockDidChange()
    }

    /// Called when a Dock slider is grabbed and released. While one is held,
    /// the Dock is not restarted; on release it is, if a value changed.
    func dockSliderEditing(_ editing: Bool) {
        isAdjustingDock = editing
        if !editing && dockChangedWhileAdjusting {
            dockChangedWhileAdjusting = false
            scheduleDockRestart()
        }
    }

    /// The Dock reads the keys only when it starts. It is restarted after the
    /// slider is released, or 0.5 s after the last change from the keyboard,
    /// so that moving a slider restarts it once.
    private func dockDidChange() {
        refreshMacOSSettings()
        dockRestart?.cancel()
        if isAdjustingDock {
            dockChangedWhileAdjusting = true
        } else {
            scheduleDockRestart()
        }
    }

    private func scheduleDockRestart() {
        dockRestart?.cancel()
        let restart = DispatchWorkItem { DockPreferences.restartDock() }
        dockRestart = restart
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: restart)
    }

    func openTrackpadSettings() {
        openSystemSettings("com.apple.Trackpad-Settings.extension")
    }

    /// Accessibility → Motion, where Reduce motion is on macOS 27.0.1 (checked:
    /// `?Motion` opens it; `?Display` opens Display, which no longer has it).
    func openReduceMotionSettings() {
        openSystemSettings("com.apple.Accessibility-Settings.extension?Motion")
    }

    func openMissionControlSettings() {
        openSystemSettings("com.apple.Desktop-Settings.extension")
    }

    private func openSystemSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    /// The values of Copy Diagnostics… that the model knows; the Mac's details
    /// and the recent log are added by `DiagnosticsCopier`.
    func diagnostics() -> Diagnostics {
        var d = Diagnostics()
        d.accessibilityGranted = GestureTap.hasAccessibilityPermission
        d.skyLightError = loadError
        d.swipeTapRunning = gestureTap.isRunning
        d.displays = switcher?.displays() ?? []
        d.activeDisplay = switcher?.activeDisplay()?.identifier
        let duration = animationMilliseconds == 0 ? "off"
            : "\(animationMilliseconds) ms, \(macOSSettings.transition(followingReduceMotion: followsReduceMotion) == .crossFade ? "cross-fade (Reduce motion on)" : "slide")"
        d.settings = [
            .init("Modifier keys", KeyCombination.symbols(spaceModifiers)),
            .init("Move between Spaces", arrowKeysEnabled ? "on" : "off"),
            .init("Go to a Space by number", desktopKeysEnabled ? "on" : "off"),
            .init("Numbering", spaceNumbering.title),
            .init("Trackpad swipes", swipesEnabled ? "on" : "off"),
            .init("Wrap around", wrapsAround ? "on" : "off"),
            .init("Go to the previous Space", previousSpaceShortcut.map { shortcut in
                "\(shortcut.keys.name) (\(shortcut.registration == .tap ? "taken, forced to take priority" : shortcut.registration == .none ? "taken, not registered" : shortcut.probe.rawValue))"
            } ?? "none"),
            .init("App shortcuts", appShortcuts.isEmpty ? "none"
                  : appShortcuts.map { shortcut in
                      let state = switch shortcut.registration {
                      case .hotKey: shortcut.probe.rawValue
                      case .tap: "taken, forced to take priority"
                      case .none: "taken, not registered"
                      }
                      return "\(shortcut.keys.name) \(shortcut.name) (\(state))"
                  }.joined(separator: ", ")),
            .init("Transition duration", duration),
            .init("Follow Reduce motion", followsReduceMotion ? "on" : "off"),
            .init("Switch instantly with ⌘Tab", switchesOnActivation ? "on" : "off"),
            .init("Move the pointer to the app", pointerFollowsActivation ? "on" : "off"),
            .init("Menu-bar frame", "\(menuBarFrame.title), \(menuBarFrameShape.title)"),
            .init("Menu-bar Space name", menuBarShowsSpaceName ? "on" : "off"),
            .init("Menu-bar indicator", "\(menuBarIndicator.title), underline \(menuBarUnderlinesActiveDisplay ? "on" : "off")"),
            .init("Show the menu bar sooner", menuBarRevealsSooner ? "on, wait \(menuBarRevealWaitMilliseconds) ms" : "off"),
            .init("Open at login", opensAtLogin ? "on" : "off"),
        ]
        d.macOSSettings = [
            .init("Swipe between full-screen applications", macOSSettings.swipeSetting ?? "not set"),
            .init("Reduce motion", macOSSettings.reducesMotion ? "on" : "off"),
            .init("Switch to a Space with open windows (⌘Tab)", macOSSettings.switchesOnActivateEffectively ? "on" : "off"),
            .init("Automatically rearrange Spaces", macOSSettings.rearrangesSpacesEffectively ? "on" : "off"),
            .init("Automatically hide the Dock", macOSSettings.dockAutohidesEffectively ? "on" : "off"),
            .init("Dock autohide-delay", macOSSettings.dockAutohideDelay.map { "\($0) s" } ?? "not set"),
            .init("Dock digduration-duration", macOSSettings.dockDigDuration.map { "\($0) s" } ?? "not set"),
            .init("Dock autohide-time-modifier", macOSSettings.dockAnimationModifier.map { "\($0)" } ?? "not set"),
            .init("Automatically hide the menu bar", macOSSettings.menuBarHiding.title),
        ]
        d.shortcuts = enabledBindings.map(\.name)
        d.clashes = clashes.map(\.description)
        return d
    }

    func openKeyboardShortcutsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Starts or stops the gesture tap to match the setting and the
    /// permission. Without permission it shows macOS's Accessibility dialog
    /// once, then checks every 2 s until the user grants it.
    private func updateGestureTap() {
        guard swipesEnabled, switcher != nil else {
            gestureTap.stop()
            stopWaitingForAccess()
            swipesNeedAccess = false
            return
        }
        if GestureTap.hasAccessibilityPermission, gestureTap.start() {
            stopWaitingForAccess()
            swipesNeedAccess = false
            return
        }
        swipesNeedAccess = true
        if !UserDefaults.standard.bool(forKey: Key.accessibilityRequested) {
            UserDefaults.standard.set(true, forKey: Key.accessibilityRequested)
            GestureTap.requestAccessibilityPermission()
        }
        if accessTimer == nil {
            accessTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, GestureTap.hasAccessibilityPermission else { return }
                    self.updateGestureTap()
                }
            }
        }
    }

    private func stopWaitingForAccess() {
        accessTimer?.invalidate()
        accessTimer = nil
    }

    /// Registers the hotkeys and updates the force tap; not while a shortcut
    /// field records or a shortcut is checked.
    private func registerHotKeys() {
        hotKeys.unregisterAll()
        guard switcher != nil, !isRecording, !prober.isProbing else { return }
        for binding in hotKeyBindings {
            // A refused registration is only logged: `RegisterEventHotKey` does
            // not refuse keys another app holds; `ShortcutProber` finds those.
            let status = hotKeys.register(keyCode: binding.keyCode, modifiers: binding.modifiers, action: { [weak self] in
                log.info("hotkey \(binding.name, privacy: .public)")
                // The input tap counted this press; it does not make the Space
                // count as visited. (A press the force tap takes never reaches it.)
                self?.inputTap.excuseKeyPress()
                self?.perform(binding)
            })
            if status != noErr {
                log.error("hotkey \(binding.name, privacy: .public) not registered (error \(status))")
            }
        }
        updateForceTap()
        refreshClashes()
    }

    /// Runs the force tap while a shortcut is to be taken from another app
    /// and Accessibility access is granted. Called again every 5 s.
    private func updateForceTap() {
        guard switcher != nil, !isRecording, !prober.isProbing else { return }
        let bindings = tappedBindings
        let running = forceTap.update(bindings)
        let needsAccess = !bindings.isEmpty && !running
        if needsAccess != forceTapNeedsAccess { forceTapNeedsAccess = needsAccess }
    }

    private func perform(_ binding: HotKeyBinding) {
        guard let switcher else { return }
        switch binding.action {
        case .move(let direction): switcher.move(direction)
        case .desktop(let number): switcher.goToSpace(numbered: number)
        case .app(let bundleIdentifier): jump(toApp: bundleIdentifier)
        case .previousSpace:
            if switcher.goToPreviousSpace() == nil { log.info("no previous Space") }
        }
        refresh()
    }

    /// Reads the current Space. Right after a switch WindowServer can still
    /// report the old one, so the switcher's own record is used.
    private func refresh() {
        refreshClashes()
        let status: SpaceStatus
        if let switcher, let display = switcher.activeDisplay() {
            status = .make(current: switcher.currentSpace(of: display), spaces: display.spaces, numbering: spaceNumbering,
                           appName: { NSRunningApplication(processIdentifier: $0)?.localizedName })
        } else {
            status = .unavailable(loadError ?? "No Spaces found.")
        }
        menuBarTitle = status.title
        spaceName = status.name
        statusLine = status.line
        refreshMenuBarLabels()
    }

    /// Reads every display's current Space and the active menu bar's display,
    /// updates `focusDisplay`, and builds the labels of the modes `perDisplay`
    /// and `everySpace`.
    private func refreshMenuBarLabels() {
        guard let switcher else { return }
        let displays = switcher.displays()
        let current = Dictionary(displays.map { ($0.identifier, switcher.currentSpace(of: $0)) },
                                 uniquingKeysWith: { first, _ in first })
        let before = focusDisplay.display
        focusDisplay.update(menuBarDisplay: switcher.activeMenuBarDisplay(), currentSpaces: current)
        if focusDisplay.display != before {
            log.info("underlined display \(self.focusDisplay.display ?? "none", privacy: .public)")
        }
        let labels = MenuBarLabel.make(menuBarIndicator, displays: displays, current: switcher.currentSpace(of:),
                                       activeDisplay: focusDisplay.display, numbering: spaceNumbering,
                                       underlinesActive: menuBarUnderlinesActiveDisplay)
        if labels != menuBarLabels { menuBarLabels = labels }
    }

    /// The active menu bar moves to the activated app's display 27–110 ms
    /// after `didActivateApplicationNotification` (measured 2026-12-06), and
    /// SkyLight announces no such change, so the labels are read again a few
    /// times after an activation or a click; the last read settles
    /// `focusDisplay`.
    private static let menuBarFollowDelays: [TimeInterval] = [0.05, 0.1, 0.2, 0.3]

    private func followMenuBarDisplay() {
        guard menuBarIndicator != .currentSpace else { return }
        for delay in Self.menuBarFollowDelays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                let before = self.focusDisplay.display
                if delay == Self.menuBarFollowDelays.last { self.focusDisplay.userActionSettled() }
                if self.focusDisplay.display != before {
                    log.info("underlined display \(self.focusDisplay.display ?? "none", privacy: .public) (settled)")
                }
                self.refreshMenuBarLabels()
            }
        }
    }

    /// Clicks anywhere outside SpaceJumper, while the underline is shown: a
    /// click into the app that is already active, on another display, moves
    /// the menu bar without an activation. A global monitor of mouse events
    /// needs no Accessibility (key events would).
    private var clickMonitor: Any?

    private func updateClickMonitor() {
        let wanted = menuBarIndicator != .currentSpace && menuBarUnderlinesActiveDisplay
        if wanted, clickMonitor == nil {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.focusDisplay.userActed()
                    self?.followMenuBarDisplay()
                }
            }
        } else if !wanted, let monitor = clickMonitor {
            NSEvent.removeMonitor(monitor)
            clickMonitor = nil
        }
    }

    private func refreshClashes() {
        let found = switcher?.clashes(with: enabledBindings) ?? []
        if found != clashes { clashes = found }
    }
}
