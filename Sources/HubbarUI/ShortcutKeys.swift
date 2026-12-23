import AppKit
import SwiftUI

/// Hands every shortcut of a place that is pressed in its window to that place, wherever the
/// keyboard is.
struct ShortcutKeys: NSViewRepresentable {
    let place: Shortcut.Place
    /// Keeps keys typed before their field is there, where there is one.
    var keeper: KeyKeeper?
    let press: (Shortcut) -> Void

    func makeNSView(context _: Context) -> ShortcutKeysView { ShortcutKeysView(place: place, keeper: keeper) }
    func updateNSView(_ view: ShortcutKeysView, context _: Context) { view.press = press }
    static func dismantleNSView(_ view: ShortcutKeysView, coordinator _: ()) { view.teardown() }
}

final class ShortcutKeysView: NSView {
    private let place: Shortcut.Place
    var press: (Shortcut) -> Void = { _ in }
    private var monitor: Any?

    init(place: Shortcut.Place, keeper: KeyKeeper?) {
        self.place = place
        super.init(frame: .zero)
        if let keeper { addSubview(keeper) }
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

    /// Returns nil when the event was a shortcut.
    func handle(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window else { return event }
        if event.type == .keyDown, let recorder = KeyboardReach.shared.recorder {
            recorder(event)
            return nil
        }
        KeyboardReach.shared.note(event, in: window)
        guard let shortcut = Shortcut.pressed(event, in: window, at: place) else { return event }
        press(shortcut)
        return nil
    }
}
