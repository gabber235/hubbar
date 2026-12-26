import AppKit
import HubbarCore
import SwiftUI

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

/// The menu for a list of actions, in groups.
@MainActor
public enum StudioMenu {
    /// Opens a menu at the pointer of `event`, or right under `view` when a key asked for it. The
    /// plays put their own in its place, since a real menu opens over the person's other windows and
    /// waits for their mouse.
    public static var show: (_ menu: NSMenu, _ event: NSEvent?, _ view: NSView) -> Void = { menu, event, view in
        if let event { return NSMenu.popUpContextMenu(menu, with: event, for: view) }
        menu.popUp(positioning: menu.items.first, at: CGPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 4 : -4), in: view)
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

/// A button that opens a list of actions, with the pointer or the keyboard.
struct ActionsMenu: View {
    let title: String
    let actions: [StudioAction]
    @State private var place = Place()

    init(_ title: String, _ actions: [StudioAction]) {
        self.title = title
        self.actions = actions
    }

    var body: some View {
        Menu(title) {
            ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                Button(action.title, systemImage: action.symbol, action: action.run)
            }
        }
        .menuStyle(.button)
        // The plain look: a menu ignores `.studio()`, which is a style that presses by itself.
        .buttonStyle(StudioButtonStyle())
        .fixedSize()
        .background(PlaceView(place: place))
        // SwiftUI opens its menus only under a pointer.
        .reachable(press: { if let view = place.view { StudioMenu.show(StudioMenu.make([actions]), nil, view) } })
    }

    /// Where the button is, for the menu to open under.
    private final class Place { weak var view: NSView? }

    private struct PlaceView: NSViewRepresentable {
        let place: Place

        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            place.view = view
            return view
        }

        func updateNSView(_ view: NSView, context: Context) { place.view = view }
    }
}

/// The right click menu of an item in the real menu bar.
@MainActor
public enum MenuBarItemMenu {
    /// `own` is what this kind of item has besides the rest.
    public static func make(_ title: String, symbol: String, own: @escaping () -> Void, openStudio: @escaping () -> Void, refresh: @escaping () -> Void, quit: @escaping () -> Void) -> NSMenu {
        StudioMenu.make([
            [StudioAction(title: title, symbol: symbol, run: own),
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
