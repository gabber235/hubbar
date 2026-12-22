import AppKit
import SwiftUI

/// Hands every studio key pressed in its window to the studio, wherever the keyboard is.
struct StudioKeys: NSViewRepresentable {
    let keeper: KeyKeeper
    let press: (Shortcut) -> Void

    func makeNSView(context _: Context) -> StudioKeysView { StudioKeysView(keeper: keeper) }
    func updateNSView(_ view: StudioKeysView, context _: Context) { view.press = press }
    static func dismantleNSView(_ view: StudioKeysView, coordinator _: ()) { view.teardown() }
}

final class StudioKeysView: NSView {
    var press: (Shortcut) -> Void = { _ in }
    private var monitor: Any?

    init(keeper: KeyKeeper) {
        super.init(frame: .zero)
        addSubview(keeper)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return teardown() }
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }

    isolated deinit { teardown() }

    func teardown() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// Returns nil when the studio took the event.
    func handle(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window else { return event }
        KeyboardReach.shared.note(event, in: window)
        guard let shortcut = Shortcut.studio(event, in: window) else { return event }
        press(shortcut)
        return nil
    }
}
