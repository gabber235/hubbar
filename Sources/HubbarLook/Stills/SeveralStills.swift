import Foundation
import HubbarCore
import HubbarSample
import HubbarUI
import SwiftUI

/// Three machines, two credit accounts and a budget of two accounts, one of them with a long name.
private let several: MenuContent = {
    var content = Sample.live
    let studio = Sample.machines[0]
    var build = MachineState(id: "build", name: "Build Server Rotterdam 2", snapshot: studio.snapshot)
    build.snapshot.cpuPercent = 100
    build.snapshot.memoryUsedBytes = build.snapshot.memoryTotalBytes / 10 * 9
    build.snapshot.t3Threads = []
    build.snapshot.network = NetworkRate(receivedBytesPerSecond: 940_000, sentBytesPerSecond: 82_000)
    var mini = MachineState(id: "mini", name: "Mac Mini", snapshot: studio.snapshot)
    mini.snapshot.cpuPercent = 4
    mini.snapshot.disks = Array(studio.snapshot.disks.prefix(1))
    content.machines = [studio, build, mini]

    var anthropic = Sample.credits[0]
    (anthropic.sourceID, anthropic.provider, anthropic.name) = ("anthropic", .anthropic, "Anthropic API")
    (anthropic.remainingDollars, anthropic.runwayDays) = (9.4, 3)
    content.credits = [Sample.credits[0], anthropic]

    // The machine that stopped answering 12 minutes ago.
    content.sourceHealth["mini"] = .failed("The machine does not answer.")
    content.lastSeen["mini"] = Sample.now.addingTimeInterval(-720)

    content.savedResets = [AccountID(rawValue: "a"): SavedResets(count: 1, soonestExpiry: Sample.now.addingTimeInterval(5 * 86_400))]
    let budgets = [
        Config.Budget(id: "claude", name: "Claude for the whole team", steps: [.accounts(["b", "a"])]),
        Config.Budget(id: "c", name: "Codex", steps: [.accounts(["c"])]),
    ]
    content.pools = Pool.resolve(budgets: budgets, accounts: Sample.accounts)
    return content
}()

private func strip(_ blocks: [Block]) -> some View {
    MenuBarLabel(entry: MenuBarEntry(name: "Several", menuBar: blocks), content: several).padding(.horizontal, 8).padding(.vertical, 4)
}

private func column(_ blocks: [Block], width: Double = 320) -> MenuBarEntry {
    MenuBarEntry(name: "Several", columns: [MenuColumn(width: width, blocks: blocks)])
}

private let lists = [Block(each: .budget), Block(each: .machine), Block(each: .credit)]

/// Two or three of a kind, which must be easy to tell apart.
let severalStills: [Still] = [
    Still("several-bar-machines") { strip([Block(id: "cpu", .cpu, about: .each(.machine)), Block(id: "memory", .memory, about: .machine("build"))]) },
    // A block per machine, as a person adds them one by one.
    Still("several-bar-separate") {
        strip(["mac-studio", "mini"].flatMap { [Block(id: "\($0)-cpu", .cpu, about: .machine($0)), Block(id: "\($0)-memory", .memory, about: .machine($0))] })
    },
    Still("several-bar-budgets") { strip([Block(id: "all", .outlook, about: .each(.budget)), Block(id: "credit", .balance, about: .each(.credit))]) },
    Still("several-menu") { MenuView(content: several, entry: column(lists), refresh: {}) },
    Still("several-menu-narrow") { MenuView(content: several, entry: column(lists, width: 240), refresh: {}) },
    Still("several-menu-details") {
        MenuView(content: several, entry: column(["mac-studio", "build"].flatMap { id in [
            Block(id: "\(id)-cpu", .cpu, about: .machine(id)), Block(id: "\(id)-memory", .memory, about: .machine(id)),
            Block(id: "\(id)-network", .network, about: .machine(id), width: .wide),
        ] } + [Block(id: "or", .balance, about: .creditAccount("openrouter")), Block(id: "an", .balance, about: .creditAccount("anthropic"))]), refresh: {})
    },
]

/// What a menu says while its numbers are missing, late or wanted now, and in more contrast.
let stateStills: [Still] = [
    Still("menu-connecting") { MenuView(content: empty(.connecting), openStudio: { _ in }, refresh: {}) },
    Still("menu-failed") { MenuView(content: empty(.failed("The hub does not answer. Is it running?")), openStudio: { _ in }, refresh: {}) },
    Still("menu-no-numbers") { MenuView(content: empty(.live), openStudio: { _ in }, refresh: {}) },
    Still("menu-empty") { MenuView(content: Sample.live, entry: column([]), openStudio: { _ in }, refresh: {}) },
    Still("menu-refreshing") {
        var content = Sample.live
        content.refreshing = true
        return MenuView(content: content, entry: column([Block(each: .credit)]), refresh: {})
    },
    Still("menu-contrast", contrast: true) { MenuView(content: Sample.fiveHoursFull, refresh: {}) },
]

private func empty(_ connection: MenuContent.Connection) -> MenuContent {
    var content = Sample.unconfigured
    content.connection = connection
    return content
}
