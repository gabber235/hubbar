import Foundation
import Testing
@testable import HubbarCore

/// Budgets: one idea for "accounts that act as one" and "what takes over when it runs out". A
/// budget is a list of steps used in order; a step is a group of accounts used together, a credits
/// balance, or another budget.
struct BudgetTests {
    private func account(_ id: String, provider: Provider = .claude) -> Account {
        Account(id: AccountID(rawValue: id), provider: provider, label: "\(id)@example.com", status: .active, requestsServed: 0, recentRequests: [])
    }

    private let oldPools = [
        Config.Pool(id: "claude", name: "Claude", accounts: ["b"], overflow: "claude-spare"),
        Config.Pool(id: "claude-spare", name: "Claude spare", accounts: ["a"]),
    ]

    @Test func savedPoolsBecomeBudgets() {
        let budgets = Config.Budget.migrate(oldPools)
        #expect(budgets == [
            Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["b"]), .budget("claude-spare")]),
            Config.Budget(id: "claude-spare", name: "Claude spare", steps: [.accounts(["a"])]),
        ])
    }

    /// Everything shown today keeps working: converted budgets resolve to the very pools the old
    /// settings did, with the same ids, members and overflow.
    @Test func convertedBudgetsResolveToTheSamePools() {
        let accounts = [account("a"), account("b"), account("c", provider: .codex)]
        let after = Pool.resolve(budgets: Config.Budget.migrate(oldPools), accounts: accounts)
        #expect(after == [
            Pool(id: "claude", name: "Claude", accounts: [AccountID(rawValue: "b")], overflow: "claude-spare", budget: "claude"),
            Pool(id: "claude-spare", name: "Claude spare", accounts: [AccountID(rawValue: "a")], budget: "claude-spare"),
            Pool(id: "c", name: "c", accounts: [AccountID(rawValue: "c")]),
        ])
    }

    @Test func stepsAfterTheFirstChainInOrderEndingInCredits() throws {
        let budget = Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["b"]), .accounts(["a"]), .credits("openrouter")])
        let pools = Pool.resolve(budgets: [budget], accounts: [account("a"), account("b")])
        #expect(pools.map(\.id) == ["claude", "claude/2", "claude/3"])
        #expect(pools.map(\.overflow) == ["claude/2", "claude/3", nil])
        #expect(pools[0].accounts == [AccountID(rawValue: "b")])
        let credits = try #require(pools.last)
        #expect(credits.accounts.isEmpty)
        #expect(credits.credits == "openrouter")
        #expect(credits.name == "Claude")
    }

    /// A budget can only hand over to another budget, or to credits, as its last step: a shared
    /// budget has one way to go on once it runs out, so nothing can follow it.
    @Test func budgetsThatCannotWorkSayWhy() {
        let spare = Config.Budget(id: "spare", name: "Spare", steps: [.accounts(["a"])])
        func problem(_ steps: [Config.Budget.Step], _ others: [Config.Budget] = [spare]) -> String? {
            Config.Budget.problem(in: [Config.Budget(id: "main", name: "Main", steps: steps)] + others)
        }
        #expect(problem([.accounts(["b"]), .budget("spare")]) == nil)
        #expect(problem([.accounts(["b"]), .credits("or")]) == nil)
        #expect(problem([.budget("spare"), .accounts(["b"])])?.contains("last") == true)
        #expect(problem([.credits("or"), .accounts(["b"])])?.contains("last") == true)
        #expect(problem([.budget("spare")])?.contains("no accounts or credits") == true)
        let loop = Config.Budget(id: "spare", name: "Spare", steps: [.accounts(["a"]), .budget("main")])
        #expect(problem([.accounts(["b"]), .budget("spare")], [loop])?.contains("circle") == true)
    }

    /// The old studio let a pool overflow into a lone account's pool, and the old settings ignored
    /// overflow into itself or in a circle. Converted, those still work and can still be edited.
    @Test func oddSavedOverflowsConvertToBudgetsThatWork() {
        let pools = [
            Config.Pool(id: "claude", name: "Claude", accounts: ["b"], overflow: "a"),
            Config.Pool(id: "self", name: "Self", accounts: ["c"], overflow: "self"),
            Config.Pool(id: "x", name: "X", accounts: ["d"], overflow: "y"),
            Config.Pool(id: "y", name: "Y", accounts: ["e"], overflow: "x"),
        ]
        let budgets = Config.Budget.migrate(pools)
        #expect(Config.Budget.problem(in: budgets) == nil)
        #expect(budgets.map(\.steps) == [
            [.accounts(["b"]), .budget("a")],
            [.accounts(["c"])],
            [.accounts(["d"]), .budget("y")],
            [.accounts(["e"])],
        ])
        let resolved = Pool.resolve(budgets: budgets, accounts: ["a", "b", "c", "d", "e"].map { account($0) })
        #expect(resolved.first { $0.id == "claude" }?.overflow == "a")
    }

    /// Removing a pool removes the step it plays out as; the budget goes once no accounts or credits
    /// are left, with the steps that handed over to it.
    @Test func removingAPoolRemovesItsStep() {
        let main = Config.Budget(id: "main", name: "Main", steps: [.accounts(["b"]), .accounts(["a"]), .credits("or")])
        let other = Config.Budget(id: "other", name: "Other", steps: [.accounts(["c"]), .budget("main")])
        #expect(Config.Budget.removing("main/2", from: [main, other]) == [
            Config.Budget(id: "main", name: "Main", steps: [.accounts(["b"]), .credits("or")]),
            other,
        ])
        #expect(Config.Budget.removing("main", from: [main, other])[0].steps == [.accounts(["a"]), .credits("or")])
        let lone = Config.Budget(id: "lone", name: "Lone", steps: [.accounts(["d"]), .budget("main")])
        #expect(Config.Budget.removing("lone", from: [main, lone]) == [main])
        #expect(Config.Budget.removing("main", from: [Config.Budget(id: "main", name: "Main", steps: [.accounts(["b"])]), other]) == [
            Config.Budget(id: "other", name: "Other", steps: [.accounts(["c"])]),
        ])
    }

    /// The config file is meant to be edited by hand, so steps read as plain keys.
    @Test func stepsSaveAsPlainKeys() throws {
        let budget = Config.Budget(id: "main", name: "Main", steps: [.accounts(["b"]), .credits("or")])
        let json = try #require(String(data: JSONEncoder().encode(budget.steps), encoding: .utf8))
        #expect(json == #"[{"accounts":["b"]},{"credits":"or"}]"#)
        let read = try JSONDecoder().decode([Config.Budget.Step].self, from: Data(#"[{"accounts":["b"]},{"budget":"x"}]"#.utf8))
        #expect(read == [.accounts(["b"]), .budget("x")])
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Config.Budget.Step.self, from: Data(#"{"other":1}"#.utf8)) }
    }

    @Test func configReadsSavedPoolsAndWritesBudgets() throws {
        let saved = #"{"pools":[{"id":"claude","name":"Claude","accounts":["b"],"overflow":"claude-spare"},{"id":"claude-spare","name":"Claude spare","accounts":["a"]}]}"#
        var config = try JSONDecoder().decode(Config.self, from: Data(saved.utf8))
        #expect(config.resolvedBudgets == Config.Budget.migrate(oldPools))

        config.budgets = config.resolvedBudgets
        let written = try #require(String(data: JSONEncoder().encode(config), encoding: .utf8))
        #expect(written.contains("\"budgets\""))
        #expect(!written.contains("\"pools\""))
        let reread = try JSONDecoder().decode(Config.self, from: Data(written.utf8))
        #expect(reread.resolvedBudgets == config.resolvedBudgets)
    }
}

/// Credits as the last step of a budget: what the quota cannot serve before its reset is paid
/// from the balance, and the forecast says how much.
struct BudgetCreditsOutlookTests {
    let store = try! HistoryStore(file: nil)
    let a = AccountID(rawValue: "a")
    let now = date("2026-11-16T00:00:00Z")
    let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// Account a spends 20 dollars at 10:00 and at 14:00 every day from 2 Nov. Its window began
    /// 13 Nov: 120 dollars since then read 60%, so a percent is 2 dollars and 80 dollars are left
    /// until the reset on 20 Nov. Each id in `sharing` is one more account just like a, in a
    /// budget of its own that ends in the same credits.
    private func outlook(balance: Double, sharing: [String] = [], spentToday: Double = 0) throws -> [String: PoolOutlook] {
        let ids = [a] + sharing.map(AccountID.init(rawValue:))
        let window = QuotaWindow(length: .weekly, usedPercent: 60, resetsAt: date("2026-11-20T00:00:00Z"))
        var events: [UsageEvent] = []
        for id in ids {
            var day = date("2026-11-02T00:00:00Z")
            while day < now {
                for hour in [10.0, 14] {
                    events.append(UsageEvent(id: "keeper:\(events.count)", timestamp: day + hour * 3600, account: id, model: "claude-opus-5-5", tokens: TokenCounts(output: 1_000_000)))
                }
                day += 86_400
            }
            try store.record([QuotaSample(account: id, observedAt: now, window: window)])
        }
        try store.insert(events)
        let accounts = ids.map { Account(id: $0, provider: .claude, label: "\($0.rawValue)@example.com", status: .active, requestsServed: 0, recentRequests: []) }
        let budgets = [Config.Budget(id: "main", name: "Main", steps: [.accounts(["a"]), .credits("openrouter")])]
            + sharing.map { Config.Budget(id: $0, name: $0, steps: [.accounts([$0]), .credits("openrouter")]) }
        var outlook = Outlook(pools: Pool.resolve(budgets: budgets, accounts: accounts), accounts: accounts, quotas: Dictionary(uniqueKeysWithValues: ids.map { ($0, [window]) }), settings: [:], calendar: utc)
        outlook.credits = ["openrouter": balance]
        outlook.creditsSpentToday = ["openrouter": spentToday]
        return try outlook.compute(store: store, now: now)
    }

    @Test func creditsPayForWhatTheQuotaCannotBeforeTheReset() throws {
        let result = try outlook(balance: 100)
        // The quota is empty at the second payment on 17 Nov; 18 and 19 Nov cost 80 of the 100.
        #expect(result["main"]?.runsOutAt == date("2026-11-17T14:00:00Z"))
        let credits = try #require(result["main/2"])
        #expect(credits.runsOutAt == nil)
        #expect(credits.spareAtReset[Pool.creditsAccount("openrouter")] == 20)
        // The look ahead still ends at the quota's reset, not weeks later because credits never reset.
        #expect(credits.days.count == 4)
    }

    /// The card's credits step reads the real forecast: the 20 left of a 100 balance is 20% of it
    /// unused, so the credits are likely to cost 80; a balance that runs dry costs all of it.
    @Test func theCreditsStepSaysWhatTheForecastWillCost() throws {
        let budget = Config.Budget(id: "main", name: "Main", steps: [.accounts(["a"]), .credits("openrouter")])
        func cost(balance: Double) throws -> Double? {
            BudgetForecast(outlooks: try outlook(balance: balance), credits: ["openrouter": balance], names: [:], now: now, calendar: utc).cost(ofStep: 1, in: budget)
        }
        let full = try #require(try cost(balance: 100))
        #expect(abs(full - 80) < 0.5)
        let dry = try #require(try cost(balance: 50))
        #expect(abs(dry - 50) < 0.5)
    }

    @Test func creditsThatAreTooLowRunOutToo() throws {
        let result = try outlook(balance: 50)
        // 40 on 18 Nov, then the first payment on 19 Nov empties the last 10.
        #expect(result["main/2"]?.runsOutAt == date("2026-11-19T10:00:00Z"))
    }

    /// One balance that two budgets end in pays for both once. Each alone would leave 20 of the
    /// 100, but together 18 Nov costs 80 and the first payment on 19 Nov empties the last 20, so
    /// both say the credits run out then and neither has any to spare. A balance of 200 lasts for
    /// both, and each budget's step still costs only its own 80, not the 160 they take together.
    @Test func creditsTwoBudgetsShareCountOnce() throws {
        let result = try outlook(balance: 100, sharing: ["c"])
        let credits = Pool.creditsAccount("openrouter")
        for step in ["main/2", "c/2"] {
            let outlook = try #require(result[step])
            #expect(outlook.runsOutAt == date("2026-11-19T10:00:00Z"))
            #expect(outlook.spareAtReset[credits] == 0)
        }

        let budgets = ["main", "c"].map { Config.Budget(id: $0, name: $0, steps: [.accounts([$0 == "main" ? "a" : $0]), .credits("openrouter")]) }
        let forecast = BudgetForecast(outlooks: try outlook(balance: 200, sharing: ["c"]), credits: ["openrouter": 200], names: [:], now: now, calendar: utc)
        for budget in budgets {
            let cost = try #require(forecast.cost(ofStep: 1, in: budget))
            #expect(abs(cost - 80) < 0.5)
        }
    }

    /// The credits step reads today's use from what the provider reports spent today: 5 of a 100
    /// balance is 5% of it.
    @Test func theCreditsStepCountsWhatTheProviderSpentToday() throws {
        let result = try outlook(balance: 100, spentToday: 5)
        #expect(result["main/2"]?.usedToday == 5)
    }
}
