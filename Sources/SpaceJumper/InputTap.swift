import AppKit
import CoreGraphics
import SpaceJumperCore

/// Records the user's input for `PointerFollower` before the apps receive
/// it: mouse-downs (with their position), left mouse-ups and key events. The
/// tap is active (not listen-only), so WindowServer passes an event on only
/// after the callback returns: a click is always recorded before the focus
/// change it causes, and ⌘ before the activation of ⌘Tab. The callback only
/// appends the event to a list; the follower takes the list on its own
/// thread. The tap runs on a thread of its own, so a busy follower does not
/// hold input. Of a key event it keeps only whether a key or modifier went
/// down. Needs Accessibility.
final class InputTap {
    enum Event {
        case mouseDown(CGPoint)
        case leftMouseUp
        /// A key went down (`isKeyDown`) or the modifier keys changed.
        case key(isKeyDown: Bool, modifiers: CGEventFlags)
    }

    /// The modifier keys `Event.key` reports.
    static let modifierMask: CGEventFlags = [.maskAlphaShift, .maskShift, .maskControl, .maskAlternate,
                                             .maskCommand, .maskSecondaryFn]

    private let lock = NSLock()
    private var pending: [Event] = []
    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    private let onInput: () -> Void

    /// `onInput` runs on the tap's thread after each event and must return
    /// at once.
    init(onInput: @escaping () -> Void) {
        self.onInput = onInput
    }

    /// The events recorded since the last call, oldest first.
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
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFMachPortInvalidate(tap)
        if let runLoop { CFRunLoopStop(runLoop) }
    }

    /// On the tap's thread: stores the event and returns at once.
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
        case .keyDown: recorded = .key(isKeyDown: true, modifiers: [])
        case .flagsChanged: recorded = .key(isKeyDown: false, modifiers: event.flags.intersection(Self.modifierMask))
        default: return
        }
        lock.lock()
        pending.append(recorded)
        lock.unlock()
        onInput()
    }
}
