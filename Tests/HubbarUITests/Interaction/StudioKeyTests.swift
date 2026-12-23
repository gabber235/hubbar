import AppKit
import HubbarCore
import HubbarSample
import HubbarStage
@testable import HubbarUI
import SwiftUI
import Testing

extension KeyTests {
/// The whole studio with nothing but keys, each sent to the studio's own window. Nothing here is
/// ever on screen. What the app's event queue adds to this is played (Sources/HubbarLook/Plays).
@MainActor
struct StudioKeyTests {
    @MainActor private final class Keys {
        let stage: StudioStage
        let screen: Screen

        init(_ stage: StudioStage? = nil, width: Double = StudioStage.size.width) {
            let stage = stage ?? StudioStage(sources: Sample.live.sources)
            self.stage = stage
            let screen = stage.screen(size: CGSize(width: width, height: StudioStage.size.height), window: KeyedWindow.init(content:))
            screen.window.showFarAway()
            self.screen = screen
            KeyboardReach.shared.hide()
        }

        /// Sends the keys of `shortcut`, as a keyboard would.
        func press(_ shortcut: Shortcut) async throws { try await press(shortcut.chords[0]) }

        func press(_ chord: KeyChord) async throws {
            try send(chord)
            try await screen.settle()
        }

        func send(_ chord: KeyChord) throws {
            try screen.send(chord)
        }

        func type(_ text: String) async throws {
            for letter in text { try send(KeyChord(.character(letter), [])) }
            try await screen.settle()
        }

        func rightClick(_ id: String) async throws {
            let frame = try await screen.element(.id(id)).frame
            let event = try #require(NSEvent.mouseEvent(
                with: .rightMouseDown, location: CGPoint(x: frame.minX + 30, y: frame.maxY - 10), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: screen.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            _ = screen.window.contentView?.descendant(CanvasSurfaceView.self)?.handle(event)
            try await screen.settle()
        }

        /// What says it is picked.
        var picked: [String] { screen.root.all.filter(\.isSelected).compactMap(\.identifier) }
        var saysDone: String { screen.find("word")?.all.map(\.words).first { !$0.isEmpty } ?? "" }
    }

    /// Goes from source to budget to menu bar item, and picks that.
    private func pickItem(_ keys: Keys) async throws -> MenuBarEntry {
        try await keys.press(.find)
        try await keys.type("claude menu")
        try await keys.press(.close)
        for _ in 0 ..< 3 { try await keys.press(.goRight) }
        let item = try #require(keys.stage.layout.items.first { keys.picked == ["item:\($0.id)"] }, "picked \(keys.picked)")
        return item
    }

    // MARK: Going around

    @Test func theArrowsGoFromBoxToBox() async throws {
        let keys = Keys()
        for (shortcut, box) in [
            (Shortcut.goRight, "source:hub"), (.goRight, "pool:claude"), (.goDown, "pool:claude-spare"), (.goLeft, "source:antigravity"), (.goUp, "source:hub"),
        ] {
            try await keys.press(shortcut)
            #expect(keys.picked == [box], "after \(shortcut)")
        }
        #expect(!keys.screen.shows("editor"))
    }

    /// Tab goes into a card and through its blocks, and back out.
    @Test func tabStepsThroughTheBlocksOfACard() async throws {
        let keys = Keys()
        let item = try await pickItem(keys)
        let blocks = (item.menuBar + item.columns.flatMap(\.blocks)).map { "block:\($0.id)" }
        try await keys.press(.stepIn)
        #expect(keys.picked == [blocks[0]])
        try await keys.press(.stepIn)
        #expect(keys.picked == [blocks[1]])
        try await keys.press(.stepOut)
        try await keys.press(.stepOut)
        #expect(keys.picked == ["item:\(item.id)"])
    }

