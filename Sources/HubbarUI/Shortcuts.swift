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

    /// As the overview, tooltips and menus show it.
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

/// Every shortcut there is: what it does, its keys, and where it is listed. The studio's behaviour,
/// its tooltips, Find, the right click menus and the overview all read this table.
public enum Shortcut: CaseIterable, Sendable {
    case goUp, goDown, goLeft, goRight, stepIn, stepOut
    case pickUp, pickDown, pickLeft, pickRight, pickAll
    case open, rename, close
    case moveUp, moveDown, moveLeft, moveRight
    case growUp, growDown, growLeft, growRight
    case duplicate, copy, cut, paste, delete, link, area
    case add, addBlock, undo, redo, arrange
    case find, shortcuts, refresh
    case everything, selection, fullSize, zoomIn, zoomOut
    case menuUp, menuDown, menuPageLeft, menuPageRight, menuOpen, menuClose, menuStudio, menuRefresh, menuQuit

    /// Where it works.
    public enum Place: Sendable { case studio, menu }

    public var place: Place {
        switch self {
        case .menuUp, .menuDown, .menuPageLeft, .menuPageRight, .menuOpen, .menuClose, .menuStudio, .menuRefresh, .menuQuit: .menu
        default: .studio
        }
    }

    public var chords: [KeyChord] {
        switch self {
        case .goUp, .menuUp: [KeyChord(.up)]
        case .goDown, .menuDown: [KeyChord(.down)]
        case .goLeft, .menuPageLeft: [KeyChord(.left)]
        case .goRight, .menuPageRight: [KeyChord(.right)]
        case .stepIn: [KeyChord(.tab)]
        case .stepOut: [KeyChord(.tab, .shift)]
        case .pickUp: [KeyChord(.up, .shift)]
        case .pickDown: [KeyChord(.down, .shift)]
        case .pickLeft: [KeyChord(.left, .shift)]
        case .pickRight: [KeyChord(.right, .shift)]
        case .pickAll: [KeyChord("a")]
        case .open, .menuOpen: [KeyChord(.enter)]
        case .rename: [KeyChord(.enter, .shift)]
        case .close, .menuClose: [KeyChord(.escape)]
        case .moveUp: [KeyChord(.up, .option)]
        case .moveDown: [KeyChord(.down, .option)]
        case .moveLeft: [KeyChord(.left, .option)]
        case .moveRight: [KeyChord(.right, .option)]
        case .growUp: [KeyChord(.up, [.option, .shift])]
        case .growDown: [KeyChord(.down, [.option, .shift])]
        case .growLeft: [KeyChord(.left, [.option, .shift])]
        case .growRight: [KeyChord(.right, [.option, .shift])]
        case .duplicate: [KeyChord("d")]
        case .copy: [KeyChord("c")]
        case .cut: [KeyChord("x")]
        case .paste: [KeyChord("v")]
        case .delete: [KeyChord(.delete)]
        case .link: [KeyChord("l")]
        case .area: [KeyChord("g")]
        case .add: [KeyChord("n")]
        case .addBlock: [KeyChord("b")]
        case .undo: [KeyChord("z")]
        case .redo: [KeyChord("z", [.shift, .command])]
        case .arrange: [KeyChord("a", [.shift, .command])]
        case .find: [KeyChord("k"), KeyChord("f")]
        case .shortcuts: [KeyChord("?", [])]
        case .refresh, .menuRefresh: [KeyChord("r")]
        case .everything: [KeyChord("1")]
        case .selection: [KeyChord("2")]
        case .fullSize: [KeyChord("0")]
        case .zoomIn: [KeyChord("+"), KeyChord("=")]
        case .zoomOut: [KeyChord("-")]
        case .menuStudio: [KeyChord(",")]
        case .menuQuit: [KeyChord("q")]
        }
    }

    /// Its first keys, as shown everywhere.
    public var mark: String { chords[0].mark }

    // MARK: Listing

    /// A line of the overview. Keys that do one thing in four directions share a line.
    public struct Line: Sendable, Identifiable {
        public let words: String
        public let shortcuts: [Shortcut]
        public var id: String { words }

        /// The keys, each drawn as a cap.
        public var marks: [String] {
            shortcuts.count == 1 ? shortcuts[0].chords.prefix(1).map(\.mark) : shortcuts.map(\.mark)
        }

        init(_ words: String, _ shortcuts: Shortcut...) {
            self.words = words
            self.shortcuts = shortcuts
        }
    }

    public struct Group: Sendable, Identifiable {
        public let title: String
        public let lines: [Line]
        public var id: String { title }
    }

