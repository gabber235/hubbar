import AppKit
import SwiftUI

/// One key with what is held with it.
public struct KeyChord: Hashable, Sendable {
    public struct Held: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let control = Held(rawValue: 1)
        public static let option = Held(rawValue: 2)
        public static let shift = Held(rawValue: 4)
        public static let command = Held(rawValue: 8)

        init(_ flags: NSEvent.ModifierFlags) {
            self = []
            if flags.contains(.control) { insert(.control) }
            if flags.contains(.option) { insert(.option) }
            if flags.contains(.shift) { insert(.shift) }
            if flags.contains(.command) { insert(.command) }
        }

        var flags: NSEvent.ModifierFlags {
            var flags: NSEvent.ModifierFlags = []
            if contains(.control) { flags.insert(.control) }
            if contains(.option) { flags.insert(.option) }
            if contains(.shift) { flags.insert(.shift) }
            if contains(.command) { flags.insert(.command) }
            return flags
        }

        /// In the order macOS writes them.
        var marks: String {
            (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "") + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
        }
    }

    public enum Key: Hashable, Sendable {
        /// A key by what is printed on it, in lower case.
        case character(Character)
        case up, down, left, right, enter, escape, delete, tab

        /// The key codes of a key that prints nothing. They are the same on every keyboard.
        var codes: [UInt16] {
            switch self {
            case .character: []
            case .up: [126]
            case .down: [125]
            case .left: [123]
            case .right: [124]
            case .enter: [36, 76]
            case .escape: [53]
            case .delete: [51, 117]
            case .tab: [48]
            }
        }

        var mark: String {
            switch self {
            case let .character(character): character.uppercased()
            case .up: "↑"
            case .down: "↓"
            case .left: "←"
            case .right: "→"
            case .enter: "Return"
            case .escape: "Esc"
            case .delete: "Delete"
            case .tab: "Tab"
            }
        }
    }

    public let key: Key
    public let held: Held

    public init(_ key: Key, _ held: Held = []) {
        self.key = key
        self.held = held
    }

    public init(_ character: Character, _ held: Held = .command) { self.init(.character(character), held) }

    /// As tooltips and menus show it.
    public var mark: String { held.marks + key.mark }

    /// Whether this key press is it, on any keyboard.
    public func matches(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        let held = Held(event.modifierFlags)
        guard case let .character(wanted) = key else { return self.held == held && key.codes.contains(event.keyCode) }
        guard let typed = Self.character(of: event) else { return false }
        // A mark that needs Shift, or Option on some keyboards, is itself however it is made.
        if !wanted.isLetter, !wanted.isNumber { return typed == wanted && held.subtracting([.shift, .option]) == self.held }
        return typed == wanted && held == self.held
    }

    /// What is on the pressed key. A keyboard that writes another script still has the Latin letters
    /// under Command, and one that needs Shift for its digits has them in the usual place.
    private static func character(of event: NSEvent) -> Character? {
        if let digit = digits[event.keyCode], Held(event.modifierFlags).contains(.command) { return digit }
        let plain = event.charactersIgnoringModifiers?.lowercased().first
        if let plain, plain.isASCII { return plain }
        return event.characters(byApplyingModifiers: .command)?.lowercased().first { $0.isASCII } ?? event.characters?.lowercased().first ?? plain
    }

    private static let digits: [UInt16: Character] = [
        18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9", 29: "0",
    ]
}

/// What the keyboard does in an open menu.
enum MenuKey: CaseIterable {
    case lookInto, refresh, quit, close

    var chord: KeyChord {
        switch self {
        case .lookInto: KeyChord(",")
        case .refresh: KeyChord("r")
        case .quit: KeyChord("q")
        case .close: KeyChord(.escape)
        }
    }
}

/// Hands every key of a menu that is pressed in its window to the menu, wherever the keyboard is.
struct MenuKeys: NSViewRepresentable {
    let press: (MenuKey) -> Void

    func makeNSView(context _: Context) -> MenuKeysView { MenuKeysView() }
    func updateNSView(_ view: MenuKeysView, context _: Context) { view.press = press }
    static func dismantleNSView(_ view: MenuKeysView, coordinator _: ()) { view.teardown() }
}

final class MenuKeysView: NSView {
    var press: (MenuKey) -> Void = { _ in }
    private var monitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return teardown() }
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return handle(event)
        }
    }

    isolated deinit { teardown() }

    func teardown() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// Returns nil when the event was one of the menu's.
    func handle(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window, let key = MenuKey.allCases.first(where: { $0.chord.matches(event) }) else { return event }
        press(key)
        return nil
    }
}
