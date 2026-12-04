import AppKit
import ApplicationServices
import SpaceJumperCore

/// "Move the pointer to the app you switch to": when a window of the
/// frontmost app gets the keyboard focus, the pointer moves to its centre,
/// unless `PointerFollowRule` says otherwise. Focus changes come from an
/// Accessibility observer per app (`kAXFocusedWindowChangedNotification`)
/// and from app activations (`appActivated`), whose focused window may not
/// have changed. Input comes from `InputTap`. Needs Accessibility access.
///
/// The follower runs on a thread of its own. Accessibility calls wait for the
/// app they ask; an app that hangs then delays only the pointer, not the menu
/// bar, the hotkeys or the swipes on the main thread, so the calls keep
/// macOS's own limit. The methods without `onThread` are called on the main
/// thread and pass their work to the follower's thread in order; everything
/// else runs on that thread.
final class PointerFollower {
    // Main thread.
    private var workspaceObservers: [NSObjectProtocol] = []
    private(set) var isRunning = false
    private var thread: FollowerThread?
    private lazy var tap = InputTap { [weak self] in
        self?.thread?.perform { self?.takeInput() }
    }

    // The follower's thread.
    private var rule = PointerFollowRule()
    private var observers: [pid_t: AXObserver] = [:]
    /// Reports when Mission Control or App Exposé closes.
    private var dockObserver: AXObserver?
    /// The running app whose Dock item the last mouse-down hit; handled at
    /// the mouse-up, when the Dock acts.
    private var dockItemChoice: pid_t?
    /// The modifier keys held at the last key event.
    private var modifiers: CGEventFlags = []
    /// The frontmost app, as the activations report it.
    private var frontPID: pid_t?
    /// The current Spaces as of the last `activeSpaceDidChange`.
    private var announcedSpaces: Set<UInt64> = []
    private var active = false

    /// WindowServer's current Space of every display; called on the
    /// follower's thread.
    private let currentSpaces: () -> Set<UInt64>

    init(currentSpaces: @escaping () -> Set<UInt64>) {
        self.currentSpaces = currentSpaces
    }

    // MARK: Main thread

