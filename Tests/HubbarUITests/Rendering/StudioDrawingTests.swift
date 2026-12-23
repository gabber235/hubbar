import Foundation
@testable import HubbarCore
import HubbarSample
import HubbarStage
@testable import HubbarUI
import SwiftUI
import Testing

/// The studio says what it should in each state. The look tool's stills show how these states
/// look; this says what must be in them.
@MainActor
struct StudioDrawingTests {
    let content: MenuContent
    let layout: HubbarCore.Layout
    let budgets = [
        Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["a"]), .budget("agy")]),
        Config.Budget(id: "agy", name: "Gemini", steps: [.accounts(["antigravity:gemini-models"])]),
    ]

    init() {
        var layout = Sample.small.layout
        layout.items[0].columns[0].blocks.append(Block(.cpu, about: .machine("mac-studio")))
        layout.canvas.areas = [CanvasArea(id: "coding", title: "Coding", x: 20, y: 20, width: 320, height: 300, tint: .orange)]
        layout.canvas.notes = [CanvasNote(id: "plan", text: "Plan\nClaude first", x: 400, y: 600), CanvasNote(id: "blank", x: 700, y: 600)]
        layout.canvas.views = [CanvasView(id: "v1", name: "View 1", camera: CanvasCamera(x: 0, y: 0, zoom: 0.68))]
        self.layout = layout
        content = Sample.small.with(layout)
    }

    @Test func theCanvasShowsEveryBoxAreaNoteAndView() async throws {
        let screen = try await draw(
            InfiniteCanvasStudio(layout: .constant(layout), content: content, configuredBudgets: budgets), 1100, 760,
            says: ["CLIProxy Hub", "Mac Studio", "Coding", "Claude first", "View 1"]
        )
        for node in ["source:hub", "source:mac-studio", "source:openrouter", "pool:claude", "pool:agy", "item:main", "hover:pool-default", "area:coding", "note:plan", "note:blank"] {
            #expect(screen.shows(.id(node)), "\(node)")
        }
        #expect(!screen.shows("editor"))
    }

    @Test(arguments: [
        (StudioSelection.source("hub"), "Management key"), (.source("mac-studio"), "Tell me above"), (.source("openrouter"), "Add money you paid in"),
        (.menuItem("main"), "Pointing at a row opens"), (.hoverPanel("pool-default"), "Opens over"),
    ]) func selectingABoxOpensItsSettings(_ selection: StudioSelection, says words: String) async throws {
        let screen = try await draw(
            InfiniteCanvasStudio(layout: .constant(layout), content: content, configuredBudgets: budgets, selection: selection), 1100, 760, says: [words]
        )
        #expect(screen.shows("editor"))
    }

    /// A block opens its settings beside the box that holds it: a menu bar item or a hover panel.
    @Test func selectingABlockOpensItsSettings() async throws {
        let blocks = [layout.items[0].menuBar.first, layout.hoverPanels[0].blocks.first]
        for block in blocks {
            let id = try #require(block?.id)
            let screen = try await draw(InfiniteCanvasStudio(layout: .constant(layout), content: content, configuredBudgets: budgets, selection: .block(id)), 1100, 760, says: [])
            _ = try await screen.element("editor")
        }
    }

    /// Zoomed out, an editor still shows at nearly its own size.
    @Test func anEditorStaysReadableOnACanvasZoomedOut() async throws {
        let screen = try await draw(
            InfiniteCanvasStudio(layout: .constant(layout), content: content, configuredBudgets: budgets, selection: .source("hub")), 1100, 760, says: []
        )
        let editor = try await screen.element("editor")
        #expect(editor.frame.width >= 300, "\(editor.frame)")
    }

    /// In the smallest window the fields scroll, and Save stays in view under them.
    @Test func saveStaysInViewInASmallWindow() async throws {
        let screen = try await draw(
            InfiniteCanvasStudio(layout: .constant(layout), content: content, configuredBudgets: budgets, selection: .source("openrouter")), 760, 520, says: []
        )
        let editor = try await screen.element("editor").frame, save = try await screen.element(.words("Save source")).frame, dock = try await screen.element("dock").frame
        #expect(editor.contains(save) && save.minY > dock.maxY, "\(save) in \(editor), over \(dock)")
    }

    /// Where the dock is too wide for the window, the places to go fold into one menu.
    @Test(arguments: [(CGFloat(1100), false), (640, true)])
    func theDockFoldsWhereItDoesNotFit(_ width: CGFloat, folds: Bool) async throws {
        let screen = try await draw(InfiniteCanvasStudio(layout: .constant(layout), content: content, configuredBudgets: budgets), width, 520, says: ["Add", "Find"])
        try await eventually("the dock folds: \(folds)") { screen.shows(.words("Everything")) != folds }
        let dock = try await screen.element("dock").frame
        #expect(dock.minX >= 0 && dock.maxX <= width, "\(dock)")
    }

    @Observable final class LiveStudio {
        var layout: HubbarCore.Layout
        var width: CGFloat = 1100

        init(_ layout: HubbarCore.Layout) { self.layout = layout }
    }

    struct LiveStudioView: View {
        @Bindable var live: LiveStudio
        let content: MenuContent

        var body: some View {
            InfiniteCanvasStudio(layout: $live.layout, content: content).frame(width: live.width, height: 520)
        }
    }

    /// The dock folds and unfolds as its window does, also after its views got other names that take
    /// exactly as much room, which moves nothing.
    @Test func theDockFoldsAgainAfterItsViewsAreRenamed() async throws {
        var layout = layout
        layout.canvas.views = ["Mornings", "Deep work"].map { CanvasView(id: $0, name: $0, camera: CanvasCamera(x: 0, y: 0, zoom: 0.68)) }
        let live = LiveStudio(layout)
        let screen = Screen(LiveStudioView(live: live, content: content), size: CGSize(width: 1100, height: 520))
        func folds(_ folds: Bool, at width: CGFloat) async throws {
            live.width = width
            try await eventually("at \(width) the dock folds: \(folds)") { screen.shows(.words("Everything")) != folds }
            try await screen.settle()
            #expect(screen.shows(.words("Everything")) != folds)
        }
        try await folds(false, at: 1100)
        let before = try await screen.element("dock").frame.width

        live.layout.canvas.views[0].name = "Deep work"
        live.layout.canvas.views[1].name = "Mornings"
        try await screen.settle()
        #expect(try await screen.element("dock").frame.width == before)

        try await folds(true, at: 640)
        try await folds(false, at: 1100)
        // Renamed while folded, so nothing knows how wide the whole dock is now.
        try await folds(true, at: 640)
        live.layout.canvas.views[0].name = "Mornings"
        live.layout.canvas.views[1].name = "Deep work"
        try await folds(true, at: 640)
        try await folds(false, at: 1100)
    }

    /// The studio opens with the tall menu card whole, clear of the dock.
    @Test func theOpeningViewKeepsTheMenuClearOfTheDock() async throws {
        let menu = CGRect(x: 60, y: 60, width: 400, height: 1000)
        let camera = StudioCamera()
        camera.size = CGSize(width: 1200, height: 752)
        #expect(camera.open(on: menu.union(CGRect(x: 60, y: 60, width: 2400, height: 200))))
        let end = camera.viewport.screenPoint(for: CanvasPoint(x: menu.minX, y: menu.maxY))
        #expect(end.y <= camera.room.height, "\(end.y) in \(camera.room.height)")
    }

    /// A long name takes a second line, so more of it can be read.
    @Test func aLongNameTakesTwoLines() {
        func height(_ name: String) -> CGFloat {
            size(of: CardHeader(.letters("AB"), name, caption: Text("Hub"), open: {}).frame(width: 216), offered: CGSize(width: 216, height: 200)).height
        }
        #expect(height("The shared hub in the office cupboard") > height("Hub") + 10)
    }

    /// Not knowing yet is no bad news: credits that pay next leave a budget still learning, also
    /// when its first step runs out.
    @Test func aBudgetStillLearningIsNotRed() {
        let budget = Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["a"]), .credits("openrouter")])
        var content = content
        content.pools = Pool.resolve(budgets: [budget], accounts: content.accounts)
        content.outlooks = ["claude": PoolOutlook(pool: "claude", runOutChance: 0.9, runsOutAt: content.now.addingTimeInterval(86_400), spareAtReset: [:])]
        #expect(content.answer(content.pools[0]) == "learning")
        #expect(content.answerTone(content.pools[0]) == .quiet)
        let row = Block(each: .budget).uses(on: .menu).flatMap { $0.readings(of: content.pools[0], content) }.first { $0.row == "learning" }
        #expect(row?.tone == .quiet, "the same in a menu's list")
    }

    /// A menu bar item about every budget is longer than its choice's tile, and must end in it.
    @Test func aLongMenuBarPreviewStaysInItsTile() throws {
        let block = Block(each: .budget)
        let tile = CGSize(width: 120, height: 40)
        let screen = Screen(
            TilePreview(block: block, surface: .menuBar, content: Sample.live)
                .frame(width: tile.width, height: tile.height).padding(.trailing, 280),
            size: CGSize(width: 400, height: tile.height)
        )
        let picture = try #require(NSBitmapImageRep(data: screen.picture()))
        let edge = Int(tile.width / 400 * CGFloat(picture.pixelsWide)) + 1
        func ink(_ columns: Range<Int>) -> Set<NSColor> {
            Set(columns.flatMap { x in (0 ..< picture.pixelsHigh).compactMap { picture.colorAt(x: x, y: $0) } })
        }
        #expect(ink(0 ..< edge).count > 1, "the preview draws")
        #expect(ink(edge ..< picture.pixelsWide).count == 1, "nothing is drawn past the tile")
    }

    /// Saved resets show nothing in a menu while there are none, so the studio says why.
    @Test func savedResetsSayWhenThereAreNone() async throws {
        var layout = layout
        let block = Block(id: "resets", .savedResets, about: .pool("claude"))
        layout.hoverPanels[0].blocks = [block]
        let screen = try await draw(
            InfiniteCanvasStudio(layout: .constant(layout), content: content, configuredBudgets: budgets, selection: .block("resets")), 1100, 760, says: ["None saved now"]
        )
        let editor = try await screen.element("editor")
        #expect(editor.all.contains { $0.words == "None saved now" })
    }

    @Test func aWireThatCantBeUnlinkedSaysWhy() async throws {
        let world = StudioWorld(sources: content.sources, accounts: content.accounts, inUsePoolID: "claude")
        let links = StudioLinks.links(in: StudioDocument(budgets: budgets, layout: layout), world: world)
        let free = try #require(links.first { $0.locked == nil })
        let locked = try #require(links.first { $0.locked != nil })
        try await draw(InfiniteCanvasStudio(layout: .constant(layout), content: content, configuredBudgets: budgets, selection: .link(free.id)), 1100, 760, says: ["Unlink"])
        try await draw(InfiniteCanvasStudio(layout: .constant(layout), content: content, configuredBudgets: budgets, selection: .link(locked.id)), 1100, 760, says: [#require(locked.locked)])
    }

    @Test func anAccountInNoBudgetOffersToMakeOne() async throws {
        var content = content
        let lone = Account(id: AccountID(rawValue: "c"), provider: .codex, label: "codex@example.com", status: .active, requestsServed: 0, recentRequests: [], sourceID: "hub")
        content.accounts.append(lone)
        content.pools.append(Pool(id: "c", name: "codex", accounts: [lone.id]))
        let actions = StudioActions(renamePool: { _, _, _ in }, replaceBudgets: { _ in nil }, reorderPools: { _ in })
        try await draw(InfiniteCanvasStudio(layout: .constant(layout), content: content, actions: actions, selection: .pool("c")), 1100, 760, says: ["codex", "Create budget"])
    }

    /// The library opens from the toolbar and from a plus line of the column being edited.
    @Test func theBlockLibraryShowsItsTiles() async throws {
        let column = SurfaceTarget.column(itemID: "main", columnID: layout.items[0].columns[0].id)
        let places: [StudioBlockPalettePlace] = [.toolbar, .plusLine(StudioBlockDrag.DropTarget(target: column, index: 1), anchor: CGPoint(x: 400, y: 300))]
        for place in places {
            let screen = try await draw(
                InfiniteCanvasStudio(layout: .constant(layout), content: content, configuredBudgets: budgets, activeTarget: column, palettePlace: place), 1100, 760, says: []
            )
            #expect(screen.shows("tile:budget pace"))
        }
    }

    /// Accounts used together, credits that run out, and a hand over to another budget.
    @Test func anOpenBudgetShowsItsStack() async throws {
        let stacks = [
            Config.Budget(id: "claude", name: "Claude", short: "CL", steps: [.accounts(["a", "antigravity:gemini-models"]), .credits("openrouter")], localLogs: true),
            Config.Budget(id: "empty", name: "Empty", steps: [.accounts([]), .budget("claude")]),
        ]
        var content = content
        content.pools = Pool.resolve(budgets: stacks, accounts: content.accounts)
        content.outlooks = [
            "claude": PoolOutlook(pool: "claude", runOutChance: 0.9, runsOutAt: content.now.addingTimeInterval(86_400 * 2), spareAtReset: [:]),
            "claude/2": PoolOutlook(pool: "claude/2", runOutChance: 0, runsOutAt: nil, spareAtReset: [Pool.creditsAccount("openrouter"): 30]),
        ]
        for (open, second) in [("claude", "OpenRouter"), ("empty", "Claude")] {
            let screen = try await draw(InfiniteCanvasStudio(layout: .constant(layout), content: content, configuredBudgets: stacks, selection: .pool(open)), 1100, 760, says: ["Add to the stack"])
            let step = try #require(screen.find("step:1"))
            #expect(step.all.contains { $0.words.contains(second) }, "\(step.all.map(\.words))")
        }
    }

    /// The menu card draws each column's title and topic, an open column menu, an empty column's
    /// hint, an empty menu bar, and the page tabs with their add button.
    @Test func aMenuCardShowsItsColumnsTheirOpenMenuAndItsPages() async throws {
        let content = Sample.small
        var entry = MenuBarEntry(id: "main", name: "Main", menuBar: [], columns: [
            MenuColumn(id: "budget", title: "Claude", blocks: [Block(.pace, about: .pool("claude"))]),
            MenuColumn(id: "machine", blocks: [Block(.cpu, about: .machine("mac-studio"))]),
            MenuColumn(id: "credit", blocks: [Block(.balance, about: .creditAccount("openrouter"))]),
            MenuColumn(id: "mixed", blocks: [Block(.pace, about: .pool("claude")), Block(.cpu, about: .machine("mac-studio"))]),
            MenuColumn(id: "empty"),
        ])
        let edits = MenuCardEdits(addColumn: {}, removeColumn: { _ in }, moveColumn: { _, _ in }, togglePresentation: {}, openLibrary: { _, _ in })
        let wire = WirePort(drag: CanvasDragHandler(changed: { _, _ in }, ended: {}))
        let callbacks = StudioDragCallbacks(changed: { _, _, _ in }, ended: { _, _, _ in })
        for presentation in MenuBarEntry.Presentation.allCases {
            entry.presentation = presentation
            for (menu, active) in [("budget", "empty"), ("empty", "budget")] {
                let card = MenuItemCanvasCard(
                    entry: entry,
                    content: content,
                    pick: .nothing,
                    click: { _ in },
                    activeTarget: .constant(.column(itemID: "main", columnID: active)),
                    drag: nil,
                    highlightedTarget: nil,
                    ghostHot: presentation == .columns,
                    dragCallbacks: callbacks,
                    rootSpace: "root",
                    portY: 40,
                    edit: edits,
                    wire: wire,
                    columnMenu: menu
                )
                try await draw(card.coordinateSpace(name: "root"), 2000, 800, says: ["Main", "Claude", "Add to the menu bar"] + (presentation == .columns ? ["Remove column", "72%", "$42.50"] : []))
            }
        }
    }
}
