// Draws hubbar's views from fixed sample data into PNG stills, so Fearlezz can compare how the
// app looks between a change and its base. Usage: HubbarLook <output folder>
// With `motion` first, it records videos instead; see Motion.swift. With `studio` first, it plays
// pointer and key events into the studio canvas and films them; see StudioPlay.swift.
//
// Everything that changes on its own is pinned: the clock, the time zone and the locale.

import AppKit
import HubbarCore
import HubbarSample
import HubbarUI
import SwiftUI

let output = URL(filePath: CommandLine.arguments.dropFirst().first ?? "stills", directoryHint: .isDirectory)
NSTimeZone.default = Sample.utc
let utc = Sample.utc
let locale = Sample.locale
let calendar = Sample.calendar
let now = Sample.now
let pools = Sample.pools
let live = Sample.live
let unconfigured = Sample.unconfigured

/// A block set to a look, for the looks stills.
func looked(_ id: String, _ metric: Metric, _ options: [String: String], width: Block.Width = .regular) -> Block {
    Block(id: id, metric, width: width, options: options)
}

/// The connection sheet's history sync section, with the sync in the given state.
@MainActor
func syncSheet(_ status: SyncStatus) -> some View {
    Form {
        SyncStatusSection(status: status, now: now) {}
    }
    .formStyle(.grouped)
    .frame(width: 460, height: 280)
}

/// The sync after it worked a few minutes ago, while it runs, and after two timeouts in a row.
let syncStates: [(String, SyncStatus)] = {
    var healthy = SyncStatus()
    healthy.succeeded(at: now.addingTimeInterval(-160))
    var running = healthy
    running.began()
    var failing = healthy
    failing.failed(.other("The request timed out."), at: now.addingTimeInterval(-70))
    failing.failed(.other("The request timed out."), at: now.addingTimeInterval(-20))
    return [("ok", healthy), ("syncing", running), ("failing", failing)]
}()

/// Draws a view offscreen at its own size, at 2x, with the given appearance.
@MainActor
func still(_ view: some View, appearance: NSAppearance.Name, to file: URL) throws {
    let host = NSHostingView(rootView: view
        // A still shows where things end up, never a frame partway through an animation.
        .transaction { $0.disablesAnimations = true }
        .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
        .environment(\.locale, locale)
        .environment(\.timeZone, utc)
        .environment(\.calendar, calendar)
        .background(Color(nsColor: .windowBackgroundColor)))
    host.appearance = NSAppearance(named: appearance)
    host.frame = CGRect(origin: .zero, size: host.fittingSize)
    host.layoutSubtreeIfNeeded()

    let bounds = host.bounds
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { throw CocoaError(.fileWriteUnknown) }
    bitmap.size = bounds.size
    host.cacheDisplay(in: bounds, to: bitmap)

    guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try png.write(to: file)
}


if CommandLine.arguments.dropFirst().first == "studio" {
    let folder = URL(filePath: CommandLine.arguments.dropFirst(2).first ?? "studio", directoryHint: .isDirectory)
    MainActor.assumeIsolated {
        Task { @MainActor in
            do {
                try await playStudio(to: folder)
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("HubbarLook: \(error)\n".utf8))
                exit(1)
            }
        }
        NSApplication.shared.run()
    }
}

