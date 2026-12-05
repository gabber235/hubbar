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
        let pools = Pool.resolve([
            Config.Pool(id: "claude", name: "Claude", accounts: ["a"], overflow: "agy"),
            Config.Pool(id: "agy", name: "Gemini", accounts: ["antigravity:gemini-models"]),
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

    @Test func multiColumnAndSwipeableMenusAndHoverPanelsRender() {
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

        let wideSize = render(MenuView(content: content, entry: colsEntry), size: CGSize(width: 720, height: 600))
        #expect(wideSize.width > 500 && wideSize.height > 200)

        var pagedEntry = colsEntry
        pagedEntry.presentation = .pages
        let pagedSize = render(MenuView(content: content, entry: pagedEntry), size: CGSize(width: 340, height: 500))
        #expect(pagedSize.width > 250 && pagedSize.height > 150)

        let barSize = render(MenuBarLabel(entry: colsEntry, content: content), size: CGSize(width: 300, height: 24))
        #expect(barSize.width > 0 && barSize.height > 0)
        #expect(MenuBarStrip.shows(blocks: colsEntry.menuBar, content: content))
        #expect(!MenuBarStrip.summary(blocks: colsEntry.menuBar, content: content).isEmpty)

        let hoverSize = render(HoverView(content: content, pool: content.pools[0], panel: content.layout.hoverPanels.first), size: CGSize(width: 300, height: 400))
        #expect(hoverSize.height > 50)

        // Machine and Cloud Credit hover panels render cleanly for their subjects.
        let machineHoverPanel = HoverPanelLayout(id: "m-hover", name: "Machine", trigger: .machine, blocks: [Block(kind: .machineProcesses, width: .wide)])
        let machineHoverSize = render(HoverView(content: content, subject: .machine("mac-studio"), panel: machineHoverPanel), size: CGSize(width: 300, height: 300))
        #expect(machineHoverSize.height > 40)

        let creditHoverPanel = HoverPanelLayout(id: "c-hover", name: "Credit", trigger: .creditAccount, blocks: [Block(kind: .creditBreakdown, width: .wide)])
        let creditHoverSize = render(HoverView(content: content, subject: .creditAccount("openrouter"), panel: creditHoverPanel), size: CGSize(width: 300, height: 300))
        #expect(creditHoverSize.height > 40)

        // StudioGraph connects machine and credit sources to menu items referencing them.
        var graphLayout = content.layout
        graphLayout.items = [colsEntry]
        let wires = StudioGraph.wires(layout: graphLayout, content: content)
        #expect(wires.contains { $0.fromNode == "source:mac-studio" && $0.toNode == "item:dash" })
        #expect(wires.contains { $0.fromNode == "source:openrouter" && $0.toNode == "item:dash" })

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

    @Test func infiniteCanvasStudioRendersEveryInspectorSelection() {
        let content = richContent()
        var layout = content.layout
        layout.autoArrange(sourceIDs: content.sources.map(\.id), poolIDs: content.pools.map(\.id))
        let selections: [StudioSelection?] = [
            nil,
            .source("hub"),
            .source("antigravity"),
            .source("mac-studio"),
            .source("openrouter"),
            .pool("claude"),
            .menuItem("main"),
            .hoverPanel("pool-default"),
            .block("menu-pools"),
        ]
        for selection in selections {
            let size = render(
                InfiniteCanvasStudio(layout: .constant(layout), content: content, selection: selection),
                size: CGSize(width: 1100, height: 760)
            )
            #expect(size.width > 0 && size.height > 0)
        }
    }
}
