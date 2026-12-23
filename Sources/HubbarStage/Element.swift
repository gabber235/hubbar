import AppKit

/// One thing a view shows, as VoiceOver would find it: a button, a text, a card. Tests and plays
/// find things this way instead of by window pixels, so moving or restyling a control breaks none.
@MainActor
public struct Element {
    // SwiftUI's accessibility nodes answer the accessibility methods through Objective-C without
    // declaring the Swift protocol, so they are asked by selector.
    private let node: AnyObject
    private weak var window: NSWindow?

    init(_ node: AnyObject, in window: NSWindow) {
        self.node = node
        self.window = window
    }

    public var identifier: String? { string("accessibilityIdentifier") }
    public var label: String? { string("accessibilityLabel") }
    /// What it says: its value for a text, a field or a switch, else its label, or the title of a menu.
    public var words: String { string("accessibilityValue") ?? label ?? string("accessibilityTitle") ?? "" }
    /// Its tooltip, which names the buttons that show only an icon.
    public var help: String? { string("accessibilityHelp") }

    /// Whether it is the chosen one, or one of those picked.
    public var isSelected: Bool { node.isAccessibilitySelected?() ?? false }

    /// Where it is in its window, counted from the bottom left as AppKit's events are.
    public var frame: CGRect {
        window?.convertFromScreen(node.accessibilityFrame?() ?? .zero) ?? .zero
    }

    public var children: [Element] {
        guard let window else { return [] }
        return (node.accessibilityChildren?() ?? []).map { Element($0 as AnyObject, in: window) }
    }

    /// Does what a click on it does, without a pointer. False when it is nothing to press.
    @discardableResult
    public func press() -> Bool {
        // A switch is an AppKit control, which refuses the accessibility press while off screen.
        if let control = node as? NSControl {
            control.performClick(nil)
            return true
        }
        return node.accessibilityPerformPress?() ?? false
    }

    /// This element and everything inside it, outermost first.
    public var all: [Element] { [self] + children.flatMap(\.all) }

    public func first(_ query: Query) -> Element? {
        if query.matches(self) { return self }
        for child in children {
            if let found = child.first(query) { return found }
        }
        return nil
    }

    private func string(_ name: String) -> String? {
        let selector = NSSelectorFromString(name)
        guard node.responds(to: selector), let value = node.perform(selector)?.takeUnretainedValue() else { return nil }
        // A switch's value is a number, a picker's its chosen segment, which is no words.
        let words = switch value {
        case let value as String: value
        case let value as NSAttributedString: value.string
        case let value as NSNumber: value.stringValue
        default: ""
        }
        return words.isEmpty ? nil : words
    }
}

/// How to find an element.
public enum Query: Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    /// By its accessibility identifier, which the app sets where words would not name one thing.
    case id(String)
    /// By the words it shows, or its label, exactly.
    case words(String)
    /// By its tooltip.
    case help(String)

    public init(stringLiteral value: String) { self = .id(value) }

    @MainActor func matches(_ element: Element) -> Bool {
        switch self {
        case let .id(id): element.identifier == id
        case let .words(words): element.label == words || element.words == words
        case let .help(help): element.help == help
        }
    }

    public var description: String {
        switch self {
        case let .id(id): "the element \(id)"
        case let .words(words): "\"\(words)\""
        case let .help(help): "the button that says \"\(help)\""
        }
    }
}
