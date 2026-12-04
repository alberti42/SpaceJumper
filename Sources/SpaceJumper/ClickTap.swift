import AppKit
import CoreGraphics
import SpaceJumperCore

/// Records mouse-downs before the clicked app receives them, for
/// `PointerFollower`. The tap is active (not listen-only), so WindowServer
/// passes a click on only after the callback returns: a click is always
/// recorded before the focus change it causes. The callback only stores the
/// point; the hit-test runs on the main thread. The tap runs on its own
/// thread, so a busy main thread does not hold clicks. Needs Accessibility.
final class ClickTap {
    private let lock = NSLock()
    private var pending: [CGPoint] = []
    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    private let onClick: () -> Void

    /// `onClick` runs on the main queue after each mouse-down.
    init(onClick: @escaping () -> Void) {
        self.onClick = onClick
    }

    /// The clicks recorded since the last call, oldest first.
    func takePending() -> [CGPoint] {
        lock.lock()
        defer { lock.unlock() }
        let points = pending
        pending.removeAll()
        return points
    }

    func start() -> Bool {
        guard tap == nil else { return true }
        let types: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            if let refcon {
                Unmanaged<ClickTap>.fromOpaque(refcon).takeUnretainedValue().handle(type: type, event: event)
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque())
        else {
            log.error("click tap: CGEvent.tapCreate failed")
            return false
        }
        lock.lock()
        self.tap = tap
        lock.unlock()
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
        thread.name = "SpaceJumper click tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        started.wait()
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFMachPortInvalidate(tap)
        lock.lock()
        self.tap = nil
        let runLoop = self.runLoop
        self.runLoop = nil
        pending.removeAll()
        lock.unlock()
        if let runLoop { CFRunLoopStop(runLoop) }
    }

    /// On the tap's thread: stores the point and returns at once.
    private func handle(type: CGEventType, event: CGEvent) {
        // macOS switches a tap off when its callback is too slow, or on user input.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let tap = self.tap
            lock.unlock()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let point = event.location
        lock.lock()
        pending.append(point)
        lock.unlock()
        DispatchQueue.main.async(execute: onClick)
    }
}
