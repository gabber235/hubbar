import Foundation
import Testing
@testable import HubbarCore

/// What one list row says for a whole budget: one row per budget, and dollars for credits.
struct BudgetStandingTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    /// Claude uses Main, then Spare, then OpenRouter credits.
    private let claude = Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["a"]), .accounts(["b"]), .credits("or")])

    private func account(_ id: String) -> Account {
        Account(id: AccountID(rawValue: id), provider: .claude, label: "\(id)@example.com", status: .active, requestsServed: 0, recentRequests: [])
    }

    private var pools: [Pool] {
        Pool.resolve(budgets: [claude], accounts: [account("a"), account("b"), account("c")])
    }

    private func outlook(_ pool: String, out: Date? = nil, spare: [String: Double]) -> PoolOutlook {
        PoolOutlook(pool: pool, runOutChance: out == nil ? 0 : 1, runsOutAt: out, spareAtReset: Dictionary(uniqueKeysWithValues: spare.map { (AccountID(rawValue: $0.key), $0.value) }))
    }

    private func standing(_ outlooks: [PoolOutlook], credits: [String: Double] = ["or": 40]) -> BudgetStanding {
        let lead = pools.first { $0.id == "claude" }!
        return BudgetStanding.of(lead, pools: pools, outlooks: Dictionary(uniqueKeysWithValues: outlooks.map { ($0.pool, $0) }), credits: credits)
    }

    /// The later steps of a budget are not rows of their own; an account no budget names is.
    @Test func onlyTheFirstStepOfABudgetLeadsARow() {
        #expect(pools.filter(\.leadsItsBudget).map(\.id) == ["claude", "c"])
    }

    @Test func aStepThatLastsToTheResetGivesItsSpare() {
        #expect(standing([outlook("claude", out: now, spare: ["a": 0]), outlook("claude/2", spare: ["b": 30])]) == .spare(30))
    }

    /// The credits step's spare is a percent of its balance, so the row says dollars, never above
    /// the balance.
    @Test func creditsInUseAtTheResetGiveDollarsLeft() {
        let outlooks = [
            outlook("claude", out: now, spare: ["a": 0]),
            outlook("claude/2", out: now.addingTimeInterval(3_600), spare: ["b": 0]),
            outlook("claude/3", spare: ["credits:or": 25]),
        ]
        #expect(standing(outlooks) == .creditsLeft(10))
        #expect(standing(outlooks, credits: [:]) == .creditsPay)
        #expect(standing([outlooks[0], outlooks[1], outlook("claude/3", spare: ["credits:or": 131])]) == .creditsLeft(40))
    }

    @Test func aBudgetWhoseStepsAllRunOutSaysWhenTheLastDoes() {
        let last = now.addingTimeInterval(7_200)
        let outlooks = [
            outlook("claude", out: now, spare: ["a": 0]),
            outlook("claude/2", out: now.addingTimeInterval(3_600), spare: ["b": 0]),
            outlook("claude/3", out: last, spare: ["credits:or": 0]),
        ]
        #expect(standing(outlooks) == .runsOut(last))
    }

    @Test func aStepWithoutAnOutlookYetIsLearning() {
        #expect(standing([outlook("claude", out: now, spare: ["a": 0])]) == .learning)
    }
}
