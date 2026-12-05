import AppKit
import Carbon.HIToolbox
import SpaceJumperCore
import SwiftUI

/// A field that records a key combination, as the shortcut fields of System
/// Settings do: click it, press the keys. It shows the modifiers while they
/// are held, records at the first other key, and Esc cancels. A key without
/// ⌘, ⌃ or ⌥ (other than an F-key) is not recorded.
struct ShortcutField: NSViewRepresentable {
    /// nil shows "Click to record".
    let keys: KeyCombination?
    let onBegin: () -> Void
    let onEnd: () -> Void
    let onRecord: (KeyCombination) -> Void

    func makeNSView(context: Context) -> ShortcutRecorderView {
        let view = ShortcutRecorderView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: ShortcutRecorderView, context: Context) {
        view.keys = keys
        view.onBegin = onBegin
        view.onEnd = onEnd
        view.onRecord = onRecord
    }
}

/// A field that records modifier keys alone, for the Space shortcuts: click
/// it, hold the modifiers, let go. It records every modifier held at once
/// since the first one went down; Esc cancels. Modifiers without ⌃, ⌥ or ⌘
/// are not recorded. `onRecord` returns why it refuses a set, or nil; the
/// caller shows the reason.
struct ModifierField: NSViewRepresentable {
    let modifiers: Int
    let onRecord: (Int) -> String?

    func makeNSView(context: Context) -> ShortcutRecorderView {
        let view = ShortcutRecorderView()
        view.recordsModifiersOnly = true
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: ShortcutRecorderView, context: Context) {
        view.modifiers = modifiers
        view.onRecordModifiers = onRecord
    }
}

final class ShortcutRecorderView: NSView {
    var keys: KeyCombination? { didSet { if keys != oldValue { needsDisplay = true } } }
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}
    var onRecord: (KeyCombination) -> Void = { _ in }

    /// Records modifier keys alone (`ModifierField`).
    var recordsModifiersOnly = false
    var modifiers = 0 { didSet { if modifiers != oldValue { needsDisplay = true } } }
    var onRecordModifiers: (Int) -> String? = { _ in nil }
    /// Every modifier held since the first went down, while recording modifiers.
    private var peak = 0

    private var isRecording = false { didSet { needsDisplay = true } }
    /// The modifiers held while recording, Carbon's.
    private var held = 0 { didSet { needsDisplay = true } }
    /// Shown after a key without ⌘, ⌃ or ⌥.
    private var hint: String? { didSet { needsDisplay = true } }

    override var acceptsFirstResponder: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 130, height: 22) }

    override func mouseDown(with event: NSEvent) {
        guard !isRecording else { return }
        window?.makeFirstResponder(self)
        begin()
    }

    private func begin() {
        held = 0
        peak = 0
        hint = nil
        isRecording = true
        onBegin()
    }

    private func end() {
        guard isRecording else { return }
        isRecording = false
        hint = nil
        onEnd()
    }

    override func resignFirstResponder() -> Bool {
        end()
        return true
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { end() }
        super.viewWillMove(toWindow: newWindow)
    }

    // ⌘ combinations arrive here before the menu; the others at keyDown.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecording, event.type == .keyDown, window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }
        handle(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            // Space or Return starts recording, as a click does.
            if event.keyCode == UInt16(kVK_Space) || event.keyCode == UInt16(kVK_Return) { begin() } else { super.keyDown(with: event) }
            return
        }
        handle(event)
    }

    override func flagsChanged(with event: NSEvent) {
        guard isRecording else { return super.flagsChanged(with: event) }
        held = Self.carbonModifiers(event.modifierFlags)
        guard recordsModifiersOnly else { return }
        if held != 0 {
            if peak == 0 { hint = nil }
            peak |= held
            return
        }
        // All modifiers released: record what was held.
        let recorded = peak
        peak = 0
        guard recorded != 0 else { return }
        if recorded & (controlKey | optionKey | cmdKey) == 0 {
            hint = "Add ⌃, ⌥ or ⌘"
            NSSound.beep()
        } else if onRecordModifiers(recorded) != nil {
            // The reason is shown below the field; it is too long for it.
            hint = "Not recorded"
            NSSound.beep()
        } else {
            window?.makeFirstResponder(nil)
        }
    }

    private func handle(_ event: NSEvent) {
        guard !event.isARepeat else { return }
        let keyCode = Int(event.keyCode)
        let modifiers = Self.carbonModifiers(event.modifierFlags)
        if keyCode == kVK_Escape && modifiers == 0 {
            window?.makeFirstResponder(nil)
            return
        }
        if recordsModifiersOnly {
            hint = "Modifier keys only"
            peak = 0
            NSSound.beep()
            return
        }
        let recorded = KeyCombination.make(keyCode: keyCode, modifiers: modifiers,
                                           typed: KeyboardLayout.character(forKeyCode: keyCode))
        if recorded.problem == .needsModifier {
            hint = "Add ⌘, ⌃ or ⌥"
            NSSound.beep()
            return
        }
        // Recording ends first: it switches the other apps' hotkeys back on,
        // which the check against them needs.
        window?.makeFirstResponder(nil)
        onRecord(recorded)
    }

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> Int {
        (flags.contains(.control) ? controlKey : 0) | (flags.contains(.option) ? optionKey : 0)
            | (flags.contains(.shift) ? shiftKey : 0) | (flags.contains(.command) ? cmdKey : 0)
    }

    override func draw(_ dirtyRect: NSRect) {
        let frame = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: frame, xRadius: 5, yRadius: 5)
        NSColor.controlBackgroundColor.setFill()
        path.fill()
        (isRecording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        path.lineWidth = isRecording ? 2 : 1
        path.stroke()

        let text: String
        let color: NSColor
        if isRecording {
            let prompt = recordsModifiersOnly ? "Hold modifier keys" : "Type shortcut"
            text = hint ?? (held != 0 ? KeyCombination.symbols(held) : prompt)
            color = held != 0 && hint == nil ? .labelColor : .secondaryLabelColor
        } else if recordsModifiersOnly {
            text = KeyCombination.symbols(modifiers)
            color = .labelColor
        } else {
            text = keys?.name ?? "Click to record"
            color = keys == nil ? .secondaryLabelColor : .labelColor
        }
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
                                                         .foregroundColor: color]
        let size = text.size(withAttributes: attributes)
        text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2),
                  withAttributes: attributes)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
