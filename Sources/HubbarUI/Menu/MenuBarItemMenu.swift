import AppKit

/// The right click menu of an item in the menu bar.
@MainActor
public enum MenuBarItemMenu {
    public static func make(_ title: String, lookInto: @escaping () -> Void, refresh: @escaping () -> Void, quit: @escaping () -> Void) -> NSMenu {
        let menu = NSMenu()
        menu.items = [
            Item(title, "magnifyingglass", .lookInto, lookInto), .separator(),
            Item("Refresh", "arrow.clockwise", .refresh, refresh), .separator(),
            Item("Quit hubbar", "power", .quit, quit),
        ]
        return menu
    }

    /// Holds what it does, since a menu item keeps its target only weakly.
    private final class Item: NSMenuItem {
        private let run: () -> Void

        init(_ title: String, _ symbol: String, _ key: MenuKey, _ run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(pressed), keyEquivalent: key.chord.menuCharacter)
            keyEquivalentModifierMask = key.chord.held.flags
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            target = self
        }

        @available(*, unavailable) required init(coder: NSCoder) { fatalError("not from a file") }

        @objc private func pressed() { run() }
    }
}

private extension KeyChord {
    /// How AppKit writes the key beside a menu item. The menu's keys are all letters or marks.
    var menuCharacter: String { if case let .character(character) = key { String(character) } else { "" } }
}