    /// Return opens a box with the keyboard in its editor, and Escape goes back one step at a time.
    @Test func returnOpensAndEscapeGoesBackAStep() async throws {
        let keys = Keys()
        try await keys.press(.goRight)
        try await keys.press(.open)
        #expect(keys.screen.shows("editor"))
        #expect(KeyboardReach.holdsControl(in: keys.screen.window) || Shortcut.isTyping(in: keys.screen.window))
        for _ in 0 ..< 20 where Shortcut.isTyping(in: keys.screen.window) { try await keys.press(.stepIn) }
        try #require(!Shortcut.isTyping(in: keys.screen.window), "after 20 Tabs the keyboard is still in \(String(describing: keys.screen.window.firstResponder))")
        try await keys.press(.close)
        #expect(!keys.screen.shows("editor"))
        #expect(keys.picked == ["source:hub"])
        try await keys.press(.close)
        #expect(keys.picked.isEmpty)
    }

    /// Keys typed right after the shortcut land in the name, whether or not it is drawn yet.
    @Test func renamingTakesTheKeysTypedAtOnce() async throws {
        let keys = Keys()
        try await keys.press(.goRight)
        try await keys.press(.goRight)
        try keys.send(Shortcut.rename.chords[0])
        for letter in "Work" { try keys.send(KeyChord(.character(letter), [])) }
        try keys.send(KeyChord(.enter))
        try await keys.screen.settle()
        #expect(keys.stage.budgets[0].name == "Work")
    }

    /// A menu row shown in the studio opens there, whether the studio was open or not, and once.
    @Test(arguments: [true, false]) func whatAMenuAsksForOpens(studioIsOpen: Bool) async throws {
        let stage = StudioStage()
        if !studioIsOpen { stage.goingTo = .pool("claude-spare") }
        let keys = Keys(stage)
        try await keys.screen.settle()
        if studioIsOpen { stage.goingTo = .pool("claude-spare") }
        try await keys.screen.settle()
        #expect(keys.picked.contains("pool:claude-spare"))
        #expect(keys.screen.find("pool:claude-spare")?.first(.words("Alerts")) != nil)
        #expect(stage.goingTo == nil)
    }

    // MARK: Picking several

    @Test func shiftAndTheArrowsPickMore() async throws {
        let keys = Keys()
        try await keys.press(.goRight)
        try await keys.press(.pickDown)
        #expect(Set(keys.picked) == ["source:hub", "source:antigravity"])
        try await keys.press(.pickUp)
        try await keys.press(.pickRight)
        #expect(Set(keys.picked).isSuperset(of: ["source:hub", "source:antigravity"]))
        #expect(keys.picked.count > 2)
        try await keys.press(.pickLeft)
        #expect(!keys.screen.shows("editor"))
    }

