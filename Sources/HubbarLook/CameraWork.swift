// How much work the studio does per step while its canvas pans and zooms, on a large canvas.
// Usage: HubbarLook camera-work [output folder]
//
// It plays 120 scroll steps, 120 zoom steps and 120 arrow keys, which pick the next box, through the app's own event path into a window
// behind every other window, and times all the main thread does from each until the next, and once
// more for what is left to do when the canvas comes to rest, in all and in one go. Build it with `-c release` for numbers
// that mean something. Reads of the layout count how often any part of the canvas was built again:
// moving the camera changes no layout, so a step of it should read it zero times.

import AppKit
import HubbarCore
import HubbarSample
import HubbarStage
import HubbarUI
import SwiftUI

/// A stage with 12 sources, 10 budgets, 5 menus of three columns and 3 hover panels.
@MainActor
private final class LargeStage {
    var layoutReads = 0
    private var layout: HubbarCore.Layout
    private let content: MenuContent
    private let budgets: [Config.Budget]

    init() {
        var content = Sample.live
        let hubs = (1 ... 5).map { SourceConfig.cliProxy(id: "hub-\($0)", name: "Hub \($0)", url: URL(string: "https://hub\($0).example.net")!) }
        let machines = (1 ... 4).map { SourceConfig(id: "machine-\($0)", kind: .machine, name: "Machine \($0)", options: ["url": "http://machine\($0).local:9410"]) }
        let credits = (1 ... 3).map { SourceConfig(id: "credits-\($0)", kind: .cloudCredits, name: "Credits \($0)", options: ["provider": "openrouter"]) }
        content.sources = hubs + machines + credits
        content.sourceHealth = Dictionary(uniqueKeysWithValues: content.sources.map { ($0.id, .live(Sample.now)) })
        content.machines = machines.map { MachineState(id: $0.id, name: $0.displayName, snapshot: Sample.machines[0].snapshot, history: Sample.machines[0].history) }

        budgets = (1 ... 10).map { Config.Budget(id: "budget-\($0)", name: "Budget \($0)", steps: [.accounts(["account-\($0)"])] + ($0 < 10 ? [.budget("budget-\($0 + 1)")] : [])) }
        content.accounts = (1 ... 10).map {
            Account(id: AccountID(rawValue: "account-\($0)"), provider: .claude, label: "account-\($0)@example.com", status: .active, requestsServed: 100, recentRequests: [1, 4, 9, 2], sourceID: "hub-\(($0 - 1) % 5 + 1)")
        }
        content.busy = content.accounts[0].id
        content.pools = Pool.resolve(budgets: budgets, accounts: content.accounts)
        for account in content.accounts { content.quotas[account.id] = Sample.quotas[AccountID(rawValue: "a")] }
        for pool in content.pools {
            content.outlooks[pool.id] = PoolOutlook(pool: pool.id, runOutChance: 0.2, runsOutAt: nil, spareAtReset: [pool.accounts[0]: 30], days: Sample.week, usedToday: 3)
            content.stats[pool.id] = Sample.stats["claude"]
        }

        let menus = (1 ... 5).map { menu in
            MenuBarEntry(id: "menu-\(menu)", name: "Menu \(menu)", menuBar: [Block(.name, width: .compact), Block(.outlook)], columns: [
                MenuColumn(id: "\(menu)-a", title: "Quotas", blocks: [Metric.outlook, .pace, .perDay, .days, .today, .pastDays].map { Block($0, about: .pool("budget-\(menu)"), width: .wide) }),
                MenuColumn(id: "\(menu)-b", title: "Machine", blocks: [Metric.cpu, .memory, .disk, .processes].map { Block($0, about: .machine("machine-\((menu - 1) % 4 + 1)"), width: .wide) }),
                MenuColumn(id: "\(menu)-c", title: "All", blocks: [Block(each: .budget), Block(each: .account)]),
            ])
        }
        let panels = (1 ... 3).map { HoverPanelLayout(id: "panel-\($0)", name: "Panel \($0)", trigger: .pool, blocks: Sample.live.layout.hoverPanels[0].blocks.map { Block(shows: $0.shows, subject: $0.subject, width: $0.width) }) }
        layout = HubbarCore.Layout(items: menus, hoverPanels: panels)
        let world = StudioWorld(sources: content.sources, accounts: content.accounts, inUsePoolID: content.pool(.inUse)?.id)
        layout.canvas.replacePositions(with: StudioGraph.arrangedPositions(
            sources: content.sources, pools: StudioCanvas.cardPools(content.pools, budgets: budgets),
            items: layout.items, hoverPanels: layout.hoverPanels,
            links: StudioCanvas.links(in: StudioDocument(budgets: budgets, layout: layout), world: world)
        ).positions)
        content.layout = layout
        self.content = content
    }