    public static let groups: [Group] = [
        Group(title: "Go around", lines: [
            Line("Next box or block", .goUp, .goDown, .goLeft, .goRight),
            Line("Step into a box", .stepIn),
            Line("Step back", .stepOut),
            Line("Open", .open),
            Line("Close, then let go", .close),
            Line("Find or do anything", .find),
        ]),
        Group(title: "Change", lines: [
            Line("Rename", .rename),
            Line("Move", .moveUp, .moveDown, .moveLeft, .moveRight),
            Line("Link", .link),
            Line("Duplicate", .duplicate),
            Line("Copy", .copy),
            Line("Cut", .cut),
            Line("Paste", .paste),
            Line("Remove", .delete),
            Line("Undo", .undo),
            Line("Redo", .redo),
        ]),
        Group(title: "Make", lines: [
            Line("Add anything", .add),
            Line("Add a block", .addBlock),
            Line("Put in an area", .area),
            Line("Size of an area", .growUp, .growDown, .growLeft, .growRight),
            Line("Arrange", .arrange),
        ]),
        Group(title: "Pick several", lines: [
            Line("Pick the next one too", .pickUp, .pickDown, .pickLeft, .pickRight),
            Line("Pick everything", .pickAll),
        ]),
        Group(title: "Look", lines: [
            Line("Show everything", .everything),
            Line("Show what is picked", .selection),
            Line("Full size", .fullSize),
            Line("Zoom in", .zoomIn),
            Line("Zoom out", .zoomOut),
            Line("Refresh", .refresh),
            Line("Shortcuts", .shortcuts),
        ]),
        Group(title: "In a menu", lines: [
            Line("Next row", .menuUp, .menuDown),
            Line("Next page or column", .menuPageLeft, .menuPageRight),
            Line("Show the row in the studio", .menuOpen),
            Line("Close", .menuClose),
            Line("Open the studio", .menuStudio),
            Line("Refresh now", .menuRefresh),
            Line("Quit hubbar", .menuQuit),
        ]),
    ]

    /// What the mouse can do that no picture shows.
    public static let gestures: [(words: String, how: String)] = [
        ("Pick several", "⇧ click"),
        ("Pick with a box", "⇧ drag"),
        ("Move the canvas", "Space drag"),
        ("Everything it can do", "Right click"),
    ]

    // MARK: Reading keys

    /// What a key press asks of the studio or the menu in `window`. A text field being edited keeps its keys,
    /// for its own undo too, except the one for Find and the one that closes it. A control that has
    /// the keyboard keeps the keys that work it.
    @MainActor public static func pressed(_ event: NSEvent, in window: NSWindow, at place: Place) -> Shortcut? {
        guard let shortcut = pressed(event, at: place) else { return nil }
        if isTyping(in: window) {
            switch shortcut {
            case .find: return .find
            case .close: return closesText(in: window) ? .close : nil
            default: return nil
            }
        }
        if KeyboardReach.holdsControl(in: window), shortcut.worksControls { return nil }
        return shortcut
    }

    public static func pressed(_ event: NSEvent, at place: Place) -> Shortcut? {
        allCases.first { $0.place == place && $0.chords.contains { $0.matches(event) } }
    }

    @MainActor public static func isTyping(in window: NSWindow) -> Bool {
        window.firstResponder is NSText || window.firstResponder is KeyKeeper
    }

    /// Whether Escape is for the studio while a text has the keyboard. SwiftUI would pass it on, but
    /// only once it has drawn that the text has it. Our own fields take it themselves, and so does
    /// a letter that is still being put together.
    @MainActor private static func closesText(in window: NSWindow) -> Bool {
        guard let text = window.firstResponder as? NSTextView, !text.hasMarkedText() else { return false }
        return !((text.delegate as? NSView) is KeyboardField.Field)
    }

    /// Keys a button, switch or slider with the keyboard needs for itself.
    private var worksControls: Bool {
        switch self {
        case .goUp, .goDown, .goLeft, .goRight, .open, .menuUp, .menuDown, .menuPageLeft, .menuPageRight, .menuOpen: true
        default: false
        }
    }
}

extension View {
    /// A tooltip: what it does and its keys, the same way everywhere.
    func help(_ words: String, _ shortcut: Shortcut) -> some View { help("\(words)  \(shortcut.mark)") }
}

extension KeyChord {
    var swiftUI: KeyboardShortcut {
        let equivalent: KeyEquivalent = switch key {
        case let .character(character): KeyEquivalent(character)
        case .up: .upArrow
        case .down: .downArrow
        case .left: .leftArrow
        case .right: .rightArrow
        case .enter: .return
        case .escape: .escape
        case .delete: .delete
        case .tab: .tab
        }
        var modifiers: SwiftUI.EventModifiers = []
        if held.contains(.control) { modifiers.insert(.control) }
        if held.contains(.option) { modifiers.insert(.option) }
        if held.contains(.shift) { modifiers.insert(.shift) }
        if held.contains(.command) { modifiers.insert(.command) }
        return KeyboardShortcut(equivalent, modifiers: modifiers)
    }
}
