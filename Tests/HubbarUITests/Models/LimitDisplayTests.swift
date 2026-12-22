import Foundation
@testable import HubbarCore
@testable import HubbarUI
import Testing

/// Every limit shows by default, and one number never looks fine while a short limit holds an
/// account back.
@MainActor
struct LimitDisplayTests {
    let now = Date(timeIntervalSince1970: 1_795_854_660) // Sat 28 Nov 2026 08:31 UTC
    let a = AccountID(rawValue: "a"), b = AccountID(rawValue: "b")

    func short(_ used: Double) -> QuotaWindow { QuotaWindow(length: .fiveHours, usedPercent: used, resetsAt: now + 5_400) }
    func weekly(_ used: Double, _ scope: LimitScope = .everything) -> QuotaWindow { QuotaWindow(length: .weekly, scope: scope, usedPercent: used, resetsAt: now + 4 * 86_400) }

    func content(_ limits: [QuotaWindow], _ others: [QuotaWindow]? = nil, budgets: [Config.Budget]? = nil) -> MenuContent {
        let quotas = [a: limits].merging(others.map { [b: $0] } ?? [:]) { $1 }
        let accounts = quotas.keys.sorted { $0.rawValue < $1.rawValue }.map {
            Account(id: $0, provider: .claude, label: "\($0)@example.com", status: .active, requestsServed: 0, recentRequests: [])
        }
        let together = Config.Budget(id: "p", name: "P", steps: [.accounts(accounts.map(\.id.rawValue))])
        return MenuContent(
            connection: .live, accounts: accounts, busy: a, quotas: quotas, now: now,
            pools: Pool.resolve(budgets: budgets ?? [together], accounts: accounts),
            outlooks: ["p": PoolOutlook(pool: "p", runOutChance: 0.1, runsOutAt: nil, spareAtReset: [a: 38])],
            locale: Locale(identifier: "en_GB"), timeZone: TimeZone(identifier: "UTC")!
        )
    }

    func bar(_ metric: Metric, _ content: MenuContent, _ options: [String: String] = [:]) -> String {
        MenuBarStrip.summary(blocks: [Block(metric, options: options)], content: content)
    }

    func menu(_ metric: Metric, _ content: MenuContent, _ options: [String: String] = [:]) -> [Reading] {
        let block = Block(metric, options: options)
        return block.uses(on: .menu)[0].readings(of: content.pools[0], content)
    }

    @Test func aMenuShowsEveryLimitWithItsNameAmountAndReset() {
        let content = content([short(100), weekly(41), weekly(63, .only("Opus"))])
        let used = menu(.used, content)
        #expect(used.map { $0.window?.label } == ["5-hour", "Weekly", "Weekly Opus"])
        #expect(used.map(\.value) == ["100%", "41%", "63%"])
        #expect(used.map(\.caption) == ["resets 10:01", "resets Wed 08:31", "resets Wed 08:31"])
        #expect(menu(.reset, content).map(\.value) == ["10:01", "Wed", "Wed"])
        #expect(menu(.used, content, ["window": "weekly"]).map(\.value) == ["41%"])
    }

    @Test func theMenuBarNamesTheShortLimitThatBlocks() {
        #expect(bar(.used, content([short(100), weekly(41)])) == "5-hour used full, back 10:01")
        #expect(bar(.used, content([short(92), weekly(41)])) == "5-hour used 92%, resets 10:01")
        #expect(bar(.used, content([short(30), weekly(41)])) == "Used 41% used")
        #expect(bar(.outlook, content([short(100), weekly(41)])) == "P 5h full, back 10:01")
        #expect(bar(.outlook, content([short(30), weekly(41)])) == "P 38% spare")
        // Chosen by hand it stays the weekly one.
        #expect(bar(.used, content([short(100), weekly(41)]), ["window": "weekly"]) == "Used 41% used")
    }

