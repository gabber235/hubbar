import AppKit
import HubbarCore
import HubbarSample
import HubbarStage
@testable import HubbarUI
import SwiftUI
import Testing

/// What the menu's own controls do.
@MainActor
struct MenuPressTests {
    private func screen(_ content: MenuContent, open: @escaping (StudioSelection?) -> Void = { _ in }, refresh: (() -> Void)? = nil) -> Screen {
        Screen(MenuView(content: content, openStudio: open, refresh: refresh), size: CGSize(width: 320, height: 700))
    }

    @Test func theFooterOpensTheStudioAndReadsAgain() async throws {
        var (opened, refreshed) = (0, 0)
        let screen = screen(Sample.live, open: { _ in opened += 1 }, refresh: { refreshed += 1 })
        try await screen.press(.words("Studio"))
        try await screen.press(.words("Refresh"))
        #expect(opened == 1 && refreshed == 1)
    }

    @Test func aMenuThatCannotReadOffersNoRefresh() async throws {
        let screen = screen(Sample.live)
        _ = try await screen.element(.words("Quit"))
        #expect(!screen.shows(.words("Refresh")))
    }

    @Test func aProblemOpensTheStudio() async throws {
        var opened = 0
        var content = Sample.unconfigured
        content.connection = .failed("The hub does not answer.")
        try await screen(content, open: { _ in opened += 1 }).press(.words("The hub does not answer."))
        #expect(opened == 1)
    }
}

extension KeyTests {
/// The menu with nothing but keys, each sent to its own window far from any screen.
@MainActor
struct MenuKeyTests {
    private final class Told {
        var opened: [StudioSelection?] = []
        var refreshed = 0
        var closed = 0
        var quit = 0
    }

    private let told = Told()

    /// The footer under a real pointer, with its shortcuts beside the words and, where those do not
    /// fit, without. A press through accessibility reaches a button that no click does.
    @Test(arguments: [(CGFloat(320), true), (240, false)]) func aClickAnywhereOnAFooterButtonPressesIt(_ width: CGFloat, hints: Bool) async throws {
        let entry = MenuBarEntry(id: "main", name: "Main", columns: [MenuColumn(id: "one", width: width, blocks: [Block(id: "m", each: .machine)])])
        let screen = screen(entry: entry)
        try await screen.settle()
        for (words, spots) in [("Studio", 1), ("Refresh", 2), ("Quit", 3)] {
            let frame = try await screen.element(.words(words)).frame
            let alone = NSAttributedString(string: words, attributes: [.font: NSFont.systemFont(ofSize: 13)]).size().width + 16
            #expect((frame.width > alone + 8) == hints, "\(words) is \(frame.width) wide, its word alone \(alone)")
            for x in [frame.minX + 3, frame.midX, frame.maxX - 3] {
                try screen.click(CGPoint(x: x, y: frame.midY))
                try await screen.settle()
            }
            let pressed = (told.opened.count, told.refreshed, told.quit)
            #expect(pressed == (3, spots > 1 ? 3 : 0, spots > 2 ? 3 : 0), "after three clicks on \(words)")
        }
        // Between the buttons there is nothing to press.
        let (left, right) = (try await screen.element(.words("Refresh")).frame, try await screen.element(.words("Quit")).frame)
        try screen.click(CGPoint(x: (left.maxX + right.minX) / 2, y: left.midY))
        try await screen.settle()
        #expect((told.opened.count, told.refreshed, told.quit) == (3, 3, 3))
    }

    private func screen(_ content: MenuContent = Sample.live, entry: MenuBarEntry) -> Screen {
        let menu = MenuView(
            content: content, entry: entry, maxHeight: 700,
            openStudio: { [told] in told.opened.append($0) }, close: { [told] in told.closed += 1 }, refresh: { [told] in told.refreshed += 1 },
            quit: { [told] in told.quit += 1 }
        )
        let screen = Screen(menu, size: CGSize(width: 700, height: 740), window: KeyedWindow.init(content:))
        screen.window.showFarAway()
        return screen
    }

    private func lists(_ presentation: MenuBarEntry.Presentation = .columns) -> MenuBarEntry {
        MenuBarEntry(id: "main", name: "Main", columns: [
            MenuColumn(id: "one", title: "Budgets", blocks: [Block(id: "b", each: .budget)]),
            MenuColumn(id: "two", title: "Machines", blocks: [Block(id: "m", each: .machine)]),
        ], presentation: presentation)
    }

    /// The arrows go from row to row, and Return opens that budget or machine in the studio.
    @Test func theArrowsGoThroughTheRowsAndReturnOpensOne() async throws {
        let screen = screen(entry: lists())
        try await screen.settle()
        for shortcut in [Shortcut.menuDown, .menuOpen, .menuDown, .menuOpen, .menuUp, .menuOpen, .menuPageRight, .menuOpen] { try await screen.press(shortcut) }
        #expect(told.opened == [.pool("claude"), .pool("claude-spare"), .pool("claude"), .source("mac-studio")])
    }

