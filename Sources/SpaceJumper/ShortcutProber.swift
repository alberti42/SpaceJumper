import AppKit
import CoreGraphics
import SpaceJumperCore

/// Checks whether another app takes a key combination: posts the key press
/// and watches for it at the annotated session tap, which comes after the
/// hotkeys of all apps (`RegisterEventHotKey`) and the event taps before it,
/// and before the frontmost app. A press that arrives there was taken by
/// nobody; the tap swallows it, so the frontmost app does not receive it
/// either. A press that does not arrive within `wait` was taken by another
/// app, which then acts on it.
///
/// Findings (macOS 27.2, test app HotKeyProbe, 2026-12-05): two processes
/// that register the same hotkey both receive the press, so a hotkey's own
/// handler cannot tell a clash; the hotkeys are matched after the session tap
/// and before the annotated session tap; a free press reached the annotated
/// tap 69 ms after it was posted. Posting needs Accessibility; without it
/// macOS drops the event without an error.
@MainActor
final class ShortcutProber {
    /// In `eventSourceUserData` of the posted events, so that SpaceJumper's
    /// other taps let them pass.
    nonisolated static let marker: Int64 = 0x5350_4A50 // "SPJP"
    static let wait: TimeInterval = 0.3

    private struct Request {
        let keyCode: Int
        let flags: UInt64
        let completion: (Bool?) -> Void
    }

    private var queue: [Request] = []
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// Set by the tap's callback, on the main thread.
    fileprivate var arrived = false

    var isProbing: Bool { tap != nil || !queue.isEmpty }

    /// Calls `completion` with true when the press got past every other app,
    /// false when one took it, nil when SpaceJumper could not check (no
    /// Accessibility access, or the tap could not be created). The caller
    /// unregisters its own hotkey for the combination first.
    func probe(keyCode: Int, flags: UInt64, completion: @escaping (Bool?) -> Void) {
        queue.append(Request(keyCode: keyCode, flags: flags, completion: completion))
        if tap == nil { next() }
    }

    private func next() {
        guard !queue.isEmpty else { return }
        let request = queue.removeFirst()
        guard AXIsProcessTrusted(), startTap() else {
            request.completion(nil)
            next()
            return
        }
        arrived = false
        post(request)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.wait) { [self] in
            stopTap()
            log.info("probe key \(request.keyCode) flags \(String(request.flags, radix: 16), privacy: .public): \(self.arrived ? "free" : "taken", privacy: .public)")
            request.completion(arrived)
            next()
        }
    }

    private func post(_ request: Request) {
        let source = CGEventSource(stateID: .privateState)
        source?.userData = Self.marker
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(request.keyCode), keyDown: down)
            else { continue }
            event.flags = CGEventFlags(rawValue: request.flags)
            event.setIntegerValueField(.eventSourceUserData, value: Self.marker)
            event.post(tap: .cghidEventTap)
        }
    }

    private func startTap() -> Bool {
        let mask: CGEventMask = (1 << CGEventMask(CGEventType.keyDown.rawValue)) | (1 << CGEventMask(CGEventType.keyUp.rawValue))
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard event.getIntegerValueField(.eventSourceUserData) == ShortcutProber.marker else {
                return Unmanaged.passUnretained(event)
            }
            if type == .keyDown, let refcon {
                let prober = Unmanaged<ShortcutProber>.fromOpaque(refcon).takeUnretainedValue()
                MainActor.assumeIsolated { prober.arrived = true }
            }
            return nil
        }
        guard let tap = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque())
        else {
            log.error("probe tap: CGEvent.tapCreate failed")
            return false
        }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        return true
    }

    private func stopTap() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }
}
