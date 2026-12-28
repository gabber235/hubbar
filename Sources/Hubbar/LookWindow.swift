import AppKit
import HubbarSample
import HubbarUI
import SwiftUI

/// The window of a `--look` launch. It draws as the key window does, yet never is one: it stays
/// behind every other window and leaves the person's keyboard, pointer and focus alone.
final class LookWindow: NSWindow {
    private static var window: LookWindow?

    static func open() throws {
        let model = try Sample.programsModel(connections: Sample.connectionsModel())
        let window = LookWindow(contentViewController: NSHostingController(rootView: ProgramsView(model)
            .environment(\.locale, Sample.locale)
            .environment(\.timeZone, Sample.utc)
            .environment(\.calendar, Sample.calendar)
            // One size on every machine.
            .frame(width: 1320, height: 800)))
        window.title = "hubbar"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.center()
        window.orderBack(nil)
        self.window = window
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    /// Far outside, so nothing under the person's pointer lights up in the picture.
    override var mouseLocationOutsideOfEventStream: NSPoint { NSPoint(x: -10_000, y: -10_000) }
    override func noResponder(for eventSelector: Selector) {}
}