    @Test func everythingIsPickedAndMovesAsOne() async throws {
        let keys = Keys()
        try await keys.press(.pickAll)
        let boxes = keys.stage.sources!.count + keys.stage.content.pools.count + keys.stage.layout.items.count + keys.stage.layout.hoverPanels.count
        #expect(keys.picked.count == boxes)
        let before = keys.stage.layout.canvas.positions
        try await keys.press(.moveRight)
        for (id, spot) in keys.stage.layout.canvas.positions { #expect(spot.x == before[id]!.x + 24 && spot.y == before[id]!.y) }
        try await keys.press(.undo)
        #expect(keys.stage.layout.canvas.positions == before)
        #expect(keys.saysDone.hasPrefix("Undone: Moved"))
    }

    // MARK: Changing

    @Test func optionAndTheArrowsMoveABox() async throws {
        let keys = Keys()
        try await keys.press(.goRight)
        let start = keys.stage.layout.canvas.positions["source:hub"]!
        for (shortcut, x, y) in [(Shortcut.moveUp, 0.0, -24.0), (.moveLeft, -24, -24), (.moveDown, -24, 0), (.moveRight, 0, 0)] {
            try await keys.press(shortcut)
            #expect(keys.stage.layout.canvas.positions["source:hub"] == CanvasPoint(x: start.x + x, y: start.y + y), "after \(shortcut)")
        }
    }

    @Test func aBlockIsMovedCopiedAndRemoved() async throws {
        let keys = Keys()
        let id = try await pickItem(keys).id
        func column() -> [Block] { keys.stage.layout.items.first { $0.id == id }!.columns[0].blocks }
        let strip = keys.stage.layout.items.first { $0.id == id }!.menuBar.count
        for _ in 0 ... strip { try await keys.press(.stepIn) }
        let before = column()
        #expect(keys.picked == ["block:\(before[0].id)"])

        try await keys.press(.moveDown)
        #expect(column().map(\.id).prefix(2) == [before[1].id, before[0].id])
        try await keys.press(.moveUp)
        #expect(column() == before)

        try await keys.press(.duplicate)
        #expect(column().count == before.count + 1)
        #expect(column()[1].shows == before[0].shows && column()[1].id != before[0].id)
        #expect(keys.picked == ["block:\(column()[1].id)"])

        try await keys.press(.delete)
        #expect(column() == before)
        #expect(keys.saysDone == "Removed a block")
        // The next one is picked, so a second Delete goes on from there.
        #expect(keys.picked == ["block:\(before[1].id)"])

        try await keys.press(.cut)
        #expect(column().count == before.count - 1)
        try await keys.press(.paste)
        #expect(column().count == before.count)
        try await keys.press(.undo)
        try await keys.press(.undo)
        #expect(column() == before)
        try await keys.press(.redo)
        #expect(column().count == before.count - 1)
    }

    @Test func aCopiedMenuBarItemIsPutDownBesideIt() async throws {
        let keys = Keys()
        let item = try await pickItem(keys)
        try await keys.press(.copy)
        #expect(keys.saysDone == "Copied")
        try await keys.press(.paste)
        let copy = try #require(keys.stage.layout.items.last)
        #expect(copy.name == "\(item.name) copy" && copy.id != item.id)
        #expect(keys.picked == ["item:\(copy.id)"])
        // No two blocks share an id, or an edit to one would change both.
        let ids = keys.stage.layout.items.flatMap { $0.menuBar + $0.columns.flatMap(\.blocks) }.map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    /// Copying a source says why it can't be, instead of nothing.
    @Test func aSourceIsRemovedAndComesBackButIsNeverCopied() async throws {
        let keys = Keys()
        let sources = keys.stage.sources
        try await keys.press(.goRight)
        try await keys.press(.copy)
        #expect(keys.screen.texts.contains { $0.contains("A source can't be copied") })
        try await keys.press(.delete)
        #expect(keys.stage.sources?.contains { $0.id == "hub" } == false)
        #expect(keys.saysDone.hasPrefix("Removed"))
        try await keys.press(.undo)
        #expect(keys.stage.sources == sources)
    }

    @Test func theLastMenuBarItemSaysWhyItStays() async throws {
        let keys = Keys()
        keys.stage.layout.items.removeLast(keys.stage.layout.items.count - 1)
        _ = try await pickItem(keys)
        try await keys.press(.delete)
        #expect(keys.stage.layout.items.count == 1)
        #expect(keys.screen.texts.contains { $0.contains("needs one menu bar item") })
        // It offers what it asks for, and the keyboard goes along.
        try await keys.screen.press(.words("Add a menu bar item"), inside: "notice")
        try await keys.press(.open)
        #expect(keys.stage.layout.items.count == 2)
    }

    /// The first start: Tab to a starting point, Return, and the source it made is open.
    @Test func anEmptyStudioIsSetUpWithKeys() async throws {
        let keys = Keys(StudioStage(layout: .standard, budgets: [], sources: []))
        try await keys.press(.stepIn)
        try await keys.press(.open)
        #expect(keys.stage.sources?.map(\.kind) == [.cliProxy])
        #expect(keys.screen.shows("editor"))
    }

    /// Starting empty leads on to what can be added.
    @Test func anEmptyStartOpensTheAddMenu() async throws {
        let keys = Keys(StudioStage(layout: .standard, budgets: [], sources: []))
        for _ in 0 ..< 4 { try await keys.press(.stepIn) }
        try await keys.press(.open)
        #expect(keys.screen.shows("add-menu"))
    }

    /// Each thing has its own right click menu, and what a line in it does is one step to undo.
    @Test func everyRightClickMenuActsOnWhatItIsOver() async throws {
        var layout = Sample.studioLayout
        let area = layout.canvas.addArea(around: 40, 680, width: 240, height: 100)
        let note = layout.canvas.addNote(centeredOn: CanvasPoint(x: 480, y: 660))
        let keys = Keys(StudioStage(layout: layout, sources: Sample.live.sources)), stage = keys.stage
        let block = try #require(layout.items.first?.columns.first?.blocks.first?.id)
        let real = StudioMenu.show
        defer { StudioMenu.show = real }
        var open: NSMenu?
        StudioMenu.show = { menu, _, _ in open = menu }
        for (id, line) in [
            ("source:hub", "Turn off"), ("source:hub", "Remove"), ("pool:claude", "Duplicate"), ("pool:claude", "Remove"), ("item:main", "Add a column"),
            ("item:main", "Duplicate"), ("block:\(block)", "Move down"), ("block:\(block)", "Remove"), ("area:\(area)", "Remove"), ("note:\(note)", "Duplicate"),
        ] {
            let before = (stage.layout, stage.budgets, stage.sources)
            try await keys.rightClick(id)
            let menu = try #require(open, "no menu over \(id)")
            open = nil
            let index = menu.indexOfItem(withTitle: line)
            try #require(index >= 0, "\(id) has \(menu.items.map(\.title))")
            menu.performActionForItem(at: index)
            try await keys.screen.settle()
            #expect((stage.layout, stage.budgets, stage.sources) != before, "\(line) on \(id) did nothing")
            try await keys.press(.undo)
            #expect((stage.layout, stage.budgets, stage.sources) == before, "one undo does not take back \(line) on \(id)")
            if line == "Remove" { #expect(keys.picked == [id], "what came back is not picked: \(id), but \(keys.picked)") }
        }
    }

    /// The menu over a column's title is about the column, not the whole card.
    @Test func aRightClickOnAColumnActsOnTheColumn() async throws {
        var layout = Sample.studioLayout
        let added = layout.addColumn(to: "main")
        let made = try #require(added)
        let keys = Keys(StudioStage(layout: layout, sources: Sample.live.sources))
        func columns() -> [String] { keys.stage.layout.items.first { $0.id == "main" }!.columns.map(\.id) }
        let start = columns()
        let real = StudioMenu.show
        defer { StudioMenu.show = real }
        var open: NSMenu?
        StudioMenu.show = { menu, _, _ in open = menu }
        for (line, after) in [
            ("Move left", start.dropLast(2) + [made, start[start.count - 2]]),
            ("Remove column", start.dropLast()),
        ] {
            try await keys.rightClick("column:\(start.count - 1)")
            let menu = try #require(open)
            open = nil
            #expect(menu.item(withTitle: "Move right")?.isEnabled == false, "the last column has nothing to its right")
            let index = menu.indexOfItem(withTitle: line)
            try #require(index >= 0, "the column has \(menu.items.map(\.title))")
            menu.performActionForItem(at: index)
            try await keys.screen.settle()
            #expect(columns() == Array(after), "after \(line)")
            try await keys.press(.undo)
            #expect(columns() == start, "one undo does not take back \(line)")
        }
    }

    /// Option and the arrows take a block to the column beside it and back, and stop at the edge.
    @Test func aBlockMovesToTheColumnBesideIt() async throws {
        var layout = Sample.studioLayout
        let block = Block(each: .machine)
        layout.items[0].columns = [MenuColumn(id: "one", blocks: [block]), MenuColumn(id: "two")]
        layout.items[0].presentation = .columns
        let keys = Keys(StudioStage(layout: layout, sources: Sample.live.sources))
        func places() -> [[String]] { keys.stage.layout.items[0].columns.map { $0.blocks.map(\.id) } }
        try await keys.press(.find)
        try await keys.type(layout.items[0].name)
        try await keys.press(.close)
        for _ in 0 ..< 20 where keys.picked != ["block:\(block.id)"] { try await keys.press(.stepIn) }
        try #require(keys.picked == ["block:\(block.id)"])
        for (shortcut, expected) in [(Shortcut.moveLeft, [[block.id], []]), (.moveRight, [[], [block.id]]), (.moveRight, [[], [block.id]]), (.moveLeft, [[block.id], []])] {
            try await keys.press(shortcut)
            #expect(places() == expected, "after \(shortcut)")
            #expect(keys.picked == ["block:\(block.id)"], "the block is still picked")
        }
    }

    /// What a block can show too is in a menu, which opens with Return like any button is pressed.
    @Test func aBlockShowsMoreWithKeysAlone() async throws {
        let keys = Keys(), window = keys.screen.window
        let item = try await pickItem(keys)
        let real = StudioMenu.show
        defer { StudioMenu.show = real }
        var open: NSMenu?
        StudioMenu.show = { menu, _, _ in open = menu }
        for _ in 0 ... item.menuBar.count { try await keys.press(.stepIn) }
        try await keys.press(.open)
        let button = try await keys.screen.element(.words("Show more")).frame
        func isThere() -> Bool {
            guard let view = window.firstResponder as? NSView else { return false }
            let frame = view.convert(view.bounds, to: nil)
            return abs(frame.midX - button.midX) < 4 && abs(frame.midY - button.midY) < 4
        }
        for _ in 0 ..< 40 where !isThere() { try await keys.press(.stepIn) }
        try #require(isThere(), "Tab never gets to Show more")
        func shown() -> Int { keys.stage.layout.items.first { $0.id == item.id }!.columns[0].blocks[0].shows.count }
        let before = shown()
        try await keys.press(.open)
        let menu = try #require(open)
        menu.performActionForItem(at: 0)
        try await keys.screen.settle()
        #expect(shown() == before + 1)
    }

    @Test func linkingAndUnlinkingNeedNoMouse() async throws {
        let keys = Keys()
        keys.stage.budgets.append(Config.Budget(id: "work", name: "Work", steps: [.accounts([])]))
        try await keys.press(.goRight)
        try await keys.press(.goRight)
        #expect(keys.picked == ["pool:claude"])
        try await keys.press(.link)
        try await keys.type("work")
        try await keys.press(.open)
        func linked() -> Bool { keys.stage.budgets.contains { $0.steps.contains(.budget("work")) || ($0.id == "work" && $0.steps.contains(.budget("claude"))) } }
        #expect(linked())
        #expect(keys.saysDone.hasPrefix("Linked"))
        try await keys.press(.link)
        try await keys.type("work")
        try await keys.press(.open)
        #expect(!linked())
        #expect(keys.saysDone.hasPrefix("Unlinked"))
    }

    // MARK: Making

    @Test func anAreaIsMadeNamedAndSized() async throws {
        let keys = Keys()
        try await keys.press(.goRight)
        try await keys.press(.pickDown)
        try keys.send(Shortcut.area.chords[0])
        for letter in "Work" { try keys.send(KeyChord(.character(letter), [])) }
        try await keys.press(KeyChord(.enter))
        let area = try #require(keys.stage.layout.canvas.areas.last)
        #expect(area.title == "Work")
        #expect(keys.picked == ["area:\(area.id)"])
        for (shortcut, width, height) in [(Shortcut.growRight, 24.0, 0.0), (.growDown, 24, 24), (.growLeft, 0, 24), (.growUp, 0, 0)] {
            try await keys.press(shortcut)
            let now = try #require(keys.stage.layout.canvas.areas.last)
            #expect(now.width == area.width + width && now.height == area.height + height, "after \(shortcut)")
        }
    }

    // MARK: With a pointer

    /// What the keys open is there for a pointer too. A press through accessibility reaches a control
    /// that lies under something; a click does not.
    @Test func whatTheKeysOpenTakesClicks() async throws {
        let keys = Keys(), screen = keys.screen
        func click(_ query: Query, inside container: Query? = nil) async throws {
            let frame = try await screen.element(query, inside: container).frame
            try screen.click(CGPoint(x: frame.midX, y: frame.midY))
            try await screen.settle()
        }
        /// For a click that did nothing: whether its element still shows, and what lies on top there.
        func whatIsThere(_ query: Query) -> String {
            guard let frame = screen.find(query)?.frame else { return "\(query) is gone" }
            let top = screen.window.contentView?.hitTest(CGPoint(x: frame.midX, y: frame.midY))
            return "\(query) is still at \(frame) under \(String(describing: top)), the keyboard is in \(String(describing: screen.window.firstResponder))"
        }
        try await keys.press(.add)
        try await click("row:Budget", inside: "add-menu")
        #expect(keys.stage.budgets.count == 3)
        try await keys.press(.undo)
        try await click(.words("Redo"), inside: "word")
        #expect(keys.stage.budgets.count == 3)
        try await keys.press(.undo)

        try await keys.press(.shortcuts)
        try await click(.words("Close"), inside: "shortcuts")
        #expect(!screen.shows("shortcuts"))

        // A click in the name being typed keeps it open, and the letters go on.
        try await keys.press(.goRight)
        try await keys.press(.area)
        let area = try #require(keys.stage.layout.canvas.areas.last)
        try await keys.type("Wo")
        let title = try await screen.element(.id("area:\(area.id)")).frame
        try screen.click(CGPoint(x: title.maxX - 14, y: title.midY))
        try await screen.settle()
        try await keys.type("rk")
        try await keys.press(KeyChord(.enter))
        #expect(keys.stage.layout.canvas.areas.last?.title == "Work")

        try await keys.press(.add)
        try await click("row:Note", inside: "add-menu")
        let note = try #require(keys.stage.layout.canvas.notes.last, "\(whatIsThere("row:Note"))")
        try await keys.type("Pl")
        let paper = try await screen.element(.id("note:\(note.id)")).frame
        try screen.click(CGPoint(x: paper.midX, y: paper.midY))
        try await screen.settle()
        try await keys.type("an")
        try await keys.press(.close)
        #expect(keys.stage.layout.canvas.notes.last?.text == "Plan")
    }

    /// The small buttons in a step of an open budget, which lie in a frame in a card.
    @Test func aBudgetsStepTakesClicks() async throws {
        let keys = Keys()
        keys.stage.goingTo = .pool("claude")
        let button = try await keys.screen.element(.words("Remove this step"))
        try await keys.screen.settle()
        let before = keys.stage.budgets
        try keys.screen.click(CGPoint(x: button.frame.midX, y: button.frame.midY))
        try await keys.screen.settle()
        #expect(keys.stage.budgets != before)
    }

    /// The Add menu opens on its first row; the arrows go down it and Return makes the thing.
    @Test func theAddMenuNeedsNoMouse() async throws {
        let keys = Keys()
        try await keys.press(.add)
        #expect(keys.screen.shows("add-menu"))
        try await keys.press(.goDown)
        try await keys.press(.open)
        #expect(!keys.screen.shows("add-menu"))
        #expect(keys.stage.budgets.count == 3, "budgets \(keys.stage.budgets.map(\.name)), items \(keys.stage.layout.items.count)")
    }

    /// Source asks which kind next, and the keyboard goes along to the first of those.
    @Test func aSourceIsAddedWithReturnAlone() async throws {
        let keys = Keys()
        let before = keys.stage.content.sources.count
        for shortcut in [Shortcut.add, .open, .open] { try await keys.press(shortcut) }
        #expect(!keys.screen.shows("add-menu"))
        #expect(keys.stage.content.sources.count == before + 1)
    }

    /// Find renames a saved view too: its name is there to change, also where the views are folded
    /// into a menu, and Escape leaves it.
    @Test(arguments: [1300.0, 760])
    func aSavedViewIsRenamedFromFind(width: Double) async throws {
        var layout = Sample.studioLayout
        _ = layout.canvas.saveView(CanvasCamera(x: 0, y: 0, zoom: 1))
        let old = try #require(layout.canvas.views.first?.name)
        let keys = Keys(StudioStage(layout: layout), width: width)
        for (ending, name) in [(Shortcut.close, old), (.open, old + " too")] {
            try await keys.press(.find)
            try await keys.type("rename view")
            try await keys.press(.open)
            try await keys.press(KeyChord(.right, []))
            try await keys.type(" too")
            try await keys.press(ending)
            #expect(keys.stage.layout.canvas.views.first?.name == name)
        }
    }

    @Test func aBlockIsFoundAndAddedWithKeys() async throws {
        let keys = Keys()
        let id = try await pickItem(keys).id
        func column() -> [Block] { keys.stage.layout.items.first { $0.id == id }!.columns[0].blocks }
        let before = column().count
        try await keys.press(.addBlock)
        try await keys.type("disk")
        try await keys.press(.open)
        #expect(column().count == before + 1)
        try await keys.press(.close)
        try await keys.press(.close)
        #expect(!keys.screen.shows("palette"))
    }

    @Test func arrangingIsOneStep() async throws {
        let keys = Keys()
        let before = keys.stage.layout.canvas.positions
        try await keys.press(.arrange)
        #expect(keys.stage.layout.canvas.positions != before)
        #expect(keys.saysDone.hasPrefix("Arranged"))
        try await keys.press(.undo)
        #expect(keys.stage.layout.canvas.positions == before)
    }

    @Test func aNoteTakesTheKeysTypedAtOnce() async throws {
        let keys = Keys()
        try await keys.press(.find)
        try await keys.type("add a note")
        try keys.send(KeyChord(.enter))
        for letter in "Plan" { try keys.send(KeyChord(.character(letter), [])) }
        try await keys.press(.close)
        #expect(keys.stage.layout.canvas.notes.map(\.text) == ["Plan"])
    }

    /// "Fix it" on a failing source opens it with the keyboard where the mistake most likely is.
    @Test(arguments: [("Can't find hub.test. Check the address.", false), ("The hub refused the management key. Paste it again in the editor.", true)])
    func fixingASourceStartsAtWhatIsWrong(_ message: String, isKey: Bool) async throws {
        let stage = StudioStage(sources: Sample.live.sources)
        stage.health = ["hub": .failed(message)]
        let keys = Keys(stage)
        try await keys.screen.press(.words("Fix it"), inside: "source:hub")
        let text = try #require(keys.screen.window.firstResponder as? NSTextView)
        #expect((text.delegate is NSSecureTextField) == isKey)
        #expect((text.delegate as? NSTextField)?.placeholderString == (isKey ? "Kept in the Keychain" : "https://hub.example.net"))
        try await keys.screen.press(.words("Try again"), inside: "source:hub")
        #expect(stage.refreshes == 1)
    }

    // MARK: Looking

    @Test func findShortcutsAndRefreshOpenAndClose() async throws {
        let keys = Keys()
        try await keys.press(.shortcuts)
        #expect(keys.screen.shows("shortcuts"))
        #expect(keys.screen.texts.contains { $0.contains("Put in an area") })
        try await keys.press(.close)
        #expect(!keys.screen.shows("shortcuts"))
        try await keys.press(.refresh)
        #expect(keys.stage.refreshes == 1)
        for chord in Shortcut.find.chords {
            try await keys.press(chord)
            #expect(keys.screen.shows("find"))
            try await keys.press(.close)
            #expect(!keys.screen.shows("find"))
        }
    }

    @Test func theZoomKeysChangeWhatIsInView() async throws {
        let keys = Keys()
        try await keys.press(.goRight)
        func width() -> CGFloat { keys.screen.find("source:hub")?.frame.width ?? 0 }
        try await keys.press(.fullSize)
        let full = width()
        try await keys.press(.zoomOut)
        #expect(width() < full)
        try await keys.press(.zoomIn)
        #expect(abs(width() - full) < 1)
        try await keys.press(.everything)
        let everything = width()
        #expect(everything < full)
        try await keys.press(.selection)
        #expect(width() > everything)
    }
}
}

/// The table of shortcuts itself.
@MainActor
struct ShortcutTableTests {
    /// Every key means one thing, and the press of it is read as that.
    @Test func everyKeyIsReadAsItsOwnShortcut() throws {
        let window = QuietWindow(content: NSView())
        for shortcut in Shortcut.allCases {
            for chord in shortcut.chords { #expect(Shortcut.pressed(try chord.event(in: window), at: shortcut.place) == shortcut, "\(chord.mark)") }
        }
    }

    /// The overview lists every shortcut once, so none can be added without being shown.
    @Test func theOverviewListsEveryShortcutOnce() {
        let listed = Shortcut.groups.flatMap(\.lines).flatMap(\.shortcuts)
        #expect(listed.count == Shortcut.allCases.count)
        #expect(Set(listed) == Set(Shortcut.allCases))
    }

    @Test func lettersWithoutCommandAreNoShortcut() throws {
        let window = QuietWindow(content: NSView())
        for letter in "abcdefghijklmnopqrstuvwxyz0123456789+-=" {
            #expect(Shortcut.pressed(try KeyChord(.character(letter), []).event(in: window), at: .studio) == nil)
        }
        for (key, held) in [(KeyChord.Key.character("z"), KeyChord.Held([.command, .option])), (.escape, .command), (.delete, .command), (.character("n"), [.command, .shift])] {
            #expect(Shortcut.pressed(try KeyChord(key, held).event(in: window), at: .studio) == nil)
        }
    }

    /// A text being typed in keeps every key but the ones for Find and to close it.
    @Test func aFieldKeepsItsKeys() throws {
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        let window = QuietWindow(content: text)
        window.makeFirstResponder(text)
        for shortcut in Shortcut.allCases where shortcut.place == .studio {
            for chord in shortcut.chords { #expect(Shortcut.pressed(try chord.event(in: window), in: window, at: .studio) == ([.find, .close].contains(shortcut) ? shortcut : nil)) }
        }
        // While a letter is being put together, as in Japanese, Escape is for that.
        text.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 0, length: 0))
        #expect(Shortcut.pressed(try Shortcut.close.chords[0].event(in: window), in: window, at: .studio) == nil)
    }

    /// On a French keyboard the digits need Shift and the question mark too.
    @Test func otherKeyboardsReachTheSameShortcuts() throws {
        let window = QuietWindow(content: NSView())
        func press(_ typed: String, _ plain: String, _ code: UInt16, _ held: NSEvent.ModifierFlags) throws -> Shortcut? {
            Shortcut.pressed(try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: held, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: typed, charactersIgnoringModifiers: plain, isARepeat: false, keyCode: code
            )), at: .studio)
        }
        #expect(try press("&", "&", 18, .command) == .everything)
        #expect(try press("à", "à", 29, .command) == .fullSize)
        #expect(try press("?", "?", 46, .shift) == .shortcuts)
        // Where the A is on a French keyboard, which types it with the key of a Q.
        #expect(try press("a", "a", 12, .command) == .pickAll)
    }
}