if CommandLine.arguments.dropFirst().first == "motion" {
    let folder = URL(filePath: CommandLine.arguments.dropFirst(2).first ?? "motion", directoryHint: .isDirectory)
    // On track, then busier and busier until it runs out, then back as after a quiet spell.
    let steps = [
        live,
        Sample.later(used: 9, spare: 30, chance: 0.14, hours: [5]),
        Sample.later(used: 16, spare: 17, chance: 0.32, hours: [5, 9]),
        Sample.later(used: 27, spare: 0, chance: 0.7, runsOut: now.addingTimeInterval(2 * 86_400 + 49_200), hours: [5, 9, 14]),
        live,
    ]
    let scenes = [
        Scene(name: "menu", steps: steps) { AnyView(MenuView(content: $0)) },
        Scene(name: "hover", steps: steps) { AnyView(HoverView(content: $0, pool: pools[0])) },
    ]
    MainActor.assumeIsolated {
        Task { @MainActor in
            do {
                try await record(scenes, to: folder) { view in
                    AnyView(view
                        .environment(\.locale, locale)
                        .environment(\.timeZone, utc)
                        .environment(\.calendar, calendar)
                        .background(Color(nsColor: .windowBackgroundColor)))
                }
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("HubbarLook: \(error)\n".utf8))
                exit(1)
            }
        }
        NSApplication.shared.run()
    }
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    do {
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let folder = output.appending(path: name)
            try still(MenuView(content: live), appearance: appearance, to: folder.appending(path: "menu.png"))
            try still(MenuView(content: unconfigured), appearance: appearance, to: folder.appending(path: "menu-not-configured.png"))
            // A history problem, which opens the connection settings when clicked.
            var stale = live
            stale.historyProblem = "Usage Keeper: The request timed out."
            try still(MenuView(content: stale) {}, appearance: appearance, to: folder.appending(path: "menu-history-problem.png"))
            for (name, status) in syncStates {
                try still(syncSheet(status), appearance: appearance, to: folder.appending(path: "connection-sync-\(name).png"))
            }
            try still(MenuBarLabel(content: live).padding(.horizontal, 8).padding(.vertical, 4), appearance: appearance, to: folder.appending(path: "menu-bar.png"))
            // Every menu bar block at every width, one line each.
            for width in Block.Width.allCases {
                var content = live
                content.layout.menuBar = [looked("gauge", .outlook, ["look": "symbol", "number": "off"])] + [Metric.name, .used, .outlook].map { Block(id: $0.rawValue, $0, width: width) }
                try still(MenuBarLabel(content: content).padding(.horizontal, 8).padding(.vertical, 4), appearance: appearance, to: folder.appending(path: "menu-bar-\(width.rawValue).png"))
                content.layout.menuBar = [Metric.pace, .perDay, .today, .spend, .models, .chance, .reset].map { Block(id: $0.rawValue, $0, width: width) }
                try still(MenuBarLabel(content: content).padding(.horizontal, 8).padding(.vertical, 4), appearance: appearance, to: folder.appending(path: "menu-bar-stats-\(width.rawValue).png"))
                // Every stat block in the menu at this width.
                content.layout.menu = [Metric.pace, .perDay, .today, .reset, .chance, .spend, .models, .pastDays].map { Block(id: $0.rawValue, $0, width: width) }
                try still(MenuView(content: content), appearance: appearance, to: folder.appending(path: "menu-stats-\(width.rawValue).png"))
            }
            // The menu bar looks: each shape, counting down, and a shape alone.
            var looks = live
            looks.layout.menuBar = [
                looked("battery", .used, ["look": "battery", "count": "down"]),
                looked("dial", .outlook, ["look": "dial"]),
                looked("arrow", .pace, ["look": "arrow"]),
                looked("timer", .reset, ["look": "timer", "count": "down"]),
                looked("heat", .pastDays, ["look": "heat", "number": "off"]),
                looked("light", .outlook, ["look": "light", "number": "off"]),
            ]
            try still(MenuBarLabel(content: looks).padding(.horizontal, 8).padding(.vertical, 4), appearance: appearance, to: folder.appending(path: "menu-bar-looks.png"))
            // Every block's other looks in the menu, two stills of them.
            looks.layout.menu = [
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
            ]
            try still(MenuView(content: looks), appearance: appearance, to: folder.appending(path: "menu-looks.png"))
            looks.layout.menu = [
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
            ]
            try still(MenuView(content: looks), appearance: appearance, to: folder.appending(path: "menu-looks-more.png"))
            // The pop-up over each pool: one on track, one running out, one still learning.
            for pool in pools where pool.id != "d" {
                try still(HoverView(content: live, pool: pool), appearance: appearance, to: folder.appending(path: "hover-\(pool.id).png"))
            }
            // Every metric's inspector at full length, on both surfaces, so every setting and its
            // previews show; and every look a metric offers, drawn as the block draws it.
            for surface in [Surface.menu, .menuBar] {
                for block in LookSheet.blocks + Block.Topic.allCases.map({ Block(id: "\($0.rawValue)-each", each: $0) }) {
                    var block = block
                    block.width = surface == .menuBar ? .regular : .wide
                    try still(InspectorStill(block: block, on: surface, content: live), appearance: appearance, to: folder.appending(path: "inspector/\(surface.rawValue)-\(block.id).png"))
                }
                for block in LookSheet.blocks where LookSheet.hasLooks(block, on: surface) {
                    try still(LookSheet(block: block, on: surface, content: live), appearance: appearance, to: folder.appending(path: "looks/\(surface.rawValue)-\(block.id).png"))
                }
            }
            // What a new menu bar item about machines or credits starts with, its strip above its menu.
            for start in [StartingPoint.machines, .credits] {
                let blocks = start.blocks()
                let entry = MenuBarEntry(name: start.rawValue, menuBar: blocks.menuBar, columns: [MenuColumn(blocks: blocks.menu)])
                try still(VStack { MenuBarLabel(entry: entry, content: live); MenuView(content: live, entry: entry) }.padding(8), appearance: appearance, to: folder.appending(path: "item-\(start.rawValue).png"))
            }
            // A pool that runs out, as the headline.
            var runningOut = live
            runningOut.layout.menu = [Block(.outlook, about: .pool("claude-spare"), width: .wide), Block(each: .budget)]
            try still(MenuView(content: runningOut), appearance: appearance, to: folder.appending(path: "menu-running-out.png"))
            // A budget of three steps is one row: Main and Spare run out, and OpenRouter credits
            // pay until the reset, said in dollars.
            var stepped = live
            let steppedBudgets = [Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["b"]), .accounts(["a"]), .credits("openrouter")])]
            stepped.pools = Pool.resolve(budgets: steppedBudgets, accounts: Sample.accounts)
            stepped.outlooks["claude"] = PoolOutlook(pool: "claude", runOutChance: 1, runsOutAt: Sample.now.addingTimeInterval(86_400), spareAtReset: [AccountID(rawValue: "b"): 0])
            stepped.outlooks["claude/2"] = PoolOutlook(pool: "claude/2", runOutChance: 1, runsOutAt: Sample.now.addingTimeInterval(2 * 86_400), spareAtReset: [AccountID(rawValue: "a"): 0])
            stepped.outlooks["claude/3"] = PoolOutlook(pool: "claude/3", runOutChance: 0, runsOutAt: nil, spareAtReset: [Pool.creditsAccount("openrouter"): 60], served: 57)
            stepped.layout.menu = [Block(each: .budget)]
            try still(MenuView(content: stepped), appearance: appearance, to: folder.appending(path: "menu-budget-steps.png"))

            // Multi-column dashboard pane combining AI Quotas, Machines (with T3 threads), and Cloud Credits.
            let wideEntry = MenuBarEntry(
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
                presentation: .columns
            )
            try still(MenuView(content: live, entry: wideEntry), appearance: appearance, to: folder.appending(path: "menu-multi-column.png"))
            // The same columns under the screen height cap the live popover passes, where the
            // menu must still fit its content: all of it, from the top, with the footer.
            try still(MenuView(content: live, entry: wideEntry, maxHeight: 1000) {}, appearance: appearance, to: folder.appending(path: "menu-multi-column-capped.png"))

            // Swipeable pages mode for the same multi-column entry.
            var pagedEntry = wideEntry
            pagedEntry.presentation = .pages
            try still(MenuView(content: live, entry: pagedEntry), appearance: appearance, to: folder.appending(path: "menu-pages.png"))

            // Tall menu capped by maxHeight, proving vertical scrolling and pinned footer.
            try still(MenuView(content: live, maxHeight: 420), appearance: appearance, to: folder.appending(path: "menu-scrollable.png"))

            // Machine and Cloud Credit hover popups.
            if let machine = live.machines.first {
                let machinePanel = HoverPanelLayout(id: "hover-machine", name: "Machine", trigger: .machine, blocks: [
                    Block(.cpu, about: .follow(.machine), width: .regular),
                    Block(.memory, about: .follow(.machine), width: .regular),
                    Block(.disk, about: .follow(.machine), width: .wide),
                    Block(.network, about: .follow(.machine), width: .wide),
                    Block(shows: [.init(.threads), .init(.processes)], subject: .follow(.machine), width: .wide),
                ])
                try still(HoverView(content: live, subject: .machine(machine.id), panel: machinePanel), appearance: appearance, to: folder.appending(path: "hover-machine.png"))
            }
            if let credit = live.credits.first {
                let creditPanel = HoverPanelLayout(id: "hover-credit", name: "Credits", trigger: .creditAccount, blocks: [
                    Block(.balance, about: .follow(.credit), width: .regular),
                    Block(.burn, about: .follow(.credit), width: .regular),
                    Block(.breakdown, about: .follow(.credit), width: .wide),
                ])
                try still(HoverView(content: live, subject: .creditAccount(credit.sourceID), panel: creditPanel), appearance: appearance, to: folder.appending(path: "hover-credit.png"))
            }

            // Multi-window limits still: shows both 5-hour and Weekly bars in Used/Left and Pools.
            var multiWindow = live
            multiWindow.layout.menu = [
                Block(id: "mw-used-all", .used, about: .pool("claude-spare"), width: .wide, options: ["count": "down", "window": "all"]),
                Block(id: "mw-used-5h", .used, about: .pool("claude-spare"), width: .regular, options: ["count": "up", "window": "short"]),
                Block(id: "mw-reset-all", .reset, about: .pool("claude-spare"), width: .regular, options: ["count": "down", "window": "all"]),
                Block(id: "mw-pools-all", .used, about: .each(.budget), width: .wide, options: ["count": "down", "window": "all"]),
            ]
            try still(MenuView(content: multiWindow), appearance: appearance, to: folder.appending(path: "menu-multi-window.png"))

            // Unified Infinite Canvas Studio preview (unselected palette + every node & ordering inspector state).
            var studioContent = live
            studioContent.sources.append(SourceConfig(id: "anthropic-credits", kind: .cloudCredits, name: "Anthropic", options: ["provider": "anthropic"]))
            studioContent.sourceHealth["anthropic-credits"] = .failed("Anthropic Cost Reports require an Admin API key (sk-ant-admin...).")
            var studioLayout = live.layout
            _ = studioLayout.addColumn(to: "main", title: "Providers", width: 320)
            let studioWorld = StudioWorld(sources: studioContent.sources, accounts: studioContent.accounts, inUsePoolID: studioContent.pool(.inUse)?.id)
            let studioWires = StudioCanvas.links(in: StudioDocument(budgets: Sample.budgets, layout: studioLayout), world: studioWorld)
            studioLayout.canvas.replacePositions(with: StudioGraph.arrangedPositions(
                sources: studioContent.sources,
                pools: StudioCanvas.cardPools(studioContent.pools, budgets: Sample.budgets),
                items: studioLayout.items,
                hoverPanels: studioLayout.hoverPanels,
                links: studioWires
            ).positions)
            let previewActions = StudioActions(reorderPools: { _ in }, reorderAccounts: { _ in })
            try still(InfiniteCanvasStudio(layout: .constant(studioLayout), content: studioContent, configuredBudgets: Sample.budgets, actions: previewActions).frame(width: 1200, height: 800), appearance: appearance, to: folder.appending(path: "studio-canvas.png"))
            try still(InfiniteCanvasStudio(layout: .constant(studioLayout), content: studioContent, configuredBudgets: Sample.budgets, actions: previewActions, selection: .menuItem("main")).frame(width: 1200, height: 800), appearance: appearance, to: folder.appending(path: "studio-inspector-menu-item.png"))
            try still(InfiniteCanvasStudio(layout: .constant(studioLayout), content: studioContent, configuredBudgets: Sample.budgets, actions: previewActions, selection: .pool("claude")).frame(width: 1200, height: 800), appearance: appearance, to: folder.appending(path: "studio-inspector-pool.png"))
            // An account in no budget: its panel's one action makes it a budget.
            try still(InfiniteCanvasStudio(layout: .constant(studioLayout), content: studioContent, configuredBudgets: Sample.budgets, actions: previewActions, selection: .pool("c")).frame(width: 1200, height: 800), appearance: appearance, to: folder.appending(path: "studio-inspector-lone-account.png"))
            try still(InfiniteCanvasStudio(layout: .constant(studioLayout), content: studioContent, configuredBudgets: Sample.budgets, actions: previewActions, selection: .source("openrouter")).frame(width: 1200, height: 800), appearance: appearance, to: folder.appending(path: "studio-inspector-source.png"))
            try still(InfiniteCanvasStudio(layout: .constant(studioLayout), content: studioContent, configuredBudgets: Sample.budgets, actions: previewActions, selection: .source("anthropic-credits")).frame(width: 1200, height: 800), appearance: appearance, to: folder.appending(path: "studio-inspector-source-anthropic.png"))
            try still(InfiniteCanvasStudio(layout: .constant(studioLayout), content: studioContent, configuredBudgets: Sample.budgets, actions: previewActions, selection: .hoverPanel("pool-default")).frame(width: 1200, height: 800), appearance: appearance, to: folder.appending(path: "studio-inspector-hover.png"))
            try still(InfiniteCanvasStudio(layout: .constant(studioLayout), content: studioContent, configuredBudgets: Sample.budgets, actions: previewActions, selection: .block("menu-pools")).frame(width: 1200, height: 800), appearance: appearance, to: folder.appending(path: "studio-inspector-block-pools.png"))
            try still(InfiniteCanvasStudio(layout: .constant(studioLayout), content: studioContent, configuredBudgets: Sample.budgets, actions: previewActions, selection: .block("menu-accounts")).frame(width: 1200, height: 800), appearance: appearance, to: folder.appending(path: "studio-inspector-block-accounts.png"))
            try still(InfiniteCanvasStudio(layout: .constant(studioLayout), content: studioContent, configuredBudgets: Sample.budgets, actions: previewActions, selection: .link("source:hub->pool:claude")).frame(width: 1200, height: 800), appearance: appearance, to: folder.appending(path: "studio-inspector-link.png"))
            try still(InfiniteCanvasStudio(layout: .constant(studioLayout), content: studioContent, configuredBudgets: Sample.budgets, actions: previewActions, selection: .link("pool:claude-spare->item:main")).frame(width: 1200, height: 800), appearance: appearance, to: folder.appending(path: "studio-inspector-link-locked.png"))
            // The Block panel the toolbar opens, with the blocks to add.
            try still(InfiniteCanvasStudio(layout: .constant(studioLayout), content: studioContent, configuredBudgets: Sample.budgets, actions: previewActions, palettePlace: .toolbar).frame(width: 1200, height: 800), appearance: appearance, to: folder.appending(path: "studio-add-block.png"))
            // A menu's column being edited: its plus lines, its column menu button and the ghost column.
            let firstColumn = SurfaceTarget.column(itemID: "main", columnID: "col-1")
            try still(InfiniteCanvasStudio(layout: .constant(studioLayout), content: studioContent, configuredBudgets: Sample.budgets, actions: previewActions, activeTarget: firstColumn).frame(width: 1200, height: 800), appearance: appearance, to: folder.appending(path: "studio-menu-column.png"))
            // The one Add menu, and Find or do anything with nothing typed yet.
            try still(InfiniteCanvasStudio(layout: .constant(studioLayout), content: studioContent, configuredBudgets: Sample.budgets, actions: previewActions, addMenuPlace: .toolbar).frame(width: 1200, height: 800), appearance: appearance, to: folder.appending(path: "studio-add-menu.png"))
            try still(InfiniteCanvasStudio(layout: .constant(studioLayout), content: studioContent, configuredBudgets: Sample.budgets, actions: previewActions, commandsOpen: true).frame(width: 1200, height: 800), appearance: appearance, to: folder.appending(path: "studio-find.png"))
            // First run: an empty studio with its starting points.
            var emptyContent = live
            emptyContent.sources = []
            try still(InfiniteCanvasStudio(layout: .constant(.standard), content: emptyContent, actions: previewActions, thisMac: "Mac Studio").frame(width: 1200, height: 800), appearance: appearance, to: folder.appending(path: "studio-first-run.png"))
        }
    } catch {
        FileHandle.standardError.write(Data("HubbarLook: \(error)\n".utf8))
        exit(1)
    }
}
