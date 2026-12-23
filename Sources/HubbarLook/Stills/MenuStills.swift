import HubbarCore
import HubbarSample
import HubbarUI
import SwiftUI

/// The sample with its menu bar or its menu holding `blocks`.
private func bar(_ blocks: [Block]) -> MenuContent {
    var content = Sample.live
    content.layout.menuBar = blocks
    return content
}

private func menu(_ blocks: [Block]) -> MenuContent {
    var content = Sample.live
    content.layout.menu = blocks
    return content
}

private func blocks(_ metrics: [Metric], _ width: Block.Width) -> [Block] {
    metrics.map { Block(id: $0.rawValue, $0, width: width) }
}

/// A block set to one of its looks.
private func looked(_ id: String, _ metric: Metric, _ options: [String: String], width: Block.Width = .regular) -> Block {
    Block(id: id, metric, width: width, options: options)
}

private func label(_ content: MenuContent) -> some View {
    MenuBarLabel(content: content).padding(.horizontal, 8).padding(.vertical, 4)
}

// MARK: The menu bar

/// Every menu bar block at every width, one line each, and the looks they offer.
let menuBarStills: [Still] = [Still("menu-bar") { label(Sample.live) }]
    + Block.Width.allCases.flatMap { width in [
        Still("menu-bar-\(width.rawValue)") { label(bar([looked("gauge", .outlook, ["look": "symbol", "number": "off"])] + blocks([.name, .used, .outlook], width))) },
        Still("menu-bar-stats-\(width.rawValue)") { label(bar(blocks([.pace, .perDay, .today, .spend, .models, .chance, .reset], width))) },
    ] }
    + [Still("menu-bar-looks") {
        label(bar([
            looked("battery", .used, ["look": "battery", "count": "down"]),
            looked("dial", .outlook, ["look": "dial"]),
            looked("arrow", .pace, ["look": "arrow"]),
            looked("timer", .reset, ["look": "timer", "count": "down"]),
            looked("heat", .pastDays, ["look": "heat", "number": "off"]),
            looked("light", .outlook, ["look": "light", "number": "off"]),
        ]))
    }]

// MARK: The menu

let menuStills: [Still] = [
    Still("menu") { MenuView(content: Sample.live, refresh: {}) },
    Still("menu-not-configured") { MenuView(content: Sample.unconfigured, openStudio: { _ in }) },
    // A history problem, which opens the connection settings when clicked.
    Still("menu-history-problem") {
        var stale = Sample.live
        stale.historyProblem = "Usage Keeper: The request timed out."
        return MenuView(content: stale, openStudio: { _ in }, refresh: {})
    },
    Still("menu-looks") { MenuView(content: menu([
        looked("used-battery", .used, ["look": "battery", "count": "down"]),
        looked("used-cells", .used, ["look": "cells"]),
        looked("forecast", .outlook, ["look": "forecast"], width: .wide),
        looked("timeline", .outlook, ["look": "timeline"], width: .wide),
        Block(id: "timeline-out", .outlook, about: .pool("claude-spare"), width: .wide, options: ["look": "timeline"]),
        looked("ahead", .pace, ["look": "aheadBehind"]),
        looked("speed", .pace, ["look": "speedometer"]),
        looked("compare", .perDay, ["look": "compare"]),
        looked("days-left", .perDay, ["look": "daysLeft"]),
        looked("hours", .today, ["look": "hours"], width: .wide),
    ])) },
    Still("menu-looks-more") { MenuView(content: menu([
        looked("dots", .chance, ["look": "dots"]),
        looked("chance-dial", .chance, ["look": "dial"]),
        looked("timer", .reset, ["look": "timer", "count": "down"]),
        looked("strip", .reset, ["look": "strip"]),
        looked("list", .models, ["look": "list"]),
        looked("donut", .models, ["look": "ring"]),
        looked("total", .spend, ["look": "total"]),
        looked("gauge-light", .outlook, ["look": "light", "number": "off"]),
        looked("filling", .days, ["look": "filling"], width: .wide),
        Block(id: "filling-out", .days, about: .pool("claude-spare"), width: .wide, options: ["look": "filling"]),
        looked("heat", .pastDays, ["look": "heat"], width: .wide),
        Block(id: "pools-cells", shows: [.init(.outlook, ["look": "cells", "number": "off"]), .init(.used, ["look": "none"])], subject: .each(.budget)),
        Block(id: "accounts-battery", shows: [.init(.provider), .init(.plan), .init(.used, ["look": "battery", "count": "down", "number": "off"])], subject: .each(.account)),
    ])) },
    // A budget that runs out, as the headline.
    Still("menu-running-out") { MenuView(content: menu([Block(.outlook, about: .pool("claude-spare"), width: .wide), Block(each: .budget)])) },
    Still("menu-budget-steps") { MenuView(content: threeSteps) },
    Still("menu-multi-column") { MenuView(content: Sample.live, entry: dashboard(.columns), refresh: {}) },
    Still("menu-pages") { MenuView(content: Sample.live, entry: dashboard(.pages)) },
    // Taller than the height it is given: it scrolls under a footer that stays.
    Still("menu-scrollable") { MenuView(content: Sample.live, maxHeight: 420, refresh: {}) },
    // Both the 5 hour and the weekly limit of one budget.
    Still("menu-multi-window") { MenuView(content: menu([
        Block(id: "mw-used-all", .used, about: .pool("claude-spare"), width: .wide, options: ["count": "down", "window": "all"]),
        Block(id: "mw-used-5h", .used, about: .pool("claude-spare"), width: .regular, options: ["count": "up", "window": "short"]),
        Block(id: "mw-reset-all", .reset, about: .pool("claude-spare"), width: .regular, options: ["count": "down", "window": "all"]),
        Block(id: "mw-pools-all", .used, about: .each(.budget), width: .wide, options: ["count": "down", "window": "all"]),
    ])) },
] + Block.Width.allCases.map { width in
    Still("menu-stats-\(width.rawValue)") { MenuView(content: menu(blocks([.pace, .perDay, .today, .reset, .chance, .spend, .models, .pastDays], width))) }
}

