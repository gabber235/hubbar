import AppKit
import HubbarStage
import SwiftUI
import Testing

/// What a test's click is to the control under it: the same press and release as a real one.
@MainActor
struct ClickTests {
    /// Asks the app for its release inside the press, as a text view does on macOS 26, or waits to
    /// be sent it.
    private final class Button: NSView {
        let tracks: Bool
        private(set) var presses = 0, tracked = 0, sent = 0

        init(tracks: Bool) {
            self.tracks = tracks
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("made in code only") }

        /// The window of a test is never the key window.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            presses += 1
            guard tracks else { return }
            let release = NSApp.nextEvent(matching: .leftMouseUp, until: Date(timeIntervalSinceNow: 1), inMode: .eventTracking, dequeue: true)
            if release?.locationInWindow == event.locationInWindow { tracked += 1 }
        }

        override func mouseUp(with event: NSEvent) { sent += 1 }
    }

    private struct Shown: NSViewRepresentable {
        let button: Button
        func makeNSView(context: Context) -> Button { button }
        func updateNSView(_ button: Button, context: Context) {}
    }

    @Test(arguments: [true, false]) func everyPressIsReleasedOnce(tracks: Bool) async throws {
        let button = Button(tracks: tracks)
        let screen = Screen(Shown(button: button), size: CGSize(width: 60, height: 40), window: KeyedWindow.init(content:))
        screen.window.showFarAway()
        try await screen.settle()
        for clicks in 1 ... 2 {
            try screen.click(CGPoint(x: 30, y: 20))
            #expect(button.presses == clicks)
            #expect(button.tracked == (tracks ? clicks : 0), "given inside the press")
            #expect(button.sent == (tracks ? 0 : clicks), "sent after the press")
        }
    }
}
