import AppKit

/// A window that never disturbs the person at this Mac. It is never on screen, never
/// becomes the key window, ignores the real pointer, and makes no sound.
open class QuietWindow: NSWindow {
    /// Keys nothing handled. AppKit would beep for each, so they are kept here for a check instead.
    public private(set) var unhandledKeys: [String] = []

    public init(content: NSView) {
        super.init(contentRect: content.frame, styleMask: .borderless, backing: .buffered, defer: false)
        contentView = content
        appearance = content.appearance
        isReleasedWhenClosed = false
        hasShadow = false
        ignoresMouseEvents = true
    }

    override open var canBecomeKey: Bool { false }
    override open var canBecomeMain: Bool { false }

    /// Always far outside. SwiftUI reads this to decide what lies under the pointer, so whatever
    /// the person happens to point at through the windows above would light up.
    override open var mouseLocationOutsideOfEventStream: NSPoint { NSPoint(x: -10_000, y: -10_000) }

    override open func noResponder(for eventSelector: Selector) {
        if let event = NSApp.currentEvent, event.type == .keyDown {
            unhandledKeys.append("key code \(event.keyCode)")
        }
    }
}
