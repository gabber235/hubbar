import Foundation
import SwiftUI
import Testing
@testable import HubbarCore
@testable import HubbarUI

/// Blocks put together from any metric, subject and look: what they add up to, and which hover
/// panel opens over them.
@MainActor
struct ComposedBlockTests {
    let now = Date(timeIntervalSince1970: 1_795_854_660)

    func machine(_ id: String, cpu: Double, cores: Int) -> MachineState {
        MachineState(id: id, name: id, snapshot: MachineSnapshot(hostname: id, observedAt: now, cpuPercent: cpu, cpuCores: cores, memoryUsedBytes: 4 << 30, memoryTotalBytes: 16 << 30, network: NetworkRate(receivedBytesPerSecond: 1_000_000, sentBytesPerSecond: 500_000)),
                     history: [cpu / 2, cpu].map { MachineSample(observedAt: now, cpuPercent: $0, memoryUsedBytes: 1 << 30, memoryTotalBytes: 16 << 30) })
    }

    func content() -> MenuContent {
        let day = { (value: Double) in [CreditDaySpend(start: now, dollars: value)] }
        return MenuContent(
            connection: .live, accounts: [], busy: nil, quotas: [:], now: now,
            machines: [machine("Build One", cpu: 20, cores: 8), machine("Render", cpu: 80, cores: 24)],
            credits: [
                CreditSnapshot(sourceID: "router", provider: .openRouter, name: "Router", observedAt: now, remainingDollars: 30, spent30dDollars: 40, dailySpend: day(2), dailyBurnRate: 2, runwayDays: 15),
                CreditSnapshot(sourceID: "cloud", provider: .openAI, name: "Cloud", observedAt: now, spent30dDollars: 85.5, dailySpend: day(3), dailyBurnRate: 3),
            ]
        )
    }

    @Test func aStripMixesMachinesAndABalance() {
        let strip = [Block(.cpu, about: .each(.machine), width: .compact), Block(.balance, about: .creditAccount("router"), width: .compact)]
        #expect(MenuBarStrip.summary(blocks: strip, content: content()) == "Build One CPU 20%, Render CPU 80%, Router $30.00 left")
    }

    @Test func aListShowsTheMetricsItIsGiven() {
        let list = Block(shows: [.init(.cpu, ["look": "line"]), .init(.network)], subject: .each(.machine))
        let uses = list.uses(on: .menu)
        let machine = content().machines[0]
        #expect(uses[0].figure(uses[0].readings(of: machine, content())[0]) == .line([10, 20], color: Palette.used))
        #expect(ListRow.text(uses[1].readings(of: machine, content()), uses[1].info?.rowTitle) == "↓ 1.0 MB/s ↑ 500 KB/s")
        #expect(list.takesRow)
    }

    @Test func everythingOfAKindAddsUp() {
        let spend = Block(.spend, about: .all(.credit)).reading(content())
        #expect(spend?.value == "$126")
        #expect(spend?.graph[.columns] == .columns(Series(values: [5], points: spend?.graph[.columns].flatMap { if case let .columns(series) = $0 { series.points } else { nil } } ?? [])))
        // Weighed by cores: (20 * 8 + 80 * 24) / 32.
        #expect(Block(.cpu, about: .all(.machine)).reading(content())?.value == "65%")
        // Only the prepaid account runs out, and at its own rate.
        #expect(Block(.runway, about: .all(.credit)).reading(content())?.value == "15d")
        // Quotas of different sizes do not add up.
        #expect(!BlockView.shows(Block(.used, about: .all(.budget)), StudioAndBlocksViewTests().richContent()))
    }

    @Test func aBudgetAndItsCreditsShareAMenu() {
        let rich = StudioAndBlocksViewTests().richContent()
        let blocks = [Block(.outlook, about: .pool("claude"), width: .wide), Block(.balance, about: .creditAccount("openrouter"))]
        #expect(blocks.allSatisfy { BlockView.shows($0, rich) })
    }

    @Test func aPanelOnlyOpensOverWhatItIsAbout() {
        var layout = Layout.standard
        #expect(layout.hoverPanel(about: .budget, picked: [nil, "pool-default"])?.id == "pool-default")
        // The budget panel is this menu's own, but says nothing about a machine.
        #expect(layout.hoverPanel(about: .machine, picked: [nil, "pool-default"])?.trigger == .machine)
        #expect(layout.hoverPanel(about: .credit, picked: ["pool-default"])?.trigger == .creditAccount)
        let own = layout.addHoverPanel(name: "Mine", trigger: .machine, blocks: [Block(.cpu, about: .follow(.machine))])
        #expect(layout.hoverPanel(about: .machine, picked: ["pool-default"])?.id == own)
        // One picked by name for any row opens everywhere.
        let any = layout.addHoverPanel(name: "Any", trigger: .custom)
        #expect(layout.hoverPanel(about: .credit, picked: [any])?.id == any)
        layout.removeHoverPanel("pool-default")
        #expect(layout.hoverPanel(about: .budget) == nil)
    }

    @Test func aHoveredRowIsWhatItsPanelIsAbout() {
        let cpu = Block(.cpu, about: .machine("other"))
        #expect(cpu.hovering(.machine("Render"))?.subject == .machine("Render"))
        #expect(cpu.hovering(.pool("claude")) == nil)
        #expect(Block(each: .account).hovering(.pool("claude"))?.subject == .each(.account))
    }

    @Test func aPanelMadeForOtherRowsStartsWithThose() {
        var panel = Layout.standard.hoverPanels[0]
        panel.open(over: .creditAccount)
        #expect(panel.blocks.flatMap(\.shows).map(\.metric) == [.balance, .burn, .breakdown])
        #expect(Set(panel.blocks.map(\.id)).isDisjoint(with: ["credit-balance"]))
    }
}