    /// Escape lets go of the row first, and then closes the menu.
    @Test func escapeLetsGoAndThenCloses() async throws {
        let screen = screen(entry: lists())
        try await screen.settle()
        try await screen.press(.menuDown)
        try await screen.press(.menuClose)
        #expect(told.closed == 0)
        try await screen.press(.menuOpen)
        #expect(told.opened.isEmpty)
        try await screen.press(.menuClose)
        #expect(told.closed == 1)
    }

    @Test func leftAndRightTurnThePages() async throws {
        let screen = screen(entry: lists(.pages))
        try await screen.settle()
        #expect(screen.texts.contains("Claude spare"))
        try await screen.press(.menuPageRight)
        #expect(!screen.texts.contains("Claude spare"))
        try await screen.press(.menuDown)
        try await screen.press(.menuOpen)
        #expect(told.opened == [.source("mac-studio")])
        try await screen.press(.menuPageLeft)
        #expect(screen.texts.contains("Claude spare"))
    }

    @Test func aProblemOpensTheSourceThatHasIt() async throws {
        var content = Sample.live
        content.connection = .failed("The hub does not answer.")
        content.sourceHealth["hub"] = .failed("The hub does not answer.")
        let screen = screen(content, entry: lists())
        try await screen.settle()
        try await screen.press(.menuDown)
        try await screen.press(.menuOpen)
        #expect(told.opened == [.source("hub")])
    }

    /// The footer's keys, on a US keyboard and on ones that write something else with the same key.
    @Test func theFootersKeysWorkOnOtherKeyboards() async throws {
        let screen = screen(entry: lists())
        try await screen.settle()
        try await screen.press(.menuStudio)
        try await screen.press(.menuRefresh)
        try await screen.press(.menuQuit)
        #expect(told.opened == [nil] && told.refreshed == 1 && told.quit == 1)

        func press(_ typed: String, _ code: UInt16) throws {
            try screen.send(try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: screen.window.windowNumber, context: nil,
                characters: typed, charactersIgnoringModifiers: typed, isARepeat: false, keyCode: code
            )))
        }
        // On a Dvorak keyboard the R lies where a US one has the O, and the comma at the W.
        try press("r", 31)
        try press(",", 13)
        #expect(told.opened == [nil, nil] && told.refreshed == 2)
        // The key of the R typing another letter there is not Refresh.
        try press("p", 15)
        #expect(told.refreshed == 2)
    }
}

/// Picking keys that work in any app.
@MainActor
struct AnywhereShortcutTests {
    private final class Taken {
        var keys: [AnywhereShortcuts.Action: AnywhereShortcuts.Keys] = [:]
        var refuses = false
        var saved: [AnywhereShortcuts.Action: AnywhereShortcuts.Keys] = [:]

        @MainActor func shortcuts() -> AnywhereShortcuts {
            AnywhereShortcuts(saved: saved) { [self] action, new in
                keys[action] = nil
                guard let new else { return true }
                if refuses { return false }
                keys[action] = new
                return true
            } save: { [self] in saved = $0 }
        }
    }

    @Test func theyAreOffUntilKeysArePicked() async throws {
        let taken = Taken(), shortcuts = taken.shortcuts()
        #expect(taken.keys.isEmpty)
        let screen = Screen(InfiniteCanvasStudio(layout: .constant(Sample.studioLayout), content: Sample.live, shortcutsOpen: true)
            .environment(\.shortcutsFromAnywhere, shortcuts), size: CGSize(width: 1200, height: 800))
        try await screen.press("pick:menu")
        // Keys without Command, Control or Option would get in the way of typing.
        try screen.send(KeyChord("h", []))
        try await screen.settle()
        #expect(taken.keys.isEmpty && shortcuts.picking == .menu)
        #expect(screen.texts.contains { $0.contains("Hold") })

        try screen.send(KeyChord("h", [.control, .option]))
        try await screen.settle()
        #expect(taken.keys[.menu]?.mark == "⌃⌥H" && taken.keys[.menu]?.code == 4)
        #expect(taken.saved == taken.keys && shortcuts.picking == nil)
        #expect(screen.texts.contains { $0.contains("⌃⌥H") })
        #expect(taken.shortcuts().keys == taken.saved)
    }

    @Test func keysInUseAreRefusedAndTheOldOnesKept() throws {
        let taken = Taken(), shortcuts = taken.shortcuts()
        let window = QuietWindow(content: NSView())
        func pick(_ action: AnywhereShortcuts.Action, _ chord: KeyChord) throws {
            shortcuts.pick(action)
            KeyboardReach.shared.recorder?(try chord.event(in: window))
        }
        try pick(.menu, KeyChord("h", [.control, .option]))
        try pick(.studio, KeyChord("h", [.control, .option]))
        #expect(shortcuts.problem?.contains("Open the menu") == true && shortcuts.keys[.studio] == nil)
        taken.refuses = true
        try pick(.menu, KeyChord("j", [.control, .option]))
        #expect(shortcuts.problem?.contains("another app") == true && shortcuts.keys[.menu]?.mark == "⌃⌥H")
        KeyboardReach.shared.recorder?(try KeyChord(.escape).event(in: window))
        #expect(shortcuts.picking == nil && KeyboardReach.shared.recorder == nil)
        shortcuts.clear(.menu)
        #expect(taken.saved.isEmpty)
    }
}
}
