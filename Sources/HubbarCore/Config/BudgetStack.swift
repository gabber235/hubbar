import Foundation

/// What "+ Add to the stack" may offer a budget: only additions that leave it working.
public struct StackAdditions: Equatable, Sendable {
    /// Accounts in no step of the budget, by id. Each becomes a step of its own.
    public var accounts: [String]
    /// Credits sources, by id, when the budget has no last step that hands over yet.
    public var credits: [String]
    /// Other budgets, by id, it could hand over to without going in a circle.
    public var budgets: [String]

    public init(accounts: [String] = [], credits: [String] = [], budgets: [String] = []) {
        self.accounts = accounts
        self.credits = credits
        self.budgets = budgets
    }
}

/// Edits to a budget's stack of steps, as the open budget card makes them. Each returns the whole
/// list of budgets, unchanged when the edit makes no sense, so undo and saving see one value.
public extension [Config.Budget] {
    /// The budget with this id.
    func budget(_ id: String) -> Config.Budget? {
        first { $0.id == id }
    }

    /// What the budget's "+ Add to the stack" menu may offer. `accounts` are every account id
    /// known, and `creditSources` the ids of every credits source.
    func additions(to id: String, accounts: [String], creditSources: [String]) -> StackAdditions {
        guard let budget = budget(id) else { return StackAdditions() }
        let inBudget = Set(budget.accountIDs)
        var result = StackAdditions(accounts: accounts.filter { !inBudget.contains($0) })
        guard !budget.handsOver else { return result }
        result.credits = creditSources
        result.budgets = filter { $0.id != id }.map(\.id).filter { other in
            Config.Budget.problem(in: addingBudget(other, to: id)) == nil
        }
        return result
    }

    /// Moves the step at `index` up (negative `offset`) or down among the accounts steps. Credits
    /// and another budget stay last, so a move past them changes nothing.
    func movingStep(_ index: Int, by offset: Int, in id: String) -> [Config.Budget] {
        editing(id) { steps in
            let target = index + offset
            guard steps.indices.contains(index), steps.indices.contains(target),
                  case .accounts = steps[index], case .accounts = steps[target] else { return }
            steps.swapAt(index, target)
        }
    }

    /// The budgets without the step at `index`. A budget left with no accounts or credits goes,
    /// with the steps of other budgets that handed over to it, as `Config.Budget.removing` does.
    func removingStep(_ index: Int, from id: String) -> [Config.Budget] {
        guard let budget = budget(id), budget.steps.indices.contains(index) else { return self }
        if case .budget = budget.steps[index] {
            return editing(id) { $0.remove(at: index) }
        }
        return Config.Budget.removing(Pool.stepID(budget: id, index: index), from: self)
    }

    /// The budget with a new step of these accounts, before a last credits or budget step. The
    /// accounts leave any other budget's steps, since an account counts in one place only.
    func addingAccounts(_ accounts: [String], to id: String) -> [Config.Budget] {
        guard !accounts.isEmpty, budget(id) != nil else { return self }
        let moved = map { budget in
            guard budget.id != id else { return budget }
            var budget = budget
            budget.steps = budget.steps.map { step in
                guard case let .accounts(ids) = step else { return step }
                return .accounts(ids.filter { !accounts.contains($0) })
            }
            return budget
        }
        return moved.editing(id) { steps in
            let at = steps.firstIndex { !$0.isAccounts } ?? steps.endIndex
            steps.insert(.accounts(accounts), at: at)
        }
    }

    /// The budget ending in this credits source, when nothing ends it yet.
    func addingCredits(_ source: String, to id: String) -> [Config.Budget] {
        editing(id) { steps in
            guard steps.last?.isAccounts == true else { return }
            steps.append(.credits(source))
        }
    }

    /// The budget handing over to `other` once it runs out, when nothing ends it yet. Handing over
    /// to itself is no step at all.
    func addingBudget(_ other: String, to id: String) -> [Config.Budget] {
        guard other != id else { return self }
        return editing(id) { steps in
            guard steps.last?.isAccounts == true else { return }
            steps.append(.budget(other))
        }
    }

    /// The budget with `account` taken out of the step at `index`. A step left empty goes too.
    func removingAccount(_ account: String, fromStep index: Int, in id: String) -> [Config.Budget] {
        guard let budget = budget(id), budget.steps.indices.contains(index),
              case let .accounts(ids) = budget.steps[index], ids.contains(account) else { return self }
        let rest = ids.filter { $0 != account }
        if rest.isEmpty { return removingStep(index, from: id) }
        return editing(id) { $0[index] = .accounts(rest) }
    }

    /// The budget's accounts all in one step, used together, where its first accounts step was.
    func usingTogether(_ id: String) -> [Config.Budget] {
        editing(id) { steps in
            guard let first = steps.firstIndex(where: \.isAccounts) else { return }
            let all = steps.flatMap(\.accountIDs)
            steps.removeAll(where: \.isAccounts)
            steps.insert(.accounts(all), at: first)
        }
    }

    /// The budget's accounts each in a step of its own, used in the order they are listed.
    func usingInOrder(_ id: String) -> [Config.Budget] {
        editing(id) { steps in
            steps = steps.flatMap { step -> [Config.Budget.Step] in
                guard case let .accounts(ids) = step, ids.count > 1 else { return [step] }
                return ids.map { .accounts([$0]) }
            }
        }
    }

    /// The budgets without this budget, and without the steps of others that handed over to it.
    func deletingBudget(_ id: String) -> [Config.Budget] {
        filter { $0.id != id }.map { budget in
            var budget = budget
            budget.steps.removeAll { $0 == .budget(id) }
            return budget
        }
    }

    /// The budget with its name and short name set; an empty short name means none.
    func renaming(_ id: String, name: String, short: String?) -> [Config.Budget] {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let short = short?.trimmingCharacters(in: .whitespacesAndNewlines)
        return map { budget in
            guard budget.id == id else { return budget }
            var budget = budget
            if !name.isEmpty { budget.name = name }
            budget.short = short?.isEmpty == false ? short : nil
            return budget
        }
    }

    /// The budget with its local logs on or off.
    func settingLocalLogs(_ on: Bool, in id: String) -> [Config.Budget] {
        map { budget in
            guard budget.id == id else { return budget }
            var budget = budget
            budget.localLogs = on
            return budget
        }
    }

    private func editing(_ id: String, _ change: (inout [Config.Budget.Step]) -> Void) -> [Config.Budget] {
        map { budget in
            guard budget.id == id else { return budget }
            var budget = budget
            change(&budget.steps)
            return budget
        }
    }
}

public extension Config.Budget {
    /// Every account in the budget's steps, in order.
    var accountIDs: [String] {
        steps.flatMap(\.accountIDs)
    }

    /// Whether the budget uses its accounts together: one accounts step holding several.
    var usedTogether: Bool {
        let groups = steps.filter(\.isAccounts)
        return groups.count == 1 && accountIDs.count > 1
    }

    /// Whether the budget's last step pays from credits or hands over to another budget.
    var handsOver: Bool {
        steps.last.map { !$0.isAccounts } ?? false
    }
}

public extension Config.Budget.Step {
    /// The accounts of an accounts step; none for the others.
    var accountIDs: [String] {
        if case let .accounts(ids) = self { ids } else { [] }
    }

    var isAccounts: Bool {
        if case .accounts = self { true } else { false }
    }
}
