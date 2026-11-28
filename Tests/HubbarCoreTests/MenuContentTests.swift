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

    @Test func poolUseIsTheMembersAverage() {
        let pool = Pool(id: "p", name: "P", accounts: [a, b, AccountID(rawValue: "unknown")])
        #expect(content(busy: a).used(pool) == 40)
    }
}