    @Test func theWordInTheMenuBarNeverHidesWhenItIsBack() {
        let content = content([short(92), weekly(41)])
        let use = Block(.used, options: ["word": "on"]).uses(on: .menuBar)[0]
        #expect(use.readings(of: content.pools[0], content).map(use.suffix) == [", resets 10:01"])
    }

    @Test func aFullWeekMattersMoreThanAFullShortLimit() {
        #expect(content([short(100), weekly(100)]).hold([a]) == nil)
    }

    @Test func aBudgetIsHeldBackOnlyWhenNoAccountHasRoom() {
        #expect(content([short(100), weekly(41)], [short(10), weekly(20)]).hold([a, b]) == nil)
        #expect(content([short(100), weekly(41)], [weekly(20)]).hold([a, b]) == nil)
        #expect(content([short(100), weekly(41)], [short(10), weekly(100)]).hold([a, b])?.length == .fiveHours)
        var disabled = content([short(100), weekly(41)], [weekly(0)])
        disabled.accounts[1] = Account(id: b, provider: .claude, label: "b@example.com", status: .disabled, requestsServed: 0, recentRequests: [])
        #expect(disabled.hold([a, b])?.isFull == true)
    }

    @Test func aModelsLimitIsNoPartOfTheGeneralAverageAndBlocksNothing() {
        let content = content([weekly(20), weekly(100, .only("Opus"))], [weekly(40)])
        #expect(content.windows(for: content.pools[0]).map(\.usedPercent) == [30, 100])
        #expect(content.used(content.pools[0], window: .tightest) == 30)
        #expect(content.hold([a]) == nil)
    }

    @Test func aLimitThatResetSinceItWasReadHoldsNothing() {
        var content = content([short(100), weekly(41)])
        content.now = now + 6_000
        #expect(content.hold([a]) == nil)
    }

    @Test func aRowSpeaksForAllStepsOfItsBudget() {
        let steps = [Config.Budget(id: "p", name: "P", steps: [.accounts(["a"]), .accounts(["b"])])]
        let open = content([short(100), weekly(41)], [weekly(20)], budgets: steps)
        #expect(open.answer(open.pools[0]) == "38% spare")
        let held = content([short(100), weekly(41)], [short(100), weekly(20)], budgets: steps)
        #expect(held.answer(held.pools[0]) == "5h full, back 10:01")
    }

    @Test func anAccountWithoutAFiveHourLimitSaysSo() {
        let content = content([weekly(20)])
        let reading = menu(.used, content, ["window": "short"])
        #expect(reading.map(\.value) == ["none"])
        #expect(reading.first?.help == "P reports no 5-hour limit.")
        #expect(menu(.reset, content, ["window": "short"]).map(\.value) == ["none"])
        #expect(menu(.used, content).map { $0.window?.label } == ["Weekly"])
        // Nothing read yet is not the same as no such limit.
        #expect(menu(.used, self.content([]), ["window": "short"]).isEmpty)
    }

    @Test func savedResetsShowOnlyWhenThereAreAny() {
        var content = content([weekly(20)], [weekly(20)])
        let block = Block(.savedResets)
        #expect(!BlockView.shows(block, content))
        content.savedResets = [a: SavedResets(count: 0)]
        #expect(!BlockView.shows(block, content))
        content.savedResets = [a: SavedResets(count: 2, soonestExpiry: date("2026-12-09T00:00:00Z")), b: SavedResets(count: 1)]
        #expect(block.reading(content)?.value == "3")
        #expect(block.reading(content)?.caption == "first expires Wed 9 Dec")
        #expect(block.reading(content)?.help.contains("not known") == false)
        let undated = Block(.savedResets, about: .one(.account, "b")).reading(content)
        #expect(undated?.value == "1")
        #expect(undated?.caption == nil)
        #expect(undated?.help.contains("When they expire is not known.") == true)
        #expect(bar(.savedResets, content) == "Saved resets 3 saved")
    }
}
