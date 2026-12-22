import AppKit
import SwiftUI

/// Lets every control of a panel have the keyboard, whatever the Mac's own keyboard navigation
/// setting says: Tab goes from one to the next, Space or Return presses it, the arrows change it.
@MainActor @Observable
public final class KeyboardReach {
    static let shared = KeyboardReach()

    /// Whether the last thing done was done with the keyboard. Only then is the control that has it
    /// outlined; a click needs no outline.
    private(set) var visible = false

    /// Whether a control has the keyboard in `window`, rather than a text field or nothing.
    public static func holdsControl(in window: NSWindow) -> Bool {
        guard let view = window.firstResponder as? NSView else { return false }
        return !(view is NSText) && !(view is KeyKeeper) && !(view is KeyboardFloor) && view !== window.contentView
    }

    /// Gives the keyboard to the next control or field of what is open, or the one before.
    static func step(back: Bool = false, in window: NSWindow) {
        shared.visible = true
        if back { window.selectPreviousKeyView(nil) } else { window.selectNextKeyView(nil) }
    }

    /// What has just been opened with the keyboard and should have it.
    private struct Entry {
        weak var window: NSWindow?
        let textField: Bool
    }

    @ObservationIgnored private var entry: Entry?
    /// The window the last key was pressed in.
    @ObservationIgnored private(set) weak var window: NSWindow?

    /// Gives the keyboard to the first control of what is opening, or to its first text field with
    /// all it says picked, ready to be typed over. It happens as soon as that is drawn, and before
    /// the next key in any case, so keys typed at once still land there.
    static func enter(textField: Bool = false, in window: NSWindow?) {
        guard let window else { return }
        shared.visible = true
        leave(window)
        shared.entry = Entry(window: window, textField: textField)
        RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { shared.arrive() } }
    }

    private func arrive() {
        guard let entry, let window = entry.window else { return }
        self.entry = nil
        window.contentView?.layoutSubtreeIfNeeded()
        // A field that takes the keyboard by itself as it appears has it already.
        if entry.textField, window.firstResponder is NSText { return }
        Self.leave(window)
        Self.step(in: window)
        guard entry.textField, let first = window.firstResponder, first !== window else { return }
        while !(window.firstResponder is NSText) {
            Self.step(in: window)
            if window.firstResponder === first || window.firstResponder === window { return }
        }
    }

    /// Takes the keyboard back to the window, which ends any typing.
    static func leave(_ window: NSWindow) {
        // What was typed is handed on first, so whoever saves it has all of it.
        if window.firstResponder is NSText { window.contentView?.layoutSubtreeIfNeeded() }
        if window.firstResponder !== window { window.makeFirstResponder(nil) }
    }

    /// Sees every key and press before anything acts on it.
    func note(_ event: NSEvent, in window: NSWindow) {
        if event.type == .keyDown {
            self.window = window
            if entry?.window === window { arrive() }
        } else {
            entry = nil
            if visible { visible = false }
        }
    }
}

/// A view that has the keyboard only because nothing else does.
protocol KeyboardFloor: NSView {}

extension EnvironmentValues {
    /// Whether controls here can have the keyboard: in a panel, an editor or a menu, not on the
    /// cards of the canvas, where the arrows go from card to card.
    @Entry var keyboardReach = false
}

extension View {
    /// Lets the keyboard reach this control. `press` is what Space and Return do, `turn` what the
    /// arrows do: 1 for right and down, -1 for left and up.
    func reachable(corner: CGFloat = Corner.control, press: (() -> Void)? = nil, turn: ((Int) -> Void)? = nil) -> some View {
        modifier(Reachable(corner: corner, press: press, turn: turn))
    }
}

private struct Reachable: ViewModifier {
    let corner: CGFloat
    let press: (() -> Void)?
    fileprivate let turn: ((Int) -> Void)?
    @FocusState private var focused: Bool
    @Environment(\.keyboardReach) private var reach
    @Environment(\.isEnabled) private var enabled
    @Environment(\.rowsAcross) fileprivate var across

    func body(content: Content) -> some View {
        content
            .focusable(reach && enabled, interactions: .edit)
            .focusEffectDisabled()
            .focused($focused)
            .overlay {
                if focused, KeyboardReach.shared.visible {
                    Corner.shape(corner).stroke(Color.accentColor, lineWidth: 2).padding(-2).allowsHitTesting(false)
                }
            }
            .onKeyPress(keys: [.space, .return, .upArrow, .downArrow, .leftArrow, .rightArrow]) { key in
                switch key.key {
                case .space, .return:
                    guard let press else { return .ignored }
                    press()
                case .upArrow: go(-1, times: across)
                case .downArrow: go(1, times: across)
                case .leftArrow: go(-1, times: 1)
                default: go(1, times: 1)
                }
                return .handled
            }
    }
}

private extension Reachable {
    /// Changes what this controls, or goes on to another control in a list of them.
    func go(_ step: Int, times: Int) {
        if let turn { return turn(step) }
        guard across > 0, let window = KeyboardReach.shared.window else { return }
        for _ in 0 ..< times { KeyboardReach.step(back: step < 0, in: window) }
    }
}

/// Any button style, with the keyboard able to press the button.
struct ReachableButtonStyle<Look: ButtonStyle>: PrimitiveButtonStyle {
    let look: Look
    var corner: CGFloat = Corner.control

    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) { configuration.label }
            .buttonStyle(look)
            .reachable(corner: corner, press: configuration.trigger)
    }
}

/// A button that is only what is in it.
struct BareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension PrimitiveButtonStyle where Self == ReachableButtonStyle<BareButtonStyle> {
    static var bare: Self { ReachableButtonStyle(look: BareButtonStyle()) }
}
