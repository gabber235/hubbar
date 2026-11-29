// Draws hubbar's views from fixed sample data into PNG stills, so Fearlezz can compare how the
// app looks between a change and its base. Usage: HubbarLook <output folder>
// With `motion` first, it records videos instead; see Motion.swift.
//
// Everything that changes on its own is pinned: the clock, the time zone and the locale.

import AppKit
import HubbarCore
import HubbarUI
import SwiftUI

let output = URL(filePath: CommandLine.arguments.dropFirst().first ?? "stills", directoryHint: .isDirectory)
let utc = TimeZone(identifier: "UTC")!
NSTimeZone.default = utc
// English words with a 24 hour clock, so the stills show times the way most of the world reads them.
let locale = Locale(identifier: "en_GB")
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = utc
calendar.locale = locale
let now = Date(timeIntervalSince1970: 1_795_854_660) // Sat 28 Nov 2026 08:31 UTC

// Two Claude accounts and two Codex accounts, the way a hub with fill-first routing looks: one
// busy, one waiting out a cooldown, one never used.
let accounts = [
    Account(id: AccountID(rawValue: "b"), provider: .claude, label: "claude-b@example.com", status: .active, requestsServed: 1_429, recentRequests: [0, 78, 143, 18]),
    Account(id: AccountID(rawValue: "a"), provider: .claude, label: "claude-a@example.com", status: .unavailable(until: now.addingTimeInterval(5_400)), requestsServed: 462, recentRequests: [12, 0, 0, 0]),
    Account(id: AccountID(rawValue: "c"), provider: .codex, label: "codex-c@example.com", status: .active, requestsServed: 2, recentRequests: [0, 0, 0, 0]),
    Account(id: AccountID(rawValue: "d"), provider: .codex, label: "codex-d@example.com", status: .active, requestsServed: 0, recentRequests: []),
]
let plans: [AccountID: String] = [AccountID(rawValue: "b"): "Max 20x", AccountID(rawValue: "a"): "Max 5x", AccountID(rawValue: "c"): "Plus"]
let quotas: [AccountID: [QuotaWindow]] = [
    AccountID(rawValue: "b"): [QuotaWindow(length: .weekly, usedPercent: 4, resetsAt: now.addingTimeInterval(6 * 86_400 - 12_660))],
    AccountID(rawValue: "a"): [
        QuotaWindow(length: .fiveHours, usedPercent: 100, resetsAt: now.addingTimeInterval(5_400)),
        QuotaWindow(length: .weekly, usedPercent: 71, resetsAt: now.addingTimeInterval(4 * 86_400 + 30_540)),
    ],
    AccountID(rawValue: "c"): [QuotaWindow(length: .seconds(2_592_000), usedPercent: 4, resetsAt: now.addingTimeInterval(27 * 86_400))],
    AccountID(rawValue: "d"): [QuotaWindow(length: .seconds(2_592_000), usedPercent: 0, resetsAt: nil)],
]
// Claude accounts pooled with an overflow; Codex accounts in pools of their own, one still learning.
let pools = Pool.resolve([
    Config.Pool(id: "claude", name: "Claude", accounts: ["b"], overflow: "claude-spare"),
    Config.Pool(id: "claude-spare", name: "Claude spare", accounts: ["a"]),
], accounts: accounts)
let today = calendar.startOfDay(for: now)
let week = [9.0, 14, 13, 4, 3, 12].enumerated().map { DayOutlook(start: today.addingTimeInterval(Double($0.offset) * 86_400), usualPercent: $0.element) }
let outlooks = [
    "claude": PoolOutlook(pool: "claude", runOutChance: 0.1, runsOutAt: nil, spareAtReset: [AccountID(rawValue: "b"): 38], days: week, usedToday: 3),
    "claude-spare": PoolOutlook(pool: "claude-spare", runOutChance: 0.8, runsOutAt: now.addingTimeInterval(3 * 86_400 + 5_400), spareAtReset: [AccountID(rawValue: "a"): 0]),
    "c": PoolOutlook(pool: "c", runOutChance: 0, runsOutAt: nil, spareAtReset: [AccountID(rawValue: "c"): 91]),
]
// Two weeks of use: busy weekdays, quiet weekends, today partway.
let fortnight = [31.0, 44, 52, 38, 47, 12, 6, 41, 58, 49, 55, 61, 9, 8].enumerated().map {
    DaySpend(start: today.addingTimeInterval(Double($0.offset - 13) * 86_400), dollars: $0.element)
}
// A usual weekday: quiet nights, a morning start, a busy afternoon.
let usualDay = [0, 0, 0, 0, 0, 0, 0.5, 2, 3.5, 4, 4.5, 4, 2.5, 4, 5, 5, 4.5, 3.5, 2, 1, 1.5, 1, 0.5, 0.0]
let stats = [
    "claude": PoolStats(
        pool: "claude", windowStart: now.addingTimeInterval(-86_400 - 12_660), spent: 102, spentToday: 8,
        models: [ModelSpend(model: "Opus", dollars: 74), ModelSpend(model: "Sonnet", dollars: 22), ModelSpend(model: "Haiku", dollars: 6)],
        pastDays: fortnight, usualToday: 6, todayHours: [0, 0, 0, 0, 0, 0, 0, 1.5, 6.5], usualHours: usualDay,
        dollarsPerPercent: 25.6, usualUsed: 2.5
    ),
    "claude-spare": PoolStats(
        pool: "claude-spare", windowStart: now.addingTimeInterval(-2 * 86_400 - 55_860), spent: 1_820, spentToday: 140,
        models: [ModelSpend(model: "Opus", dollars: 1_820)], pastDays: fortnight.map { DaySpend(start: $0.start, dollars: $0.dollars * 6) },
        usualToday: 60, todayHours: [0, 0, 0, 0, 0, 0, 12, 48, 80], usualHours: usualDay.map { $0 * 6 },
        dollarsPerPercent: 25.6, usualUsed: 52
    ),
    // Still learning what a percent is worth, so it reads in dollars.
    "c": PoolStats(
        pool: "c", windowStart: now.addingTimeInterval(-3 * 86_400), spent: 12, spentToday: 1,
        models: [ModelSpend(model: "gpt-5.3-codex", dollars: 12)], pastDays: fortnight.map { DaySpend(start: $0.start, dollars: $0.dollars / 10) },
        usualToday: 2, todayHours: [0, 0, 0, 0, 0, 0, 0, 0.4, 0.6], usualHours: usualDay.map { $0 / 10 }
    ),
]
let live = MenuContent(connection: .live, accounts: accounts, busy: AccountID(rawValue: "b"), quotas: quotas, plans: plans, now: now, pools: pools, outlooks: outlooks, stats: stats, locale: locale, timeZone: utc)
let unconfigured = MenuContent(connection: .notConfigured, accounts: [], busy: nil, quotas: [:], now: now, locale: locale, timeZone: utc)

