import AppKit
import SwiftUI

/// A one line text field that has the keyboard from the moment it is in the window. Asking SwiftUI
/// for focus cannot promise that: asked before the field is in the window, which differs per macOS,
/// it gives the keyboard to another text field instead, and what is typed lands there.
struct KeyboardField: NSViewRepresentable {
    enum Ending {
        case submitted, cancelled, left
    }

    let prompt: String
    @Binding var text: String
    let font: NSFont
    /// The up (-1) and down (1) arrows.
    var moved: (Int) -> Void = { _ in }
    /// Return, Escape, or the keyboard going elsewhere.
    let ended: (Ending) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        field.font = font
        field.stringValue = text
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.shown = self
        if field.stringValue != text { field.stringValue = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: Field, context: Context) -> CGSize? {
        let natural = field.cell?.cellSize ?? .zero
        return CGSize(width: proposal.width ?? natural.width, height: natural.height)
    }

    final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            let kept = (window.firstResponder as? KeyKeeper)?.handOver() ?? []
            window.makeFirstResponder(self)
            // Back to the front of the queue, so they come before anything typed since.
            for event in kept.reversed() { NSApp.postEvent(event, atStart: true) }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var shown: KeyboardField
        /// Escape took back what was typed, so the field going away after it has nothing to hand on.
        private var cancelled = false

        init(_ shown: KeyboardField) { self.shown = shown }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            cancelled = false
            shown.text = field.stringValue
        }

        func controlTextDidEndEditing(_: Notification) {
            if !cancelled { shown.ended(.left) }
        }

        func control(_: NSControl, textView _: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline): shown.ended(.submitted)
            case #selector(NSResponder.cancelOperation):
                cancelled = true
                shown.ended(.cancelled)
            case #selector(NSResponder.moveUp): shown.moved(-1)
            case #selector(NSResponder.moveDown): shown.moved(1)
            default: return false
            }
            return true
        }
    }
}

extension NSFont {
    static func preferredFont(_ style: TextStyle, weight: Weight) -> NSFont {
        .systemFont(ofSize: preferredFont(forTextStyle: style).pointSize, weight: weight)
    }
}

/// Has the keyboard between asking for a `KeyboardField` and the field being there. Taking it ends
/// the typing in any other field, and what is typed meanwhile is kept for the new one.
final class KeyKeeper: NSView {
    private var kept: [NSEvent] = []
    private var keeping = false

    override var acceptsFirstResponder: Bool { keeping }

    func keep() {
        keeping = true
        window?.makeFirstResponder(self)
    }

    /// Stops keeping when no field came to take over.
    func letGo() {
        if window?.firstResponder === self { window?.makeFirstResponder(nil) }
    }

    func handOver() -> [NSEvent] {
        defer { kept = [] }
        return kept
    }

    override func resignFirstResponder() -> Bool {
        keeping = false
        kept = []
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) { kept.append(event) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return false }
        kept.append(event)
        return true
    }
}
