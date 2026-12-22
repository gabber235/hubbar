import Foundation
@testable import HubbarCore
import HubbarSample
import HubbarStage
@testable import HubbarUI
import Testing

@MainActor
struct MachineAndCreditReadingTests {
    let now = date("2026-12-05T08:31:00Z")

    @Test func machineAndCreditBlocksReportReadingsAndHideDollarSpendForSelfBookkeptPools() {
        let content = Sample.small
        #expect(Block(.spend, about: .pool("agy")).reading(content) == nil)
        #expect(Block(.models, about: .pool("agy")).reading(content) == nil)
        #expect(Block(.spend, about: .pool("agy")).figure(content) == nil)

        let cpu = Block(.cpu, about: .machine("mac-studio")).reading(content)
        #expect(cpu?.value == "72%")
        #expect(cpu?.tone == .tight)

        let mem = Block(.memory, about: .machine("mac-studio")).reading(content)
        #expect(mem?.tone == .tight)

        let credit = Block(.balance, about: .creditAccount("openrouter")).reading(content)
        #expect(credit?.value == "$42.50")
        #expect(credit?.tone == .tight)

        let burn = Block(.burn, about: .creditAccount("openrouter")).reading(content)
        #expect(burn?.value == "$5.50")
        #expect(BlockView.shows(Block(each: .machine), content))
        #expect(BlockView.shows(Block(shows: [.init(.threads), .init(.processes)], subject: .machine("mac-studio")), content))
        #expect(BlockView.shows(Block(each: .credit), content))
        #expect(BlockView.shows(Block(.breakdown, about: .creditAccount("openrouter")), content))

        // Critical runway (< 5d) turns red (.out), and spend-only credit snapshot formats 30d total.
        let critical = CreditSnapshot(sourceID: "c", provider: .anthropic, name: "Anthropic", observedAt: now, remainingDollars: 10, spentTodayDollars: 3, spent30dDollars: 90, runwayDays: 3)
        #expect(Block(.balance, about: .follow(.credit)).reading(of: critical)?.tone == .out)
        let spendOnly = CreditSnapshot(sourceID: "s", provider: .openAI, name: "OpenAI", observedAt: now, remainingDollars: nil, spentTodayDollars: 2, spent30dDollars: 120)
        #expect(Block(.balance, about: .follow(.credit)).reading(of: spendOnly)?.value == "$120")
    }
}
