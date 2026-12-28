import Foundation
import Testing
@testable import HubbarCore

/// The edits an open budget card makes to its stack of steps. Each returns the whole list of
/// budgets, so one change is one undo step and one save.
struct BudgetStackTests {
    /// Claude uses Main, then Spare; Codex uses its two accounts together.
    private let claude = Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["b"]), .accounts(["a"])])
    private let codex = Config.Budget(id: "codex", name: "Codex", steps: [.accounts(["c", "d"])])
    private var budgets: [Config.Budget] { [claude, codex] }

    private func steps(_ id: String, _ list: [Config.Budget]) -> [Config.Budget.Step]? {
        list.budget(id)?.steps
    }

    /// The menu offers accounts not yet in the budget, and credits or another budget only while
    /// nothing ends the budget yet.
    @Test func theAddMenuOffersOnlyLegalAdditions() {
        let open = budgets.additions(to: "claude", accounts: ["a", "b", "c", "d", "e"], creditSources: ["or"])
        #expect(open == StackAdditions(accounts: ["c", "d", "e"], credits: ["or"], budgets: ["codex"]))

        let ended = budgets.addingCredits("or", to: "claude")
        let closed = ended.additions(to: "claude", accounts: ["a", "b"], creditSources: ["or"])
        #expect(closed == StackAdditions())
        #expect(budgets.additions(to: "nobody", accounts: ["a"], creditSources: ["or"]) == StackAdditions())
    }

    /// Another budget is offered only when handing over to it would not come back around.
    @Test func theAddMenuLeavesOutBudgetsThatWouldMakeACircle() {
        let list = budgets.addingBudget("claude", to: "codex")
        #expect(list.additions(to: "claude", accounts: [], creditSources: []).budgets.isEmpty)
        #expect(list.addingBudget("claude", to: "claude") == list)
    }

    /// Steps move up and down among the accounts steps; credits and another budget stay last.
    @Test func reorderNeverPutsCreditsOrABudgetBeforeAccounts() {
        let list = budgets.addingCredits("or", to: "claude")
        #expect(steps("claude", list.movingStep(1, by: -1, in: "claude")) == [.accounts(["a"]), .accounts(["b"]), .credits("or")])
        #expect(list.movingStep(1, by: 1, in: "claude") == list)
        #expect(list.movingStep(2, by: -1, in: "claude") == list)
        #expect(list.movingStep(0, by: -1, in: "claude") == list)
        let handing = budgets.addingBudget("codex", to: "claude")
        #expect(handing.movingStep(2, by: -1, in: "claude") == handing)
    }

    /// A new accounts step goes before a last credits step, and the accounts leave the budget they
    /// were in, since an account counts in one place only.
    @Test func addingAccountsGoesBeforeTheLastStepAndMovesThem() {
        let list = budgets.addingCredits("or", to: "claude").addingAccounts(["c"], to: "claude")
        #expect(steps("claude", list) == [.accounts(["b"]), .accounts(["a"]), .accounts(["c"]), .credits("or")])
        #expect(steps("codex", list) == [.accounts(["d"])])
        #expect(budgets.addingAccounts([], to: "claude") == budgets)
    }

    /// An account moved out of another budget takes a step it leaves empty with it, and a budget
    /// left with nothing of its own goes, with the hand overs to it. A step that was empty
    /// already stays, so an old config with an empty pool can still be edited.
    @Test func movingAnAccountDropsWhatItEmpties() {
        let lone = Config.Budget(id: "lone", name: "Lone", steps: [.accounts(["e"])])
        let old = Config.Budget(id: "old", name: "Old", steps: [.accounts([]), .accounts(["f"]), .budget("lone")])
        let list = [claude, lone, old].addingAccounts(["a", "e"], to: "old")
        #expect(steps("claude", list) == [.accounts(["b"])])
        #expect(list.budget("lone") == nil)
        #expect(steps("old", list) == [.accounts([]), .accounts(["f"]), .accounts(["a", "e"])])
        #expect(budgets.owner(ofAccount: "d")?.id == "codex")
        #expect(budgets.owner(ofAccount: "z") == nil)
    }

    @Test func creditsAndAnotherBudgetOnlyEndABudgetThatHasNoEndYet() {
        let credits = budgets.addingCredits("or", to: "claude")
        #expect(steps("claude", credits)?.last == .credits("or"))
        #expect(credits.addingBudget("codex", to: "claude") == credits)
        #expect(credits.addingCredits("other", to: "claude") == credits)
        #expect(steps("claude", budgets.addingBudget("codex", to: "claude"))?.last == .budget("codex"))
    }

    /// Removing a step that holds the budget's last room removes the budget, and the steps that
    /// handed over to it, as removing its pool does.
    @Test func removingTheLastRoomHoldingStepRemovesTheBudget() {
        let lone = Config.Budget(id: "lone", name: "Lone", steps: [.accounts(["e"]), .budget("codex")])
        let list = [codex, lone, Config.Budget(id: "x", name: "X", steps: [.accounts(["f"]), .budget("lone")])]
        let removed = list.removingStep(0, from: "lone")
        #expect(removed == Config.Budget.removing("lone", from: list))
        #expect(removed.budget("lone") == nil)
        #expect(steps("x", removed) == [.accounts(["f"])])
        // A hand over step goes on its own; the budget keeps its accounts.
        #expect(steps("lone", list.removingStep(1, from: "lone")) == [.accounts(["e"])])
        #expect(list.removingStep(5, from: "lone") == list)
    }

    /// Taking an account out of a step keeps the step while it holds others; the last one takes
    /// the step with it.
    @Test func removingAnAccountFromAStep() {
        #expect(steps("codex", budgets.removingAccount("c", fromStep: 0, in: "codex")) == [.accounts(["d"])])
        #expect(steps("claude", budgets.removingAccount("a", fromStep: 1, in: "claude")) == [.accounts(["b"])])
        #expect(budgets.removingAccount("z", fromStep: 0, in: "claude") == budgets)
    }

    /// "Use together" merges every accounts step into one; "Use in order" splits it again, keeping
    /// the order, and the last step stays where it is.
    @Test func useTogetherAndUseInOrder() {
        let list = budgets.addingCredits("or", to: "claude")
        let together = list.usingTogether("claude")
        #expect(steps("claude", together) == [.accounts(["b", "a"]), .credits("or")])
        #expect(together.budget("claude")?.usedTogether == true)
        #expect(list.budget("claude")?.usedTogether == false)
        #expect(steps("claude", together.usingInOrder("claude")) == steps("claude", list))
        #expect(steps("codex", budgets.usingInOrder("codex")) == [.accounts(["c"]), .accounts(["d"])])
    }

    /// An account in no budget becomes a budget of its own under its pool's id and name, and the
    /// other budgets stay as they were.
    @Test func creatingABudgetForALoneAccount() {
        let lone = Pool(id: "e", name: "extra", accounts: [AccountID(rawValue: "e")])
        let list = budgets.creatingBudget(for: lone)
        #expect(Array(list.dropLast()) == budgets)
        #expect(list.last == Config.Budget(id: "e", name: "extra", steps: [.accounts(["e"])]))
        #expect(list.creatingBudget(for: lone) == list)
    }

    @Test func deletingABudgetTakesTheHandOversToItWithIt() {
        let list = budgets.addingBudget("codex", to: "claude").deletingBudget("codex")
        #expect(list == [claude])
    }

    /// Renaming trims the words; an empty name keeps the old one, an empty short name means none,
    /// and a short name keeps three letters.
    @Test func renamingSetsTheNameAndShortName() {
        let renamed = budgets.renaming("claude", name: " Anthropic ", short: "AN")
        #expect(renamed.budget("claude")?.name == "Anthropic")
        #expect(renamed.budget("claude")?.short == "AN")
        #expect(budgets.renaming("claude", name: "Claude", short: "ANTH").budget("claude")?.short == "ANT")
        let cleared = renamed.renaming("claude", name: "", short: " ")
        #expect(cleared.budget("claude")?.name == "Anthropic")
        #expect(cleared.budget("claude")?.short == nil)
        #expect(budgets.settingLocalLogs(true, in: "codex").budget("codex")?.localLogs == true)
    }
}