    /// Starts when Accessibility access is granted; returns whether it runs.
    @discardableResult
    func start() -> Bool {
        if isRunning { return true }
        guard AXIsProcessTrusted() else { return false }
        if thread == nil { thread = FollowerThread() }
        guard tap.start() else { return false }
        isRunning = true
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            else { return }
            let pid = app.processIdentifier
            self?.thread?.perform { self?.observe(pid) }
        })
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            else { return }
            let pid = app.processIdentifier
            self?.thread?.perform { self?.stopObserving(pid) }
        })
        let pids = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .map(\.processIdentifier)
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        thread?.perform { [self] in
            active = true
            frontPID = front
            announcedSpaces = currentSpaces()
            pids.forEach(observe)
            log.info("pointer follower started, observing \(self.observers.count) apps")
        }
        return true
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        tap.stop()
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        workspaceObservers.removeAll()
        thread?.perform { [self] in
            active = false
            for pid in Array(observers.keys) { stopObserving(pid) }
            if let dockObserver {
                CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(dockObserver), .defaultMode)
            }
            dockObserver = nil
            dockItemChoice = nil
            modifiers = []
            rule = PointerFollowRule()
        }
    }

    /// An app was activated; its focused window may not have changed.
    /// `afterClose`: the active app quit or was hidden. `spaces`:
    /// WindowServer's current Spaces at the activation. The follower's thread
    /// handles the activation later, when SpaceJumper's own switch for ⌘Tab
    /// may have begun; the activation is judged by the Spaces it came with.
    func appActivated(_ app: NSRunningApplication, afterClose: Bool = false, spaces: Set<UInt64>) {
        guard isRunning else { return }
        let pid = app.processIdentifier
        thread?.perform { [self] in appActivatedOnThread(pid, afterClose: afterClose, spaces: spaces) }
    }

    /// `activeSpaceDidChange` was posted; `current` is WindowServer's current
    /// Space of every display.
    func spaceChanged(to current: Set<UInt64>) {
        guard isRunning else { return }
        thread?.perform { [self] in
            takeInput()
            announcedSpaces = current
            rule.recordSpaceChange(dock: Self.dockPID())
        }
    }

    /// The periodic check took WindowServer's current Spaces without an
    /// announcement (see `SpaceChangeTracker.resynchronize`).
    func spacesResynchronized(_ current: Set<UInt64>) {
        guard isRunning else { return }
        thread?.perform { [self] in announcedSpaces = current }
    }

    /// An app shortcut chose `pid`; the pointer follows it through the Space
    /// change.
    func appShortcutChose(_ pid: pid_t) {
        guard isRunning else { return }
        thread?.perform { [self] in
            takeInput()
            rule.record(.appChosen(pid: pid))
        }
    }

    // MARK: The follower's thread

    private func appActivatedOnThread(_ pid: pid_t, afterClose: Bool, spaces: Set<UInt64>) {
        guard active else { return }
        takeInput()
        frontPID = pid
        // An observer that failed while the app was launching gets another try.
        observe(pid)
        if afterClose {
            rule.record(.appClosed)
        } else if spaces == announcedSpaces {
            rule.recordActivation(of: pid)
        }
        followFocusedWindow(of: pid, spaces: spaces)
    }

    /// Records the input the tap has stored, in order. Every handler calls
    /// it first: an event of the main thread or a focus notification can
    /// arrive before the tap's own call.
    private func takeInput() {
        guard active else { return }
        for event in tap.takePending() {
            switch event {
            case .mouseDown(let point): recordClick(at: point)
            case .leftMouseUp: mouseUp()
            case .key(let isKeyDown, let new):
                // Modifier keys count when they go down: ⌘Tab shows up as ⌘
                // going down. Releasing ⌃ after ⌃→ comes after the Space
                // change and must not count as a new input.
                let pressed = isKeyDown || !modifiers.isSuperset(of: new)
                if !isKeyDown { modifiers = new }
                if pressed { rule.record(.key) }
            }
        }
    }

    /// Moves the pointer to the focused window of `pid`. Without one (a
    /// launch), its focus change follows. `spaces`: see `follow`.
    private func followFocusedWindow(of pid: pid_t, spaces: Set<UInt64>? = nil) {
        let element = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID()
        else { return }
        follow(window as! AXUIElement, of: pid, spaces: spaces)
    }

    /// A click on the Dock item of the frontmost app changes no focus, so no
    /// event follows; the pointer follows here. Another app's item activates
    /// it, and its focus change moves the pointer.
    private func mouseUp() {
        guard let chosen = dockItemChoice else { return }
        dockItemChoice = nil
        guard chosen == frontPID else { return }
        log.info("pointer: Dock item of the frontmost app")
        followFocusedWindow(of: chosen)
    }

    /// Mission Control or App Exposé closed. After a click in it, the chosen
    /// window has the focus: when it already had it, no focus change follows.
    fileprivate func exposeClosed() {
        guard active else { return }
        takeInput()
        guard rule.lastInputWasClick(on: Self.dockPID()), let front = frontPID else { return }
        log.info("pointer: Mission Control closed after a click")
        followFocusedWindow(of: front)
    }

    fileprivate func focusedWindowChanged(_ window: AXUIElement) {
        guard active else { return }
        takeInput()
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success, pid == frontPID else { return }
        follow(window, of: pid)
    }

    private func recordClick(at point: CGPoint) {
        dockItemChoice = nil
        // Accessibility does not see Mission Control's thumbnails: its hit
        // test returns the window behind them. While Mission Control or App
        // Exposé is open, every click is a click on the Dock.
        if let dock = Self.dockPID(), let group = Self.exposeGroup(dock) {
            log.debug("pointer rule: click in Mission Control")
            rule.record(.click(pid: dock))
            watchExposeClose(group, dock: dock)
            return
        }
        let (pid, dockItemURL) = Self.clickedApp(at: point)
        if let dockItemURL {
            dockItemChoice = NSWorkspace.shared.runningApplications
                .first { $0.bundleURL?.standardizedFileURL == dockItemURL.standardizedFileURL }?.processIdentifier
        }
        let name = pid.flatMap { NSRunningApplication(processIdentifier: $0)?.localizedName } ?? "nothing"
        log.debug("pointer rule: click on \(name, privacy: .public)")
        rule.record(.click(pid: pid))
    }

    /// `spaces`: WindowServer's current Spaces when the focus changed; nil
    /// for now.
    private func follow(_ window: AXUIElement, of pid: pid_t, spaces: Set<UInt64>? = nil) {
        let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "pid \(pid)"
        // An activation or focus change can arrive before the announcement
        // of its Space change.
        if (spaces ?? currentSpaces()) != announcedSpaces { rule.recordSpaceChange(dock: Self.dockPID()) }
        guard rule.follows(focusIn: pid) else {
            let reason = switch rule.lastInput {
            case .appClosed: "the active app quit or was hidden"
            case .spaceChanged: "the Space changed"
            case .appChosen: "another app was chosen"
            default: "a click on it"
            }
            log.info("pointer stays: \(name, privacy: .public) got the focus after \(reason, privacy: .public)")
            return
        }
        guard let frame = Self.frame(of: window) else { return }
        let target = CGPoint(x: frame.midX, y: frame.midY)
        if let pointer = CGEvent(source: nil)?.location, pointer == target { return }
        log.info("pointer to \(name, privacy: .public) at \(Int(target.x)), \(Int(target.y))")
        CGWarpMouseCursorPosition(target)
        // Without this, mouse movement is ignored for a moment after the warp.
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    private func observe(_ pid: pid_t) {
        guard active, observers[pid] == nil, pid != getpid() else { return }
        var created: AXObserver?
        guard AXObserverCreate(pid, focusCallback, &created) == .success, let observer = created else { return }
        let element = AXUIElementCreateApplication(pid)
        let result = AXObserverAddNotification(observer, element, kAXFocusedWindowChangedNotification as CFString,
                                               Unmanaged.passUnretained(self).toOpaque())
        guard result == .success else {
            log.debug("pointer follower: pid \(pid) not observed (error \(result.rawValue))")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
        observers[pid] = observer
    }

    private func stopObserving(_ pid: pid_t) {
        guard let observer = observers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    /// Asks for `kAXUIElementDestroyedNotification` of the Mission Control
    /// group, which arrives when it closes.
    private func watchExposeClose(_ group: AXUIElement, dock: pid_t) {
        if dockObserver == nil {
            var created: AXObserver?
            guard AXObserverCreate(dock, exposeCallback, &created) == .success, let observer = created else { return }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
            dockObserver = observer
        }
        guard let dockObserver else { return }
        let result = AXObserverAddNotification(dockObserver, group, kAXUIElementDestroyedNotification as CFString,
                                               Unmanaged.passUnretained(self).toOpaque())
        if result != .success, result != .notificationAlreadyRegistered {
            log.info("pointer: Mission Control not observed (error \(result.rawValue))")
        }
    }

    /// The window's frame in global display coordinates (y down).
    private static func frame(of window: AXUIElement) -> CGRect? {
        var position: CFTypeRef?
        var size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent),
              extent.width > 0, extent.height > 0 else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    /// The app that received a click at `point`: the owner of the
    /// Accessibility element there, which hit-tests as the click does. The
    /// window list cannot tell which windows let clicks through: LanguageTool
    /// keeps a window of screen size in layer 3, alpha 1, in front of normal
    /// windows, and every click counted as a click on it (2026-12-04). The
    /// window list remains for apps that do not answer.
    /// Also the app's URL when the element is an app's Dock item.
    private static func clickedApp(at point: CGPoint) -> (pid: Int32?, dockItemURL: URL?) {
        var element: AXUIElement?
        var pid: pid_t = 0
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y),
                                               &element) == .success,
              let element, AXUIElementGetPid(element, &pid) == .success
        else { return (owner(at: point), nil) }
        var subrole: CFTypeRef?
        var url: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole) == .success,
              subrole as? String == "AXApplicationDockItem",
              AXUIElementCopyAttributeValue(element, kAXURLAttribute as CFString, &url) == .success
        else { return (pid, nil) }
        return (pid, url as? URL)
    }

    /// The Dock's group for Mission Control (`mc`) or App Exposé
    /// (`appexpose`) while one is open (see `DockExposeView`).
    private static func exposeGroup(_ dock: pid_t) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(dock), kAXChildrenAttribute as CFString,
                                            &value) == .success,
              let children = value as? [AXUIElement] else { return nil }
        return children.first { child in
            var identifier: CFTypeRef?
            guard AXUIElementCopyAttributeValue(child, kAXIdentifierAttribute as CFString, &identifier) == .success
            else { return false }
            return DockExposeView(topLevelIdentifiers: [identifier as? String ?? ""]) != .none
        }
    }

    /// The process whose window is frontmost at `point` (see
    /// `ScreenWindow.owner`). Desktop elements count: a click on the desktop
    /// lands on Finder's desktop window.
    private static func owner(at point: CGPoint) -> Int32? {
        let info = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = info.compactMap { window -> ScreenWindow? in
            guard let pid = window[kCGWindowOwnerPID as String] as? Int32,
                  let layer = window[kCGWindowLayer as String] as? Int,
                  let bounds = (window[kCGWindowBounds as String] as? NSDictionary)
                      .flatMap({ CGRect(dictionaryRepresentation: $0 as CFDictionary) })
            else { return nil }
            return ScreenWindow(pid: pid, layer: layer, frame: bounds,
                                alpha: (window[kCGWindowAlpha as String] as? Double) ?? 1)
        }
        return ScreenWindow.owner(at: point, in: windows)
    }

    private static func dockPID() -> Int32? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
    }
}

