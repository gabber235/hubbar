import AppKit
import SwiftUI

/// Lets every control of a panel have the keyboard, whatever the Mac's own keyboard navigation
/// setting says: Tab goes from one to the next, Space or Return presses it, the arrows change it.
@MainActor @Observable
public final class KeyboardReach {
    public static let shared = KeyboardReach()

    /// Whether the last thing done was done with the keyboard. Only then is the control that has it
    /// outlined; a click needs no outline.
    private(set) var visible = false

    /// Whether a control has the keyboard in `window`, rather than a text field or nothing.
    public static func holdsControl(in window: NSWindow) -> Bool {
        guard let view = window.firstResponder as? NSView else { return false }
        return !(view is NSText) && !(view is KeyKeeper) && !(view is KeyboardFloor) && view !== window.contentView
    }

    /// Gives the keyboard to the next control or field of what is open, or the one before.
    ///
    /// AppKit gives a new window's first control the keyboard without a sign of it. The first step
    /// then shows that one, rather than going past it.
    static func step(back: Bool = false, in window: NSWindow) {
        let unseen = !shared.visible && holdsControl(in: window)
        shared.visible = true
        if unseen { return }
        if back { window.selectPreviousKeyView(nil) } else { window.selectNextKeyView(nil) }
    }

    /// What has just been opened with the keyboard and should have it.
    private struct Entry {
        weak var window: NSWindow?
        let place: Place
    }

    /// Where the keyboard goes in what opens.
    enum Place {
        case firstControl
        /// The first control after this many in the header, such as the one that closes it.
        case controlAfter(Int)
        /// The first text field, which is the name in every editor.
        case name
        /// The first text field after the name: the address, or whatever else a source needs first.
        case firstSetting
        /// The first field that hides what is typed: a key, a token, a password.
        case key
    }

    @ObservationIgnored private var entry: Entry?
    /// What a key just pressed does, once SwiftUI is done with that key.
    @ObservationIgnored private var pressed: [() -> Void] = []
    /// Takes every key while the person picks keys for a shortcut.
    @ObservationIgnored var recorder: ((NSEvent) -> Void)?
    /// The window the last key was pressed in.
    @ObservationIgnored private(set) weak var window: NSWindow?

    /// Gives the keyboard to a part of what is opening; a text field with all it says picked, ready
    /// to be typed over. It happens as soon as that is drawn, and before
    /// the next key in any case, so keys typed at once still land there.
    static func enter(_ place: Place = .firstControl, in window: NSWindow?) {
        guard let window else { return }
        shared.visible = true
        leave(window)
        shared.entry = Entry(window: window, place: place)
        RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { shared.arrive() } }
    }

    /// Runs what a control does when its key is pressed. While SwiftUI hands out a key it keeps
    /// every change to the state for later, so an action that changes something twice would start
    /// from the old state again and lose its first change. It runs right after, and before the next
    /// key in any case.
    fileprivate func press(_ action: @escaping () -> Void) {
        pressed.append(action)
        RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { Self.shared.runPressed() } }
    }

    private func runPressed() {
        while !pressed.isEmpty { pressed.removeFirst()() }
    }

    private func arrive() {
        guard let entry, let window = entry.window else { return }
        self.entry = nil
        window.contentView?.layoutSubtreeIfNeeded()
        // A field that takes the keyboard by itself as it appears has it already.
        if case .name = entry.place, window.firstResponder is NSText { return }
        Self.leave(window)
        let fields = window.contentView.map(Self.fields) ?? []
        let field = switch entry.place {
        case .firstControl, .controlAfter: nil as NSView?
        case .name: fields.first
        case .firstSetting: fields.dropFirst().first ?? fields.first
        case .key: fields.first { $0 is NSSecureTextField } ?? fields.first
        }
        if let field { window.makeFirstResponder(field); return }
        let skipped = if case let .controlAfter(count) = entry.place { count } else { 0 }
        for _ in 0 ... skipped { Self.step(in: window) }
    }

    /// Every field and text that can be typed in, from the top down.
    private static func fields(in view: NSView) -> [NSView] {
        func all(_ view: NSView) -> [NSView] {
            if view.isHidden { return [] }
            let typed = (view as? NSTextField)?.isEditable == true || (view as? NSTextView)?.isEditable == true
            return typed ? [view] : view.subviews.flatMap(all)
        }
        return all(view).map { ($0, $0.convert($0.bounds, to: nil)) }
            .sorted { ($0.1.midY, $1.1.minX) > ($1.1.midY, $0.1.minX) }.map(\.0)
    }

    /// Takes the keyboard back to the window, which ends any typing.
    static func leave(_ window: NSWindow) {
        // What was typed is handed on first, so whoever saves it has all of it.
        if window.firstResponder is NSText { window.contentView?.layoutSubtreeIfNeeded() }
        if window.firstResponder !== window { window.makeFirstResponder(nil) }
    }

    /// Outlines nothing until the next key.
    func hide() {
        if visible { visible = false }
    }

    /// Sees every key and press before anything acts on it. Seeing one twice changes nothing.
    public func note(_ event: NSEvent, in window: NSWindow) {
        if event.type == .keyDown {
            self.window = window
            runPressed()
            if entry?.window === window { arrive() }
        } else {
            entry = nil
            hide()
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
                    KeyboardReach.shared.press(press)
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
        if let turn { return KeyboardReach.shared.press { turn(step) } }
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
