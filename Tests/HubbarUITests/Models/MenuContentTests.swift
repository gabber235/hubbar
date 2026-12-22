import Foundation
import HubbarUI
import Testing
@testable import HubbarCore

struct MenuContentTests {
    let a = AccountID(rawValue: "a")
    let b = AccountID(rawValue: "b")

    func content(busy: AccountID?) -> MenuContent {
        let accounts = [a, b].map { Account(id: $0, provider: .claude, label: "\($0)@example.com", status: .active, requestsServed: 0, recentRequests: []) }
        return MenuContent(
            connection: .live, accounts: accounts, busy: busy,
            quotas: [a: [QuotaWindow(length: .weekly, usedPercent: 20, resetsAt: nil)], b: [QuotaWindow(length: .weekly, usedPercent: 60, resetsAt: nil)]],
            now: Date(),
            pools: [Pool(id: "one", name: "One", accounts: [a]), Pool(id: "both", name: "Both", accounts: [b])]
        )
    }

    @Test func inUseFollowsTheBusyAccountsPool() {
        #expect(content(busy: b).pool(.inUse)?.id == "both")
        #expect(content(busy: nil).pool(.inUse)?.id == "one")
        #expect(content(busy: a).pool(.pool("both"))?.id == "both")
        #expect(content(busy: a).pool(.pool("gone")) == nil)
    }

    /// A list of budgets shows a budget of two steps once, under its first step, and an account in
    /// no budget as a row of its own.
    @Test func budgetRowsListEachBudgetOnce() {
        let c = AccountID(rawValue: "c")
        let accounts = [a, b, c].map { Account(id: $0, provider: .claude, label: "\($0)@example.com", status: .active, requestsServed: 0, recentRequests: []) }
        let budgets = [Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["a"]), .accounts(["b"])])]
        let content = MenuContent(connection: .live, accounts: accounts, busy: nil, quotas: [:], now: Date(), pools: Pool.resolve(budgets: budgets, accounts: accounts))
        #expect(content.pools.count == 3)
        #expect(content.budgetRows.map(\.id) == ["claude", "c"])
        // A block about a later step, or following an account in one, belongs to its budget's row.
        #expect(content.budgetRow(.pool("claude/2"))?.id == "claude")
        #expect(content.budgetRow(.pool("c"))?.id == "c")
        var busyLater = content
        busyLater.busy = b
        #expect(busyLater.pool(.inUse)?.id == "claude/2")
        #expect(busyLater.budgetRow(.inUse)?.id == "claude")
    }

    @Test func poolUseIsTheMembersAverage() {
        let pool = Pool(id: "p", name: "P", accounts: [a, b, AccountID(rawValue: "unknown")])
        #expect(content(busy: a).used(pool) == 40)
    }
}