/// A budget of three steps is one row: Main and Spare run out, and OpenRouter credits pay until
/// the reset, said in dollars.
private let threeSteps: MenuContent = {
    var content = menu([Block(each: .budget)])
    let budgets = [Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["b"]), .accounts(["a"]), .credits("openrouter")])]
    content.pools = Pool.resolve(budgets: budgets, accounts: Sample.accounts)
    content.outlooks["claude"] = PoolOutlook(pool: "claude", runOutChance: 1, runsOutAt: Sample.now.addingTimeInterval(86_400), spareAtReset: [AccountID(rawValue: "b"): 0])
    content.outlooks["claude/2"] = PoolOutlook(pool: "claude/2", runOutChance: 1, runsOutAt: Sample.now.addingTimeInterval(2 * 86_400), spareAtReset: [AccountID(rawValue: "a"): 0])
    content.outlooks["claude/3"] = PoolOutlook(pool: "claude/3", runOutChance: 0, runsOutAt: nil, spareAtReset: [Pool.creditsAccount("openrouter"): 60], served: 57)
    return content
}()

/// Quotas beside machines and credits.
private func dashboard(_ presentation: MenuBarEntry.Presentation) -> MenuBarEntry {
    MenuBarEntry(
        id: "dashboard",
        name: "Dashboard",
        menuBar: [
            Block(.name, width: .compact),
            Block(.outlook, width: .regular),
            Block(.cpu, about: .machine("mac-studio"), width: .compact),
            Block(.balance, about: .creditAccount("openrouter"), width: .compact),
        ],
        columns: [
            MenuColumn(id: "c1", title: "AI Quotas", width: 320, blocks: [
                Block(.outlook, width: .wide),
                Block(each: .budget),
            ]),
            MenuColumn(id: "c2", title: "Machines & Credits", width: 320, blocks: [
                Block(each: .machine),
                Block(shows: [.init(.threads), .init(.processes)], subject: .machine("mac-studio"), width: .wide),
                Block(each: .credit),
                Block(.breakdown, about: .creditAccount("openrouter"), width: .wide),
            ]),
        ],
        presentation: presentation
    )
}

// MARK: New menu bar items

/// What a new menu bar item about machines or credits starts with, its strip above its menu.
let itemStills: [Still] = [StartingPoint.machines, .credits].map { start in
    Still("item-\(start.rawValue)") {
        let blocks = start.blocks()
        let entry = MenuBarEntry(name: start.rawValue, menuBar: blocks.menuBar, columns: [MenuColumn(blocks: blocks.menu)])
        return VStack { MenuBarLabel(entry: entry, content: Sample.live); MenuView(content: Sample.live, entry: entry) }.padding(8)
    }
}

