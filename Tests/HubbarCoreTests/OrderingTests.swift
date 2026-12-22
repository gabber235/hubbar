import Foundation
@testable import HubbarCore
import Testing

struct OrderingTests {
    let now = date("2026-12-06T00:30:00Z")

    @Test func aChosenOrderIsKeptAndTheRestFollowsIt() throws {
        let a = Account(id: AccountID(rawValue: "a"), provider: .claude, label: "a@example.com", status: .active, requestsServed: 50, recentRequests: [5], sourceID: "hub")
        let b = Account(id: AccountID(rawValue: "b"), provider: .claude, label: "b@example.com", status: .active, requestsServed: 10, recentRequests: [1], sourceID: "hub")
        let c = Account(id: AccountID(rawValue: "c"), provider: .antigravity, label: "Gemini", status: .active, requestsServed: 0, recentRequests: [], sourceID: "antigravity")

        var agg = SourceAggregator()
        agg.observe(SourceSnapshot(sourceID: "hub", observedAt: now, accounts: [a, b], quotas: [:], plans: [:], activeAccounts: [a.id]))
        agg.observe(SourceSnapshot(sourceID: "antigravity", observedAt: now, accounts: [c], quotas: [:], plans: [:], activeAccounts: []))

        #expect(agg.orderedAccounts.map(\.id) == [a.id, b.id, c.id])
        #expect(agg.orderedAccounts(customOrder: ["c", "b"]).map(\.id) == [c.id, b.id, a.id])

        let pools = Pool.resolve(budgets:
            [Config.Budget(id: "main", name: "Main", steps: [.accounts(["a"])])],
            accounts: [a, b, c],
            order: ["c", "main"]
        )
        #expect(pools.map(\.id) == ["c", "main", "b"])

        let config = Config(poolOrder: ["c", "main"], accountOrder: ["c", "b", "a"])
        let decoded = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(config))
        #expect(decoded.poolOrder == ["c", "main"])
        #expect(decoded.accountOrder == ["c", "b", "a"])
    }
}
