import AppKit
import CoreGraphics
import SpaceJumperCore

/// Takes the app shortcuts that another app uses, when the user chose to take
/// them (`AppShortcut.takesFromOtherApps`): an active event tap at the HID
/// level, before the session and before every app's hotkeys, swallows the key
/// presses of those combinations and calls `onPress` on the main thread. The
/// other app never receives them (tested with HotKeyProbe, macOS 27.2,
/// 2026-12-05). Every key press passes through the callback, so it runs on a
/// thread of its own and returns at once, as `InputTap` does. Needs
/// Accessibility.
final class ForceTap {
    private struct Combination: Hashable {
        let keyCode: Int64
        let flags: UInt64
    }

    /// ⌃ ⌥ ⇧ ⌘; arrow keys also carry fn and numeric pad, which are ignored.
    private static let modifierMask: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]

    private let lock = NSLock()
    private var bindings: [Combination: HotKeyBinding] = [:]
    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    /// Called on the main thread with the binding of a swallowed key press.
    var onPress: ((HotKeyBinding) -> Void)?

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return tap != nil
    }

    /// Sets the combinations to take; the tap runs while there are any and
    /// Accessibility access is granted. Returns false when it should run and
    /// does not.
    @discardableResult
    func update(_ newBindings: [HotKeyBinding]) -> Bool {
        var table: [Combination: HotKeyBinding] = [:]
        for binding in newBindings {
            table[Combination(keyCode: Int64(binding.keyCode),
                              flags: KeyCombination.eventFlags(binding.modifiers))] = binding
        }
        lock.lock()
        bindings = table
        lock.unlock()
        if table.isEmpty {
            stop()
            return true
        }
        return AXIsProcessTrusted() && start()
    }

    private func start() -> Bool {
        lock.lock()
        let running = tap != nil
        lock.unlock()
        guard !running else { return true }
        let mask: CGEventMask = (1 << CGEventMask(CGEventType.keyDown.rawValue)) | (1 << CGEventMask(CGEventType.keyUp.rawValue))
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let tap = Unmanaged<ForceTap>.fromOpaque(refcon).takeUnretainedValue()
            return tap.handle(type: type, event: event) ? nil : Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque())
        else {
            log.error("force tap: CGEvent.tapCreate failed")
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
        thread.name = "SpaceJumper force tap"
        thread.qualityOfService = .userInteractive
        lock.lock()
        self.tap = tap
        lock.unlock()
        thread.start()
        started.wait()
        CGEvent.tapEnable(tap: tap, enable: true)
        log.info("force tap started")
        return true
    }

    func stop() {
        lock.lock()
        let tap = self.tap
        let runLoop = self.runLoop
        self.tap = nil
        self.runLoop = nil
        lock.unlock()
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFMachPortInvalidate(tap)
        if let runLoop { CFRunLoopStop(runLoop) }
        log.info("force tap stopped")
    }

    /// On the tap's thread: true swallows the event.
    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            lock.lock()
            let tap = self.tap
            lock.unlock()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        case .keyDown, .keyUp:
            // The probe's own key presses must reach the hotkeys and its tap.
            guard event.getIntegerValueField(.eventSourceUserData) != ShortcutProber.marker else { return false }
            let combination = Combination(keyCode: event.getIntegerValueField(.keyboardEventKeycode),
                                          flags: event.flags.intersection(Self.modifierMask).rawValue)
            lock.lock()
            let binding = bindings[combination]
            lock.unlock()
            guard let binding else { return false }
            if type == .keyDown, event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                DispatchQueue.main.async { [weak self] in self?.onPress?(binding) }
            }
            return true
        default:
            return false
        }
    }
}
