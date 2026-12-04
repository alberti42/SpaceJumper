import AppKit
import ApplicationServices
import SpaceJumperCore

/// "Move the pointer to the app you switch to": when a window of the
/// frontmost app gets the keyboard focus, the pointer moves to its centre,
/// unless `PointerFollowRule` says the user's last input was a click on that
/// app. Focus changes come from an Accessibility observer per app
/// (`kAXFocusedWindowChangedNotification`) and from app activations
/// (`appActivated`), whose focused window may not have changed. Needs
/// Accessibility access, for the observers and the key monitor.
@MainActor
final class PointerFollower {
    private var rule = PointerFollowRule()
    private var observers: [pid_t: AXObserver] = [:]
    /// Reports when Mission Control or App Exposé closes.
    private var dockObserver: AXObserver?
    /// The running app whose Dock item the last mouse-down hit; handled at
    /// the mouse-up, when the Dock acts.
    private var dockItemChoice: pid_t?
    private var monitors: [Any] = []
    /// The modifier keys held at the last key event.
    private var modifiers: NSEvent.ModifierFlags = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private(set) var isRunning = false

    /// Starts when Accessibility access is granted; returns whether it runs.
    @discardableResult
    func start() -> Bool {
        if isRunning { return true }
        guard AXIsProcessTrusted() else { return false }
        isRunning = true
        monitors.append(NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            let point = event.cgEvent?.location ?? .zero
            MainActor.assumeIsolated { self?.recordClick(at: point, source: "monitor") }
        } as Any)
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseUp() }
        } as Any)
        // Modifier keys count when they go down: ⌘Tab shows up as ⌘ going
        // down. Releasing ⌃ after ⌃→ comes after the Space change and must
        // not count as a new input.
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let isKeyDown = event.type == .keyDown
            MainActor.assumeIsolated { self?.keyEvent(isKeyDown: isKeyDown, modifiers: flags) }
        } as Any)
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { if let app { self?.observe(app.processIdentifier) } }
        })
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { if let app { self?.stopObserving(app.processIdentifier) } }
        })
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            observe(app.processIdentifier)
        }
        log.info("pointer follower started, observing \(self.observers.count) apps")
        return true
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        workspaceObservers.removeAll()
        for pid in Array(observers.keys) { stopObserving(pid) }
        if let dockObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(dockObserver), .defaultMode)
        }
        dockObserver = nil
        dockItemChoice = nil
        modifiers = []
        rule = PointerFollowRule()
    }

    /// A key went down, or a modifier key went down or up.
    private func keyEvent(isKeyDown: Bool, modifiers new: NSEvent.ModifierFlags) {
        let pressed = isKeyDown || !new.isSubset(of: modifiers)
        modifiers = new
        if pressed { rule.record(.key) }
    }

    /// Whether WindowServer reports other current Spaces than the last
    /// `activeSpaceDidChange`: an activation or focus change can arrive
    /// before the announcement. Set by `AppModel`.
    var spaceIsChanging: () -> Bool = { false }

    /// `activeSpaceDidChange` was posted.
    func spaceChanged() {
        guard isRunning else { return }
        rule.recordSpaceChange(dock: Self.dockPID())
    }

    /// An app shortcut chose `pid`; the pointer follows it through the Space
    /// change.
    func appShortcutChose(_ pid: pid_t) {
        guard isRunning else { return }
        rule.record(.appShortcut(pid: pid))
    }

    /// An app was activated; its focused window may not have changed.
    /// `afterClose`: the active app quit or was hidden.
    func appActivated(_ app: NSRunningApplication, afterClose: Bool = false) {
        guard isRunning else { return }
        let pid = app.processIdentifier
        // An observer that failed while the app was launching gets another try.
        observe(pid)
        if afterClose { rule.record(.appClosed) }
        followFocusedWindow(of: pid)
    }

    /// Moves the pointer to the focused window of `pid`. Without one (a
    /// launch), its focus change follows.
    private func followFocusedWindow(of pid: pid_t) {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.2)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID()
        else { return }
        follow(window as! AXUIElement, of: pid)
    }

    /// A click on the Dock item of the frontmost app changes no focus, so no
    /// event follows; the pointer follows here. Another app's item activates
    /// it, and its focus change moves the pointer.
    private func mouseUp() {
        guard let chosen = dockItemChoice else { return }
        dockItemChoice = nil
        guard chosen == NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        log.info("pointer: Dock item of the frontmost app")
        followFocusedWindow(of: chosen)
    }

    /// Mission Control or App Exposé closed. After a click in it, the chosen
    /// window has the focus: when it already had it, no focus change follows.
    fileprivate func exposeClosed() {
        guard rule.lastInputWasClick(on: Self.dockPID()),
              let front = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        log.info("pointer: Mission Control closed after a click")
        followFocusedWindow(of: front)
    }

    fileprivate func focusedWindowChanged(_ window: AXUIElement) {
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success,
              pid == NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        follow(window, of: pid)
    }

    private func recordClick(at point: CGPoint, source: String) {
        dockItemChoice = nil
        // Accessibility does not see Mission Control's thumbnails: its hit
        // test returns the window behind them. While Mission Control or App
        // Exposé is open, every click is a click on the Dock.
        if let dock = Self.dockPID(), let group = Self.exposeGroup(dock) {
            log.debug("pointer rule: click in Mission Control (\(source, privacy: .public))")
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
        log.debug("pointer rule: click on \(name, privacy: .public) (\(source, privacy: .public))")
        rule.record(.click(pid: pid))
    }

    private func follow(_ window: AXUIElement, of pid: pid_t) {
        let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "pid \(pid)"
        // The focus change of a click can arrive before the mouse monitor
        // reports the click. A button that is down means a click is in
        // progress, and it caused the focus change.
        if NSEvent.pressedMouseButtons != 0, let point = CGEvent(source: nil)?.location {
            recordClick(at: point, source: "button down")
        }
        if spaceIsChanging() { rule.recordSpaceChange(dock: Self.dockPID()) }
        guard rule.follows(focusIn: pid) else {
            let reason = switch rule.lastInput {
            case .appClosed: "the active app quit or was hidden"
            case .spaceChanged: "the Space changed"
            case .appShortcut: "an app shortcut chose another app"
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
        guard isRunning, observers[pid] == nil, pid != getpid() else { return }
        var created: AXObserver?
        guard AXObserverCreate(pid, focusCallback, &created) == .success, let observer = created else { return }
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.2)
        let result = AXObserverAddNotification(observer, element, kAXFocusedWindowChangedNotification as CFString,
                                               Unmanaged.passUnretained(self).toOpaque())
        guard result == .success else {
            log.debug("pointer follower: pid \(pid) not observed (error \(result.rawValue))")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        observers[pid] = observer
    }

    private func stopObserving(_ pid: pid_t) {
        guard let observer = observers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    /// The window's frame in global display coordinates (y down).
    private static func frame(of window: AXUIElement) -> CGRect? {
        AXUIElementSetMessagingTimeout(window, 0.2)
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
        guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &element) == .success,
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
        let app = AXUIElementCreateApplication(dock)
        AXUIElementSetMessagingTimeout(app, 0.05)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &value) == .success,
              let children = value as? [AXUIElement] else { return nil }
        return children.first { child in
            var identifier: CFTypeRef?
            guard AXUIElementCopyAttributeValue(child, kAXIdentifierAttribute as CFString, &identifier) == .success
            else { return false }
            return DockExposeView(topLevelIdentifiers: [identifier as? String ?? ""]) != .none
        }
    }

    /// Asks for `kAXUIElementDestroyedNotification` of the Mission Control
    /// group, which arrives when it closes.
    private func watchExposeClose(_ group: AXUIElement, dock: pid_t) {
        if dockObserver == nil {
            var created: AXObserver?
            guard AXObserverCreate(dock, exposeCallback, &created) == .success, let observer = created else { return }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
            dockObserver = observer
        }
        guard let dockObserver else { return }
        let result = AXObserverAddNotification(dockObserver, group, kAXUIElementDestroyedNotification as CFString,
                                               Unmanaged.passUnretained(self).toOpaque())
        if result != .success, result != .notificationAlreadyRegistered {
            log.info("pointer: Mission Control not observed (error \(result.rawValue))")
        }
    }

    /// The system-wide element. Its messaging timeout is the default of every
    /// element in this process (6 s before): a click must not wait longer.
    private static let systemWide: AXUIElement = {
        let element = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(element, 0.2)
        return element
    }()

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

/// The observers' callback; `refcon` is the `PointerFollower`. Runs on the
/// main run loop, where the observers' sources are.
private let focusCallback: AXObserverCallback = { _, element, _, refcon in
    guard let refcon else { return }
    let follower = Unmanaged<PointerFollower>.fromOpaque(refcon).takeUnretainedValue()
    MainActor.assumeIsolated { follower.focusedWindowChanged(element) }
}

/// The Dock observer's callback for the closing of Mission Control.
private let exposeCallback: AXObserverCallback = { _, _, _, refcon in
    guard let refcon else { return }
    let follower = Unmanaged<PointerFollower>.fromOpaque(refcon).takeUnretainedValue()
    MainActor.assumeIsolated { follower.exposeClosed() }
}