/// The foot of an open budget card: its forecast as a sentence a person reads at a glance.
struct BudgetForecastTests {
    /// Monday 16 November 2026, early morning.
    private let now = date("2026-11-16T06:00:00Z")
    private let names = ["b": "Main", "a": "Spare", "or": "OpenRouter", "codex": "Codex"]

    private func forecast(_ outlooks: [String: PoolOutlook], credits: [String: Double] = [:]) -> BudgetForecast {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_GB")
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return BudgetForecast(outlooks: outlooks, credits: credits, names: names, now: now, calendar: calendar)
    }

    private func outlook(_ pool: String, out: Date? = nil, spare: [AccountID: Double] = [:], served: Double = 0) -> PoolOutlook {
        PoolOutlook(pool: pool, runOutChance: out == nil ? 0 : 0.9, runsOutAt: out, spareAtReset: spare, served: served)
    }

    private let inOrder = Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["b"]), .accounts(["a"])])

    /// Accounts that last to the reset say so, with the spare of the step in use then.
    @Test func quotaOnly() {
        let sentence = forecast([
            "claude": outlook("claude", out: date("2026-11-18T09:00:00Z")),
            "claude/2": outlook("claude/2", spare: [AccountID(rawValue: "a"): 38]),
        ]).sentence(for: inOrder)
        #expect(sentence == "Main and Spare cover you until the reset, with 38% to spare.")
        #expect(forecast([:]).sentence(for: inOrder) == "Still learning how fast you use Main and Spare.")
    }

    /// When the first step never runs out, the steps after it do not matter, even unknown ones.
    @Test func anEarlierStepThatLastsDecides() {
        let sentence = forecast(["claude": outlook("claude", spare: [AccountID(rawValue: "b"): 12])]).sentence(for: inOrder)
        #expect(sentence == "Main covers you until the reset, with 12% to spare.")
    }

    /// When the accounts run out, the credits after them say what they are likely to cost.
    @Test func quotaThenCredits() {
        let budget = Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["b"]), .accounts(["a"]), .credits("or")])
        let tuesday = date("2026-11-17T09:00:00Z")
        let wednesday = date("2026-11-18T09:00:00Z")
        let creditsLeft = [Pool.creditsAccount("or"): 70.0]
        let result = forecast(
            ["claude": outlook("claude", out: tuesday), "claude/2": outlook("claude/2", out: wednesday), "claude/3": outlook("claude/3", spare: creditsLeft, served: 12)],
            credits: ["or": 40]
        )
        #expect(result.sentence(for: budget) == "Main and Spare cover you until Wednesday. After that about $12 of OpenRouter credits.")
        #expect(abs((result.cost(ofStep: 2, in: budget) ?? 0) - 12) < 0.001)
        #expect(result.cost(ofStep: 0, in: budget) == nil)

        let emptied = forecast(
            ["claude": outlook("claude", out: tuesday), "claude/2": outlook("claude/2", out: wednesday), "claude/3": outlook("claude/3", out: date("2026-11-20T09:00:00Z"))],
            credits: ["or": 5]
        )
        #expect(emptied.sentence(for: budget) == "Main and Spare cover you until Wednesday. After that OpenRouter credits run out Friday, before the reset.")
        let unknown = forecast(["claude": outlook("claude", out: tuesday), "claude/2": outlook("claude/2", out: wednesday)])
        #expect(unknown.sentence(for: budget) == "Main and Spare cover you until Wednesday. After that OpenRouter credits pay.")
    }

    /// Accounts that run out with nothing after them say so plainly; another budget after them
    /// takes over. Today reads "later today", and further than six days out a date.
    @Test func outBeforeReset() {
        let alone = Config.Budget(id: "spare", name: "Spare", steps: [.accounts(["a"])])
        let result = forecast(["spare": outlook("spare", out: date("2026-11-17T14:00:00Z"))])
        #expect(result.sentence(for: alone) == "Spare runs out Tuesday, before the reset.")
        let handing = Config.Budget(id: "spare", name: "Spare", steps: [.accounts(["a"]), .budget("codex")])
        #expect(result.sentence(for: handing) == "Spare covers you until Tuesday. After that Codex takes over.")
        #expect(forecast(["spare": outlook("spare", out: date("2026-11-16T20:00:00Z"))]).sentence(for: alone) == "Spare runs out later today, before the reset.")
        #expect(forecast(["spare": outlook("spare", out: date("2026-11-25T08:00:00Z"))]).sentence(for: alone) == "Spare runs out 25 November, before the reset.")
    }

    /// A budget of credits alone talks about its balance.
    @Test func creditsOnly() {
        let budget = Config.Budget(id: "or", name: "OpenRouter", steps: [.credits("or")])
        #expect(forecast([:]).sentence(for: budget) == "Waiting for the OpenRouter balance.")
        #expect(forecast([:], credits: ["or": 42.5]).sentence(for: budget) == "$43 of OpenRouter credits left.")
        let running = forecast(["or": outlook("or", out: date("2026-11-19T10:00:00Z"))], credits: ["or": 42.5])
        #expect(running.sentence(for: budget) == "$43 of OpenRouter credits left. At your usual pace they run out Thursday.")
        #expect(forecast([:]).sentence(for: Config.Budget(id: "x", name: "X", steps: [])) == "Nothing pays for X yet.")
    }

    @Test func namesReadAsAList() {
        #expect(BudgetForecast.list(["A", "B", "C"]) == "A, B and C")
        #expect(BudgetForecast.list([]) == "")
        #expect(BudgetForecast.dollars(0.2) == "$1")
    }
}

/// Edits that renumber a budget's steps carry what pointed at a step along with it.
struct StepRenumberingTests {
    private let claude = Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["b"]), .accounts(["a"]), .credits("or")])

    /// A moved step keeps its blocks and its place in the pool order; a removed one falls back to
    /// the budget's first step.
    @Test func blocksAndPoolOrderFollowTheStep() {
        let moved = [claude].movingStep(1, by: -1, in: "claude")
        #expect(StepRenumbering.map(from: [claude], to: moved) == ["claude": "claude/2", "claude/2": "claude"])
        let removed = [claude].removingStep(1, from: "claude")
        #expect(StepRenumbering.map(from: [claude], to: removed) == ["claude/2": "claude", "claude/3": "claude/2"])
        let together = [claude].usingTogether("claude")
        #expect(StepRenumbering.map(from: [claude], to: together) == ["claude/2": "claude", "claude/3": "claude/2"])
        #expect(StepRenumbering.map(from: [claude], to: []) == [:])

        #expect(["claude/2", "claude", "x"].remappingPools(["claude/2": "claude", "claude": "claude/2"]) == ["claude", "claude/2", "x"])
        #expect(["claude/2", "claude"].remappingPools(["claude/2": "claude"]) == ["claude"])
    }
}