/// A thread with a run loop, for the follower's work and its observers.
/// `perform` runs blocks in the order they were passed.
private final class FollowerThread {
    private let runLoop: CFRunLoop

    init() {
        var runLoop: CFRunLoop?
        let started = DispatchSemaphore(value: 0)
        let thread = Thread {
            runLoop = CFRunLoopGetCurrent()
            // A run loop without a source returns at once.
            RunLoop.current.add(NSMachPort(), forMode: .default)
            started.signal()
            while true { CFRunLoopRun() }
        }
        thread.name = "SpaceJumper pointer follower"
        thread.qualityOfService = .userInteractive
        thread.start()
        started.wait()
        self.runLoop = runLoop!
    }

    func perform(_ block: @escaping () -> Void) {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue, block)
        CFRunLoopWakeUp(runLoop)
    }
}

/// The observers' callback; `refcon` is the `PointerFollower`. Runs on the
/// follower's thread, where the observers' sources are.
private let focusCallback: AXObserverCallback = { _, element, _, refcon in
    guard let refcon else { return }
    Unmanaged<PointerFollower>.fromOpaque(refcon).takeUnretainedValue().focusedWindowChanged(element)
}

/// The Dock observer's callback for the closing of Mission Control.
private let exposeCallback: AXObserverCallback = { _, _, _, refcon in
    guard let refcon else { return }
    Unmanaged<PointerFollower>.fromOpaque(refcon).takeUnretainedValue().exposeClosed()
}