/// A block set to a look, for the looks stills.
func looked(_ id: String, _ kind: Block.Kind, _ options: [String: String], width: Block.Width = .regular) -> Block {
    Block(id: id, kind: kind, width: width, options: options)
}

/// Draws a view offscreen at its own size, at 2x, with the given appearance.
@MainActor
func still(_ view: some View, appearance: NSAppearance.Name, to file: URL) throws {
    let host = NSHostingView(rootView: view
        // A still shows where things end up, never a frame partway through an animation.
        .transaction { $0.disablesAnimations = true }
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

/// The busy Claude pool partway through more use: used, spare at the reset, the chance it runs
/// out, and the hours used since the sample's last one. A refresh in the app moves the same way.
func later(used: Double, spare: Double, chance: Double, runsOut: Date? = nil, hours: [Double]) -> MenuContent {
    let busy = AccountID(rawValue: "b")
    let more = hours.reduce(0, +)
    var content = live
    content.quotas[busy] = [QuotaWindow(length: .weekly, usedPercent: used, resetsAt: now.addingTimeInterval(6 * 86_400 - 12_660))]
    content.outlooks["claude"]?.spareAtReset = [busy: spare]
    content.outlooks["claude"]?.runOutChance = chance
    content.outlooks["claude"]?.runsOutAt = runsOut
    content.outlooks["claude"]?.usedToday = 3 + more / 25.6
    content.stats["claude"]?.todayHours += hours
    content.stats["claude"]?.spentToday += more
    content.stats["claude"]?.spent += more
    if var days = content.stats["claude"]?.pastDays, let last = days.indices.last {
        days[last].dollars += more
        content.stats["claude"]?.pastDays = days
    }
    return content
}

if CommandLine.arguments.dropFirst().first == "motion" {
    let folder = URL(filePath: CommandLine.arguments.dropFirst(2).first ?? "motion", directoryHint: .isDirectory)
    // On track, then busier and busier until it runs out, then back as after a quiet spell.
    let steps = [
        live,
        later(used: 9, spare: 30, chance: 0.14, hours: [5]),
        later(used: 16, spare: 17, chance: 0.32, hours: [5, 9]),
        later(used: 27, spare: 0, chance: 0.7, runsOut: now.addingTimeInterval(2 * 86_400 + 49_200), hours: [5, 9, 14]),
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
            try still(MenuBarLabel(content: live).padding(.horizontal, 8).padding(.vertical, 4), appearance: appearance, to: folder.appending(path: "menu-bar.png"))
            // Every menu bar block at every width, one line each.
            for width in Block.Width.allCases {
                var content = live
                content.layout.menuBar = [Block.Kind.gauge, .name, .used, .outlook].map { Block(id: $0.rawValue, kind: $0, width: width) }
                try still(MenuBarLabel(content: content).padding(.horizontal, 8).padding(.vertical, 4), appearance: appearance, to: folder.appending(path: "menu-bar-\(width.rawValue).png"))
                content.layout.menuBar = [Block.Kind.pace, .perDay, .today, .spend, .models, .chance, .reset].map { Block(id: $0.rawValue, kind: $0, width: width) }
                try still(MenuBarLabel(content: content).padding(.horizontal, 8).padding(.vertical, 4), appearance: appearance, to: folder.appending(path: "menu-bar-stats-\(width.rawValue).png"))
                // Every stat block in the menu at this width.
                content.layout.menu = [Block.Kind.pace, .perDay, .today, .reset, .chance, .spend, .models, .pastDays].map { Block(id: $0.rawValue, kind: $0, width: width) }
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
                looked("light", .gauge, ["look": "light"]),
            ]
            try still(MenuBarLabel(content: looks).padding(.horizontal, 8).padding(.vertical, 4), appearance: appearance, to: folder.appending(path: "menu-bar-looks.png"))
            // Every block's other looks in the menu, two stills of them.
            looks.layout.menu = [
                looked("used-battery", .used, ["look": "battery", "count": "down"]),
                looked("used-cells", .used, ["look": "cells"]),
                looked("forecast", .outlook, ["look": "forecast"], width: .wide),
                looked("timeline", .outlook, ["look": "timeline"], width: .wide),
                Block(id: "timeline-out", kind: .outlook, subject: .pool("claude-spare"), width: .wide, options: ["look": "timeline"]),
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
                looked("gauge-light", .gauge, ["look": "light"]),
                looked("filling", .days, ["look": "filling"], width: .wide),
                Block(id: "filling-out", kind: .days, subject: .pool("claude-spare"), width: .wide, options: ["look": "filling"]),
                looked("heat", .pastDays, ["look": "heat"], width: .wide),
                Block(id: "pools-cells", kind: .pools, options: ["look": "cells", "answer": "used"]),
                Block(id: "accounts-battery", kind: .accounts, options: ["look": "battery"]),
            ]
            try still(MenuView(content: looks), appearance: appearance, to: folder.appending(path: "menu-looks-more.png"))
            // The pop-up over each pool: one on track, one running out, one still learning.
            for pool in pools where pool.id != "d" {
                try still(HoverView(content: live, pool: pool), appearance: appearance, to: folder.appending(path: "hover-\(pool.id).png"))
            }
            // The layout editor, with nothing selected (the palette) and with a block selected.
            for (name, selected) in [("editor", nil), ("editor-selected", "menu-outlook"), ("editor-menu-bar", "bar-outlook"), ("editor-tile", "menu-pace"), ("editor-pinned", "pinned"), ("editor-pools", "menu-pools"), ("editor-accounts", "menu-accounts")] as [(String, String?)] {
                var shown = live.layout
                shown.menu.insert(Block(id: "pinned", kind: .used, subject: .pool("claude-spare")), at: 1)
                try still(LayoutEditor(layout: .constant(shown), content: live, selection: selected).frame(width: 1100, height: 1100), appearance: appearance, to: folder.appending(path: "\(name).png"))
            }
            // Every kind's inspector at full length, on each surface it can go, so every setting
            // and its previews show; and every look a kind offers, drawn as the block draws it.
            for surface in [Surface.menu, .menuBar] {
                for kind in surface.kinds {
                    let block = Block(id: "inspected", kind: kind, width: surface == .menuBar ? .regular : .wide)
                    try still(InspectorStill(block: block, on: surface, content: live), appearance: appearance, to: folder.appending(path: "inspector/\(surface.rawValue)-\(kind.rawValue).png"))
                }
                for kind in LookSheet.kinds(on: surface) {
                    try still(LookSheet(kind: kind, on: surface, content: live), appearance: appearance, to: folder.appending(path: "looks/\(surface.rawValue)-\(kind.rawValue).png"))
                }
            }
            // The pools' names, with one given a short name of its own.
            var named = pools
            named[1].short = "S"
            try still(PoolNamesEditor(pools: named) { _, _, _ in }.frame(width: 440, height: 300), appearance: appearance, to: folder.appending(path: "pool-names.png"))
            // A pool that runs out, as the headline.
            var runningOut = live
            runningOut.layout.menu = [Block(kind: .outlook, subject: .pool("claude-spare"), width: .wide), Block(kind: .pools)]
            try still(MenuView(content: runningOut), appearance: appearance, to: folder.appending(path: "menu-running-out.png"))
        }
    } catch {
        FileHandle.standardError.write(Data("HubbarLook: \(error)\n".utf8))
        exit(1)
    }
}
