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

    private struct Both<Left: View>: View {
        let left: Left
        let pressed: () -> Void
        var body: some View {
            HStack(spacing: 0) {
                left.frame(width: 60, height: 40)
                SwiftUI.Button(action: pressed) { Color.blue.frame(width: 60, height: 40) }.buttonStyle(.plain)
            }
        }
    }

    /// The next click is as good as the first, whoever took the release of the one before.
    @Test(arguments: [true, false]) func theNextClickWorksToo(tracks: Bool) async throws {
        try await clickByTurns(Shown(button: Button(tracks: tracks)))
    }

    /// The same with a real field, which has the keyboard from its first click on.
    @Test func theClickAfterOneInTextWorksToo() async throws {
        try await clickByTurns(TextField("Name", text: .constant("Work")).textFieldStyle(.plain))
    }

    private func clickByTurns(_ left: some View) async throws {
        var pressed = 0
        let screen = Screen(Both(left: left) { pressed += 1 }, size: CGSize(width: 120, height: 40), window: KeyedWindow.init(content:))
        screen.window.showFarAway()
        try await screen.settle()
        for clicks in 1 ... 3 {
            try screen.click(CGPoint(x: 20, y: 20))
            try await screen.settle()
            try screen.click(CGPoint(x: 90, y: 20))
            try await screen.settle()
            #expect(pressed == clicks, "the keyboard is in \(String(describing: screen.window.firstResponder))")
        }
    }
}