// MARK: The hover panels

let hoverStills: [Still] = [
    // One on track, one running out, one still learning.
    Still("hover-claude") { HoverView(content: Sample.live, pool: Sample.pools[0]) },
    Still("hover-claude-spare") { HoverView(content: Sample.live, pool: Sample.pools[1]) },
    Still("hover-c") { HoverView(content: Sample.live, pool: Sample.pools[2]) },
    Still("hover-machine") {
        HoverView(content: Sample.live, subject: .machine("mac-studio"), panel: HoverPanelLayout(id: "hover-machine", name: "Machine", trigger: .machine, blocks: [
            Block(.cpu, about: .follow(.machine), width: .regular),
            Block(.memory, about: .follow(.machine), width: .regular),
            Block(.disk, about: .follow(.machine), width: .wide),
            Block(.network, about: .follow(.machine), width: .wide),
            Block(shows: [.init(.threads), .init(.processes)], subject: .follow(.machine), width: .wide),
        ]))
    },
    Still("hover-credit") {
        HoverView(content: Sample.live, subject: .creditAccount("openrouter"), panel: HoverPanelLayout(id: "hover-credit", name: "Credits", trigger: .creditAccount, blocks: [
            Block(.balance, about: .follow(.credit), width: .regular),
            Block(.burn, about: .follow(.credit), width: .regular),
            Block(.breakdown, about: .follow(.credit), width: .wide),
        ]))
    },
]

// MARK: Limits

/// A full 5-hour limit under a healthy week: in the bar, the menu and the panels, and what blocks
/// set to one limit say.
let limitStills: [Still] = [
    Still("limits-full-bar") { label(Sample.fiveHoursFull) },
    Still("limits-full-menu") { MenuView(content: Sample.fiveHoursFull, refresh: {}) },
    Still("limits-full-hover-claude") { HoverView(content: Sample.fiveHoursFull, subject: .pool("claude")) },
    Still("limits-full-hover-c") { HoverView(content: Sample.fiveHoursFull, subject: .pool("c")) },
    // Held back now, with room left at the reset: only now is red.
    Still("limits-full-course") {
        var content = Sample.fiveHoursFull
        content.layout.menu = [looked("timeline", .outlook, ["look": "timeline"], width: .wide), looked("forecast", .outlook, ["look": "forecast"], width: .wide)]
        return MenuView(content: content)
    },
    Still("limits-single-bar") { label(singleLimits) },
    Still("limits-single-menu") { MenuView(content: singleLimits) },
]

private let singleLimits: MenuContent = {
    var content = Sample.fiveHoursFull
    content.layout.menuBar = [
        Block(id: "used", .used), Block(id: "reset", .reset),
        Block(id: "none", .used, about: .pool("c"), options: ["window": "short"]), Block(id: "saved", .savedResets, about: .pool("c")),
    ]
    content.layout.menu = [
        Block(id: "auto", .used, options: ["window": "automatic"]), Block(id: "outlook", .outlook),
        Block(id: "no-short", .used, about: .pool("c"), options: ["window": "short"]), Block(id: "saved", .savedResets, about: .pool("c")),
        Block(id: "resets", .reset), Block(id: "compact", .used, width: .compact),
    ]
    return content
}()

// MARK: The connection sheet

/// The history sync section after it worked a few minutes ago, while it runs, and after two
/// timeouts in a row.
let connectionStills: [Still] = {
    var ok = SyncStatus()
    ok.succeeded(at: Sample.now.addingTimeInterval(-160))
    var syncing = ok
    syncing.began()
    var failing = ok
    failing.failed(.other("The request timed out."), at: Sample.now.addingTimeInterval(-70))
    failing.failed(.other("The request timed out."), at: Sample.now.addingTimeInterval(-20))
    return [("ok", ok), ("syncing", syncing), ("failing", failing)].map { name, status in
        Still("connection-sync-\(name)") {
            Form { SyncStatusSection(status: status, now: Sample.now) {} }
                .formStyle(.grouped)
                .frame(width: 460, height: 280)
        }
    }
}()
