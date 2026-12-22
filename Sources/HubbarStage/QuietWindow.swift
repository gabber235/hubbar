import AppKit

/// A quiet window for keys. It never is the real key window, so the person's keyboard stays with
/// their own app, yet it tells SwiftUI it is, so focus, text fields and keys behave as for a person.
open class KeyedWindow: QuietWindow {
    override open var isKeyWindow: Bool { true }
}

/// A window that never disturbs the person at this Mac. It is never on screen unless a play asks
/// for it, and then behind every other window; it never becomes the key window, ignores the real
/// pointer, and makes no sound.
open class QuietWindow: NSWindow {
    /// Keys nothing handled. AppKit would beep for each, so they are kept here for a check instead.
    public private(set) var unhandledKeys: [String] = []

    public init(content: NSView) {
        super.init(contentRect: content.frame, styleMask: .borderless, backing: .buffered, defer: false)
        contentView = content
        appearance = content.appearance
        isReleasedWhenClosed = false
        hasShadow = false
        // One real click whose release lands elsewhere leaves SwiftUI holding a canvas pan, and
        // every scripted drag after it pans instead of linking. A script's events come through the
        // app's own queue, which this does not affect.
        ignoresMouseEvents = true
    }

    /// Puts the window on screen behind every other one, where it can take real events and be
    /// filmed even while covered.
    public func showBehindEverything() {
        if let screen = NSScreen.main?.visibleFrame {
            setFrameOrigin(CGPoint(x: screen.minX + 20, y: screen.minY + 20))
        }
        orderBack(nil)
    }

    /// Shows the window where no screen is. AppKit gives the keyboard only to a control in a window
    /// that is shown, and a test's window is to be seen by nobody.
    public func showFarAway() {
        setFrameOrigin(CGPoint(x: -20_000, y: -20_000))
        orderBack(nil)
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
