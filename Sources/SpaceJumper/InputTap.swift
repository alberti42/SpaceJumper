import AppKit
import CoreGraphics
import SpaceJumperCore

/// Watches the user's input before the apps receive it: mouse-downs (with
/// their position), left mouse-ups, key presses and modifier keys going
/// down. The tap is active (not listen-only), so WindowServer passes an event
/// on only after the callback returns: a click is always counted before the
/// focus change it causes, and ⌘ before the activation of ⌘Tab. The callback
/// only counts the event and, while a listener is set, appends it to a list;
/// it returns at once. The tap runs on a thread of its own, so a busy main
/// thread or pointer follower does not hold input. Of a key event it keeps
/// only that a key or modifier went down; releasing a modifier is not
/// input. Needs Accessibility.
///
/// Users: `AppModel` compares `inputCount` before and after a Space change
/// (⌘Tab switch); `PointerFollower` takes the events in order;
/// `SpaceSwitcher` reads `clicksAndKeys` for the previous-Space history.
final class InputTap {
    enum Event {
        case mouseDown(CGPoint)
        case leftMouseUp
        /// A key, or a modifier key, went down.
        case keyPress
    }

    /// The modifier keys whose going down counts as a key press.
    private static let modifierMask: CGEventFlags = [.maskAlphaShift, .maskShift, .maskControl, .maskAlternate,
                                                     .maskCommand, .maskSecondaryFn]

    private let lock = NSLock()
    private var pending: [Event] = []
    private var count: UInt64 = 0
    /// Clicks and key presses without modifiers going down or key repeats,
    /// less the presses of SpaceJumper's own hotkeys (`excuseKeyPress`).
    private var workCount: UInt64 = 0
    private var listener: (() -> Void)?
    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    /// The modifier keys held; only the tap's thread uses it.
    private var modifiers: CGEventFlags = []

    /// How many times a mouse button, a key or a modifier key went down
    /// since the tap started.
    var inputCount: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    /// How many times the user clicked or pressed a key (not a modifier, not
    /// a repeat) since the tap started, without SpaceJumper's own hotkeys:
    /// the input that makes a Space count as visited (`SpaceHistory`).
    var clicksAndKeys: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return workCount
    }

    /// Takes back the key press of a SpaceJumper hotkey that just fired: the
    /// tap counted it before the hotkey was matched.
    func excuseKeyPress() {
        lock.lock()
        if workCount > 0 { workCount -= 1 }
        lock.unlock()
    }

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return tap != nil
    }

    /// While a listener is set, the tap keeps the events for `takePending`
    /// and calls the listener on its thread after each one; it must return
    /// at once. Setting nil drops the kept events.
    func setListener(_ listener: (() -> Void)?) {
        lock.lock()
        self.listener = listener
        if listener == nil { pending.removeAll() }
        lock.unlock()
    }

    /// The events kept since the last call, oldest first.
    func takePending() -> [Event] {
        lock.lock()
        defer { lock.unlock() }
        let events = pending
        pending.removeAll()
        return events
    }

    func start() -> Bool {
        lock.lock()
        let running = tap != nil
        lock.unlock()
        guard !running else { return true }
        let types: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp,
                                    .keyDown, .flagsChanged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            if let refcon {
                Unmanaged<InputTap>.fromOpaque(refcon).takeUnretainedValue().handle(type: type, event: event)
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque())
        else {
            log.error("input tap: CGEvent.tapCreate failed")
            return false
        }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        let started = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            let runLoop = CFRunLoopGetCurrent()
            self?.lock.lock()
            self?.runLoop = runLoop
            self?.lock.unlock()
            CFRunLoopAddSource(runLoop, source, .commonModes)
            started.signal()
            CFRunLoopRun()
        }
        thread.name = "SpaceJumper input tap"
        thread.qualityOfService = .userInteractive
        lock.lock()
        self.tap = tap
        lock.unlock()
        thread.start()
        started.wait()
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        lock.lock()
        let tap = self.tap
        let runLoop = self.runLoop
        self.tap = nil
        self.runLoop = nil
        pending.removeAll()
        lock.unlock()
        modifiers = []
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFMachPortInvalidate(tap)
        if let runLoop { CFRunLoopStop(runLoop) }
    }

    /// On the tap's thread: counts and keeps the event, and returns at once.
    private func handle(type: CGEventType, event: CGEvent) {
        let recorded: Event
        switch type {
        // macOS switches a tap off when its callback is too slow, or on user input.
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            lock.lock()
            let tap = self.tap
            lock.unlock()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: recorded = .mouseDown(event.location)
        case .leftMouseUp: recorded = .leftMouseUp
        // The key presses `ShortcutProber` posts are not the user's.
        case .keyDown:
            guard event.getIntegerValueField(.eventSourceUserData) != ShortcutProber.marker else { return }
            recorded = .keyPress
        case .flagsChanged:
            // ⌘Tab shows up as ⌘ going down. Releasing ⌃ after ⌃→ comes after
            // the Space change and is no new input.
            let new = event.flags.intersection(Self.modifierMask)
            let pressed = !modifiers.isSuperset(of: new)
            modifiers = new
            guard pressed else { return }
            recorded = .keyPress
        default: return
        }
        let isWork = switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: true
        case .keyDown: event.getIntegerValueField(.keyboardEventAutorepeat) == 0
        default: false
        }
        lock.lock()
        if case .leftMouseUp = recorded {} else { count += 1 }
        if isWork { workCount += 1 }
        let listener = self.listener
        if listener != nil { pending.append(recorded) }
        lock.unlock()
        listener?()
    }
}
