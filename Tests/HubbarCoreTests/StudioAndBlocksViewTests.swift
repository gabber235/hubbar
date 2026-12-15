import AppKit
import Foundation
@testable import HubbarCore
@testable import HubbarUI
import SwiftUI
import Testing

@MainActor
struct StudioAndBlocksViewTests {
    let now = date("2026-12-05T08:31:00Z")

    func richContent() -> MenuContent {
        let a = Account(id: AccountID(rawValue: "a"), provider: .claude, label: "claude@example.com", status: .active, requestsServed: 100, recentRequests: [10], sourceID: "hub")
        let agy = Account(id: AccountID(rawValue: "antigravity:gemini-models"), provider: .antigravity, label: "Gemini Models", status: .active, requestsServed: 0, recentRequests: [], sourceID: "antigravity")
        let pools = Pool.resolve(budgets: [
            Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["a"]), .budget("agy")]),
            Config.Budget(id: "agy", name: "Gemini", steps: [.accounts(["antigravity:gemini-models"])]),
        ], accounts: [a, agy])

        let machine = MachineState(
            id: "mac-studio",
            name: "Mac Studio",
            snapshot: MachineSnapshot(
                hostname: "mac-studio",
                observedAt: now,
                uptimeSeconds: 86_400,
                cpuPercent: 72,
                cpuCores: 16,
                load1m: 4.5,
                memoryUsedBytes: 56_000_000_000,
                memoryTotalBytes: 68_719_476_736,
                topCPUProcesses: [
                    ProcessMetric(pid: 1, name: "swiftc", cpuPercent: 52, memoryBytes: 3_000_000_000, project: "hubbar", t3ThreadID: "t3-0f15ee4e"),
                ],
                t3Threads: [
                    ThreadResourceUsage(project: "hubbar", threadID: "t3-0f15ee4e", cpuPercent: 52, memoryBytes: 3_000_000_000, processCount: 2, topProcess: "swiftc"),
                ]
            ),
            history: [
                MachineSample(observedAt: now.addingTimeInterval(-600), cpuPercent: 40, memoryUsedBytes: 50_000_000_000, memoryTotalBytes: 68_719_476_736, load1m: 2.5),
                MachineSample(observedAt: now, cpuPercent: 72, memoryUsedBytes: 56_000_000_000, memoryTotalBytes: 68_719_476_736, load1m: 4.5),
            ]
        )

        let credit = CreditSnapshot(
            sourceID: "openrouter",
            provider: .openRouter,
            name: "OpenRouter",
            observedAt: now,
            remainingDollars: 42.5,
            totalPurchasedDollars: 100.0,
            spentTodayDollars: 5.0,
            spent30dDollars: 57.5,
            dailySpend: [
                CreditDaySpend(start: now.addingTimeInterval(-86_400), dollars: 6.0),
                CreditDaySpend(start: now, dollars: 5.0),
            ],
            breakdown: [
                CreditBreakdownItem(category: .model, label: "Claude Opus", dollars: 40.0),
                CreditBreakdownItem(category: .apiKey, label: "ci-key", dollars: 17.5),
            ],
            dailyBurnRate: 5.5,
            runwayDays: 7.7,
            runsOutAt: now.addingTimeInterval(7.7 * 86_400)
        )

        let sources: [SourceConfig] = [
            .cliProxy(id: "hub", name: "CLIProxy Hub", url: URL(string: "https://hub.example.net")!),
            .antigravity(id: "antigravity", name: "Antigravity"),
            SourceConfig(id: "mac-studio", kind: .machine, name: "Mac Studio", options: ["url": "http://localhost:9410"]),
            SourceConfig(id: "openrouter", kind: .cloudCredits, name: "OpenRouter", options: ["provider": "openrouter"]),
        ]

        return MenuContent(
            connection: .live,
            accounts: [a, agy],
            busy: a.id,
            quotas: [
                a.id: [QuotaWindow(length: .weekly, usedPercent: 25, resetsAt: now.addingTimeInterval(4 * 86_400))],
                agy.id: [QuotaWindow(length: .weekly, usedPercent: 10, resetsAt: now.addingTimeInterval(5 * 86_400))],
            ],
            plans: [a.id: "Max 20x", agy.id: "Antigravity"],
            now: now,
            pools: pools,
            outlooks: ["claude": PoolOutlook(pool: "claude", runOutChance: 0.1, runsOutAt: nil, spareAtReset: [a.id: 35])],
            stats: ["agy": PoolStats(pool: "agy", windowStart: now.addingTimeInterval(-86_400), spent: 10, spentToday: 2, models: [], pastDays: [], dollarsPerPercent: 1.0, hasDollarSpend: false)],
            layout: .standard,
            sources: sources,
            sourceHealth: ["hub": .live(now), "antigravity": .connecting, "mac-studio": .failed("offline"), "openrouter": .idle],
            machines: [machine],
            credits: [credit],
            locale: Locale(identifier: "en_GB"),
            timeZone: TimeZone(identifier: "UTC")!
        )
    }

    /// The panel of an account in no budget, the Budgets block's editor and the budget choice of a
    /// block about one budget draw without a layout loop or a crash.
    @Test func aLoneAccountAndTheBudgetsBlockDraw() {
        var content = richContent()
        let lone = Account(id: AccountID(rawValue: "c"), provider: .codex, label: "codex@example.com", status: .active, requestsServed: 0, recentRequests: [], sourceID: "hub")
        content.accounts.append(lone)
        content.pools.append(Pool(id: "c", name: "codex", accounts: [lone.id]))
        var layout = content.layout
        let budgetsBlock = Block(kind: .pools, width: .wide)
        let oneBudget = Block(kind: .outlook, subject: .pool("claude"), width: .wide)
        layout.items[0].columns[0].blocks += [budgetsBlock, oneBudget]
        let actions = StudioActions(renamePool: { _, _, _ in }, replaceBudgets: { _ in nil }, reorderPools: { _ in })
        for selection: StudioSelection in [.pool("c"), .block(budgetsBlock.id), .block(oneBudget.id)] {
            let size = render(
                InfiniteCanvasStudio(layout: .constant(layout), content: content.with(layout), actions: actions, selection: selection),
                size: CGSize(width: 1100, height: 760)
            )
            #expect(size.width > 0 && size.height > 0)
        }
    }

    /// The canvas draws its cards, wires and inspector for each kind of thing that can be selected,
    /// including a wire, without a layout loop or a crash.
    @Test func theCanvasDrawsWithEachKindOfThingSelected() {
        let content = richContent()
        let budgets = [
            Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["a"]), .budget("agy")]),
            Config.Budget(id: "agy", name: "Gemini", steps: [.accounts(["antigravity:gemini-models"])]),
        ]
        var layout = content.layout
        layout.items[0].columns[0].blocks.append(Block(kind: .machineCPU, subject: .machine("mac-studio")))
        layout.canvas.areas = [CanvasArea(id: "coding", title: "Coding", x: 20, y: 20, width: 320, height: 300, tint: .orange)]
        layout.canvas.notes = [
            CanvasNote(id: "plan", text: "Plan\nClaude first", x: 400, y: 600),
            CanvasNote(id: "blank", x: 700, y: 600),
        ]
        layout.canvas.views = [CanvasView(id: "v1", name: "View 1", camera: CanvasCamera(x: 0, y: 0, zoom: 0.68))]
        let world = StudioWorld(sources: content.sources, accounts: content.accounts, inUsePoolID: "claude")
        let links = StudioLinks.links(in: StudioDocument(budgets: budgets, layout: layout), world: world)
        let unlocked = links.first { $0.locked == nil }
        let locked = links.first { $0.locked != nil }
        #expect(unlocked != nil && locked != nil)

        let selections: [StudioSelection?] = [
            nil, .source("hub"), .source("mac-studio"), .source("openrouter"), .pool("claude"),
            .menuItem(layout.items[0].id), .hoverPanel(layout.hoverPanels[0].id),
            unlocked.map { .link($0.id) }, locked.map { .link($0.id) },
            .area("coding"), .note("plan"), .note("blank"),
            // A block opens its editor beside the box that holds it: a menu bar item or a hover panel.
            layout.items[0].menuBar.first.map { .block($0.id) },
            layout.hoverPanels[0].blocks.first.map { .block($0.id) },
        ]
        for selection in selections {
            let size = render(
                InfiniteCanvasStudio(layout: .constant(layout), content: content.with(layout), configuredBudgets: budgets, selection: selection),
                size: CGSize(width: 1100, height: 760)
            )
            #expect(size.width > 0 && size.height > 0)
        }

        // The Block panel the toolbar opens, over the canvas.
        let palette = render(
            InfiniteCanvasStudio(layout: .constant(layout), content: content.with(layout), configuredBudgets: budgets, palettePlace: .toolbar),
            size: CGSize(width: 1100, height: 760)
        )
        #expect(palette.width > 0 && palette.height > 0)

        // A column being edited shows its plus lines; one of them opens the Block panel for its spot.
        let column = SurfaceTarget.column(itemID: layout.items[0].id, columnID: layout.items[0].columns[0].id)
        var mixed = layout
        _ = mixed.addColumn(to: layout.items[0].id, title: "Claude", blocks: [Block(kind: .pace, subject: .pool("claude"))])
        for spot: StudioBlockDrag.DropTarget? in [nil, StudioBlockDrag.DropTarget(target: column, index: 1)] {
            let size = render(
                InfiniteCanvasStudio(layout: .constant(mixed), content: content.with(mixed), configuredBudgets: budgets, activeTarget: column, palettePlace: spot.map { .plusLine($0, anchor: CGPoint(x: 400, y: 300)) }),
                size: CGSize(width: 1100, height: 760)
            )
            #expect(size.width > 0 && size.height > 0)
        }
        var paged = layout
        paged.items[0].presentation = .pages
        let pages = render(
            InfiniteCanvasStudio(layout: .constant(paged), content: content.with(paged), configuredBudgets: budgets, activeTarget: column),
            size: CGSize(width: 1100, height: 760)
        )
        #expect(pages.width > 0 && pages.height > 0)

        // A budget card closed and opened in place, with accounts used together, credits that
        // run out, and a hand over to another budget.
        let stacks = [
            Config.Budget(id: "claude", name: "Claude", short: "CL", steps: [.accounts(["a", "antigravity:gemini-models"]), .credits("openrouter")], localLogs: true),
            Config.Budget(id: "empty", name: "Empty", steps: [.accounts([]), .budget("claude")]),
        ]
        var stacked = content.with(layout)
        stacked.pools = Pool.resolve(budgets: stacks, accounts: content.accounts)
        stacked.outlooks = [
            "claude": PoolOutlook(pool: "claude", runOutChance: 0.9, runsOutAt: now.addingTimeInterval(86_400 * 2), spareAtReset: [:]),
            "claude/2": PoolOutlook(pool: "claude/2", runOutChance: 0, runsOutAt: nil, spareAtReset: [Pool.creditsAccount("openrouter"): 30]),
        ]
        for selection: StudioSelection? in [nil, .pool("claude"), .pool("empty")] {
            let size = render(
                InfiniteCanvasStudio(layout: .constant(layout), content: stacked, configuredBudgets: stacks, selection: selection),
                size: CGSize(width: 1100, height: 760)
            )
            #expect(size.width > 0 && size.height > 0)
        }
    }

    /// The menu card draws each column's title and topic, an open column menu, an empty column's
    /// hint, an empty menu bar, and the page tabs with their add button.
    @Test func theMenuCardDrawsColumnsTheirMenusAndPages() {
        let content = richContent()
        var entry = MenuBarEntry(id: "main", name: "Main", menuBar: [], columns: [
            MenuColumn(id: "budget", title: "Claude", blocks: [Block(kind: .pace, subject: .pool("claude"))]),
            MenuColumn(id: "machine", blocks: [Block(kind: .machineCPU, subject: .machine("mac-studio"))]),
            MenuColumn(id: "credit", blocks: [Block(kind: .creditBalance, subject: .creditAccount("openrouter"))]),
            MenuColumn(id: "mixed", blocks: [Block(kind: .pace, subject: .pool("claude")), Block(kind: .machineCPU, subject: .machine("mac-studio"))]),
            MenuColumn(id: "empty"),
        ])
        let edits = MenuCardEdits(addColumn: {}, removeColumn: { _ in }, moveColumn: { _, _ in }, togglePresentation: {}, openLibrary: { _, _ in })
        let wire = WirePort(space: "root", changed: { _ in }, ended: { _ in }, hoverVerdict: nil)
        let callbacks = StudioDragCallbacks(changed: { _, _, _ in }, ended: { _, _, _ in })
        for presentation in MenuBarEntry.Presentation.allCases {
            entry.presentation = presentation
            for (menu, active) in [("budget", "empty"), ("empty", "budget")] {
                let card = MenuItemCanvasCard(
                    entry: entry,
                    content: content,
                    selection: .constant(nil),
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
                let size = render(card.coordinateSpace(name: "root"), size: CGSize(width: 2000, height: 800))
                #expect(size.width > 0 && size.height > 0)
            }
        }
    }

    /// The menu card's edits change the layout the studio edits: add, move and remove a column,
    /// and switch between columns and pages.
    @Test func theMenuCardsEditsChangeTheLayout() {
        let content = richContent()
        var layout = content.layout
        let studio = InfiniteCanvasStudio(layout: Binding(get: { layout }, set: { layout = $0 }), content: content)
        let edits = studio.menuCardEdits(for: "main")
        let before = layout.items[0].columns.map(\.id)

        edits.addColumn()
        let added = layout.items[0].columns.map(\.id)
        #expect(added.count == before.count + 1 && Array(added.prefix(before.count)) == before)
        let newColumn = added[added.count - 1]

        edits.moveColumn(newColumn, -1)
        #expect(layout.items[0].columns.map(\.id).firstIndex(of: newColumn) == added.count - 2)

        edits.removeColumn(newColumn)
        #expect(layout.items[0].columns.map(\.id) == before)

        let shown = layout.items[0].presentation
        edits.togglePresentation()
        #expect(layout.items[0].presentation != shown)

        // Opening the library changes the studio's own state only, not the layout.
        let unchanged = layout
        edits.openLibrary(StudioBlockDrag.DropTarget(target: .column(itemID: "main", columnID: before[0]), index: 0), .zero)
        #expect(layout == unchanged)
    }

    /// Before the studio has measured a menu card, the hover panel still leaves room for the menu's
    /// ghost column.
    @Test func arrangingLeavesRoomForTheGhostColumn() throws {
        let content = richContent()
        let arranged = StudioGraph.arrangedPositions(
            sources: content.sources,
            pools: content.pools,
            items: content.layout.items,
            hoverPanels: content.layout.hoverPanels,
            links: []
        )
        let item = content.layout.items[0]
        let columns = item.columns.reduce(0.0) { $0 + max(240, $1.width) } + Double(max(0, item.columns.count - 1)) * 12
        let panel = try #require(content.layout.hoverPanels.first)
        let menu = try #require(arranged.positions[.item("main")])
        let hover = try #require(arranged.positions[.hover(panel.id)])
        #expect(hover.x >= menu.x + columns + Double(MenuItemCanvasCard.ghostSpace) + 28)
    }

    @Test func menusLinkTheMachinesAndCreditProvidersTheyShow() {
        let content = richContent()
        let colsEntry = MenuBarEntry(
            id: "dash",
            name: "Dashboard",
            menuBar: [
                Block(kind: .name, width: .compact),
                Block(kind: .machineCPU, subject: .machine("mac-studio"), width: .compact),
                Block(kind: .machineMemory, subject: .machine("mac-studio"), width: .compact),
                Block(kind: .creditBalance, subject: .creditAccount("openrouter"), width: .compact),
            ],
            columns: [
                MenuColumn(id: "c1", title: "Quotas", width: 320, blocks: [Block(kind: .outlook, width: .wide), Block(kind: .pools, width: .wide)]),
                MenuColumn(id: "c2", title: "Infra", width: 320, blocks: [
                    Block(kind: .machines, width: .wide),
                    Block(kind: .machineCPU, subject: .machine("mac-studio")),
                    Block(kind: .machineMemory, subject: .machine("mac-studio")),
                    Block(kind: .machineProcesses, subject: .machine("mac-studio"), width: .wide),
                    Block(kind: .credits, width: .wide),
                    Block(kind: .creditBalance, subject: .creditAccount("openrouter")),
                    Block(kind: .creditBurn, subject: .creditAccount("openrouter")),
                    Block(kind: .creditBreakdown, subject: .creditAccount("openrouter"), width: .wide),
                ]),
            ],
            presentation: .columns,
            defaultHoverID: "pool-default"
        )

        #expect(MenuBarStrip.shows(blocks: colsEntry.menuBar, content: content))
        #expect(!MenuBarStrip.summary(blocks: colsEntry.menuBar, content: content).isEmpty)

        // The menu's machine and credit blocks show up as wires from those sources. Its Machines and
        // Credits blocks list every source, so removing the wire alone could not unlink them.
        var graphLayout = content.layout
        graphLayout.items = [colsEntry]
        let world = StudioWorld(sources: content.sources, accounts: content.accounts)
        let wires = StudioLinks.links(in: StudioDocument(budgets: [], layout: graphLayout), world: world)
        #expect(wires.contains { $0.from == .source("mac-studio") && $0.to == .item("dash") && $0.locked?.contains("Machines") == true })
        #expect(wires.contains { $0.from == .source("openrouter") && $0.to == .item("dash") && $0.locked?.contains("Credits") == true })

        // Inserting into a nonexistent target returns nil instead of silently dropping the block.
        #expect(graphLayout.insert(.outlook, into: .column(itemID: "dash", columnID: "deleted"), at: 0) == nil)
    }

    @Test func machineAndCreditBlocksReportReadingsAndHideDollarSpendForSelfBookkeptPools() {
        let content = richContent()
        #expect(BlockView.reading(Block(kind: .spend, subject: .pool("agy")), content) == nil)
        #expect(BlockView.reading(Block(kind: .models, subject: .pool("agy")), content) == nil)
        #expect(BlockView.figure(Block(kind: .spend, subject: .pool("agy")), content) == nil)

        let cpu = BlockView.reading(Block(kind: .machineCPU, subject: .machine("mac-studio")), content)
        #expect(cpu?.value == "72%")
        #expect(cpu?.tone == .tight)

        let mem = BlockView.reading(Block(kind: .machineMemory, subject: .machine("mac-studio")), content)
        #expect(mem?.tone == .tight)

        let credit = BlockView.reading(Block(kind: .creditBalance, subject: .creditAccount("openrouter")), content)
        #expect(credit?.value == "$42.50")
        #expect(credit?.tone == .tight)

        let burn = BlockView.reading(Block(kind: .creditBurn, subject: .creditAccount("openrouter")), content)
        #expect(burn?.value == "$5.50")
        #expect(BlockView.shows(Block(kind: .machines), content))
        #expect(BlockView.shows(Block(kind: .machineProcesses, subject: .machine("mac-studio")), content))
        #expect(BlockView.shows(Block(kind: .credits), content))
        #expect(BlockView.shows(Block(kind: .creditBreakdown, subject: .creditAccount("openrouter")), content))

        // Critical runway (< 5d) turns red (.out), and spend-only credit snapshot formats 30d total.
        let critical = CreditSnapshot(sourceID: "c", provider: .anthropic, name: "Anthropic", observedAt: now, remainingDollars: 10, spentTodayDollars: 3, spent30dDollars: 90, runwayDays: 3)
        #expect(CreditBalanceBlock.tone(critical) == .out)
        let spendOnly = CreditSnapshot(sourceID: "s", provider: .openAI, name: "OpenAI", observedAt: now, remainingDollars: nil, spentTodayDollars: 2, spent30dDollars: 120)
        #expect(CreditBalanceBlock.reading(spendOnly).value == "$120")
    }
}
