import AppKit
import HubbarCore

/// Something the studio can do to what is picked. The right click menus and Find both list these,
/// so what the mouse can do the keyboard can too.
struct StudioAction {
    enum Mark { case plain, danger, chosen }

    let title: String
    var symbol: String = ""
    var shortcut: Shortcut?
    var mark: Mark = .plain
    var enabled = true
    /// Choices that open beside it, such as the colors of an area.
    var choices: [StudioAction] = []
    var run: () -> Void = {}
}

/// The right click menu for a list of actions, in groups.
@MainActor
public enum StudioMenu {
    /// Opens a menu at the pointer. The plays put their own in its place, since a real menu opens
    /// over the person's other windows and waits for their mouse.
    public static var show: (_ menu: NSMenu, _ event: NSEvent, _ view: NSView) -> Void = { menu, event, view in
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    static func make(_ groups: [[StudioAction]]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (index, group) in groups.filter({ !$0.isEmpty }).enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            for action in group {
                let item = Item(action)
                if !action.choices.isEmpty { item.submenu = make([action.choices]) }
                menu.addItem(item)
            }
        }
        return menu
    }

    private final class Item: NSMenuItem {
        private let run: () -> Void

        init(_ action: StudioAction) {
            run = action.run
            super.init(title: action.title, action: #selector(pressed), keyEquivalent: "")
            target = self
            isEnabled = action.enabled
            state = action.mark == .chosen ? .on : .off
            if !action.symbol.isEmpty { image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil) }
            if let chord = action.shortcut?.chords[0] {
                keyEquivalent = chord.key.menuCharacter
                keyEquivalentModifierMask = chord.held.flags
            }
        }

        @available(*, unavailable) required init(coder: NSCoder) { fatalError("Menus are made in code.") }

        @objc private func pressed() { run() }
    }
}

/// The right click menu of an item in the real menu bar.
@MainActor
public enum MenuBarItemMenu {
    public static func make(edit: @escaping () -> Void, openStudio: @escaping () -> Void, refresh: @escaping () -> Void, quit: @escaping () -> Void) -> NSMenu {
        StudioMenu.make([
            [StudioAction(title: "Edit this item", symbol: "slider.horizontal.3", run: edit),
             StudioAction(title: "Open the studio", symbol: "macwindow", shortcut: .menuStudio, run: openStudio)],
            [StudioAction(title: "Refresh", symbol: "arrow.clockwise", shortcut: .menuRefresh, run: refresh)],
            [StudioAction(title: "Quit hubbar", symbol: "power", shortcut: .menuQuit, run: quit)],
        ])
    }
}

private extension KeyChord.Key {
    /// How AppKit writes the key beside a menu item.
    var menuCharacter: String {
        func function(_ key: Int) -> String { UnicodeScalar(key).map { String(Character($0)) } ?? "" }
        return switch self {
        case let .character(character): String(character)
        case .up: function(NSUpArrowFunctionKey)
        case .down: function(NSDownArrowFunctionKey)
        case .left: function(NSLeftArrowFunctionKey)
        case .right: function(NSRightArrowFunctionKey)
        case .enter: "\r"
        case .escape: "\u{1b}"
        case .delete: "\u{8}"
        case .tab: "\t"
        }
    }
}