    var studio: some View {
        InfiniteCanvasStudio(
            layout: Binding(get: { self.layoutReads += 1; return self.layout }, set: { self.layout = $0 }),
            content: content, configuredBudgets: budgets, thisMac: "Mac Studio"
        )
    }
}

@MainActor
func measureCameraWork(to folder: URL?) async throws {
    let stage = LargeStage()
    let size = CGSize(width: 1440, height: 900)
    let host = NSHostingView(rootView: stage.studio
        .pinnedToSample()
        .frame(width: size.width, height: size.height))
    host.frame = CGRect(origin: .zero, size: size)
    host.appearance = NSAppearance(named: .darkAqua)
    let window = QuietWindow(content: host)
    window.showBehindEverything()
    try await Task.sleep(for: .seconds(2))

    /// Handles everything waiting for the app and draws it, as one turn of its run loop does.
    func turn() {
        while let event = NSApp.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
        RunLoop.main.run(mode: .default, before: .distantPast)
        window.displayIfNeeded()
        CATransaction.flush()
    }
    func save(_ name: String) throws {
        guard let folder, let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "\(name).png"))
    }
    func play(_ name: String, event make: (Int) -> NSEvent?) async throws {
        try await Task.sleep(for: .milliseconds(500))
        turn()
        stage.layoutReads = 0
        var times: [Double] = []
        var rests: [Double] = [], holds: [Double] = []
        for step in 0 ..< 120 {
            guard let event = make(step) else { throw CocoaError(.featureUnsupported) }
            NSApp.postEvent(event, atStart: false)
            let start = threadSeconds()
            turn()
            // What a clock of the studio's own does before the next event counts too.
            try await Task.sleep(for: .milliseconds(8))
            times.append((threadSeconds() - start) * 1000)
            // It rests at the far end and again back at the start.
            guard step % 60 == 59 else { continue }
            let resting = threadSeconds(), end = ContinuousClock.now + .milliseconds(700)
            // Woken between two pieces of work, this sees how long the longest one held up a click.
            var last = resting, longest = 0.0
            while ContinuousClock.now < end {
                try await Task.sleep(for: .milliseconds(1))
                let now = threadSeconds()
                longest = max(longest, now - last)
                last = now
            }
            rests.append((last - resting) * 1000)
            holds.append(longest * 1000)
            if step == 59 { try save("\(name)-far") }
        }
        let reads = stage.layoutReads
        times.sort()
        let mean = times.reduce(0, +) / Double(times.count)
        print(String(format: "%@  mean %.2f ms  median %.2f ms  95th %.2f ms  worst %.2f ms  layout reads per step %.1f  coming to rest %.1f ms, at most %.1f ms at once",
                     name.padding(toLength: 5, withPad: " ", startingAt: 0), mean, times[60], times[113], times[119], Double(reads) / 120, rests.reduce(0, +) / 2, holds.reduce(0, +) / 2))
        try save(name)
    }
    try save("start")
    // Out and back, so the canvas ends where it began.
    let middle = CGPoint(x: 700, y: 430)
    try await play("pan") { scrollEvent(in: window, at: middle, x: $0 < 60 ? -9 : 9, y: $0 < 60 ? -6 : 6, flags: []) }
    try await play("zoom") { scrollEvent(in: window, at: middle, x: 0, y: $0 < 60 ? 4 : -4, flags: .command) }
    try await play("pick") { step in
        // Down and up a column, so nearly every key picks another box.
        let down = step / 6 % 2 == 0
        return NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: down ? "\u{F701}" : "\u{F700}", charactersIgnoringModifiers: down ? "\u{F701}" : "\u{F700}", isARepeat: false, keyCode: down ? 125 : 126
        )
    }
    window.orderOut(nil)
}

/// The main thread's own processor time, so other work on the Mac does not count.
private func threadSeconds() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9
}

/// A trackpad scroll in `window`. A mouse move made for the window carries that window; turned into
/// a scroll it still does, where one made from scratch goes to whatever window is in front.
@MainActor
private func scrollEvent(in window: NSWindow, at point: CGPoint, x: Int64, y: Int64, flags: NSEvent.ModifierFlags) -> NSEvent? {
    let move = NSEvent.mouseEvent(
        with: .mouseMoved, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
    )?.cgEvent
    guard let move else { return nil }
    move.type = .scrollWheel
    move.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    move.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: y)
    move.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: x)
    return NSEvent(cgEvent: move)
}
