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
    /// accounts leave any other budget's steps, since an account counts in one place only; a step
    /// they leave empty goes, and so does a budget left with nothing of its own.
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
        return moved.droppingStepsEmptied(since: self).editing(id) { steps in
            let at = steps.firstIndex { !$0.isAccounts } ?? steps.endIndex
            steps.insert(.accounts(accounts), at: at)
        }
    }

    /// The budget whose steps hold `account`, if any.
    func owner(ofAccount account: String) -> Config.Budget? {
        first { $0.accountIDs.contains(account) }
    }

    /// These budgets without the accounts steps an edit emptied, compared with the budgets
    /// `before` it, step by step. A budget left with no accounts or credits goes, with the steps
    /// of others that handed over to it, as `Config.Budget.removing` does. Steps that were empty
    /// already stay, so an old config with an empty pool can still be edited.
    func droppingStepsEmptied(since before: [Config.Budget]) -> [Config.Budget] {
        var gone: [String] = []
        var result: [Config.Budget] = []
        for budget in self {
            let old = before.budget(budget.id)
            var budget = budget
            budget.steps = budget.steps.enumerated().filter { index, step in
                guard step == .accounts([]), let old, old.steps.indices.contains(index) else { return true }
                return old.steps[index] == .accounts([])
            }.map(\.element)
            if budget.steps.contains(where: \.holdsRoom) || old?.steps.contains(where: \.holdsRoom) == false {
                result.append(budget)
            } else {
                gone.append(budget.id)
            }
        }
        return gone.reduce(result) { list, id in list.deletingBudget(id) }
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

    /// The budgets with a budget of its own for an account no budget holds yet. It keeps the
    /// account's pool id, so the card it already has becomes this budget's card.
    func creatingBudget(for lone: Pool) -> [Config.Budget] {
        guard budget(lone.id) == nil else { return self }
        return self + [Config.Budget(lone: lone)]
    }

    /// The budgets without this budget, and without the steps of others that handed over to it.
    func deletingBudget(_ id: String) -> [Config.Budget] {
        filter { $0.id != id }.map { budget in
            var budget = budget
            budget.steps.removeAll { $0 == .budget(id) }
            return budget
        }
    }

    /// The budget with its name and short name set; an empty name keeps the old one, an empty
    /// short name means none, and a short name keeps its first three letters.
    func renaming(_ id: String, name: String, short: String?) -> [Config.Budget] {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let short = short?.trimmingCharacters(in: .whitespacesAndNewlines)
        return map { budget in
            guard budget.id == id else { return budget }
            var budget = budget
            if !name.isEmpty { budget.name = name }
            budget.short = short.flatMap { $0.isEmpty ? nil : String($0.prefix(3)) }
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

    /// The budget with its alert set; the standard alert is saved as no alert of its own.
    func settingAlert(_ alert: Config.Budget.Alert, in id: String) -> [Config.Budget] {
        map { budget in
            guard budget.id == id else { return budget }
            var budget = budget
            budget.alert = alert == .standard ? nil : alert
            return budget
        }
    }

    /// The budget with its note; a note of only spaces is saved as no note.
    func settingNote(_ note: String, in id: String) -> [Config.Budget] {
        let kept = note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : note
        return map { budget in
            guard budget.id == id else { return budget }
            var budget = budget
            budget.note = kept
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

/// Which pool each budget step played out as before an edit, and which it plays out as after: a
/// step keeps following its accounts or credits when the steps around it move, merge or split.
/// A step that went falls back to its budget's first step.
public enum StepRenumbering {
    /// Old step pool id to new, only for ids that change, for budgets in both lists.
    public static func map(from before: [Config.Budget], to after: [Config.Budget]) -> [String: String] {
        var result: [String: String] = [:]
        for old in before {
            guard let new = after.budget(old.id) else { continue }
            for (index, step) in old.steps.enumerated() where step.holdsRoom {
                let id = Pool.stepID(budget: old.id, index: index)
                let target = new.steps.firstIndex(of: step)
                    ?? new.steps.firstIndex { !Set($0.accountIDs).isDisjoint(with: step.accountIDs) }
                    ?? 0
                let moved = Pool.stepID(budget: new.id, index: target)
                if moved != id { result[id] = moved }
            }
        }
        return result
    }
}

public extension Layout {
    /// The layout with blocks about a pool following that pool to its new id.
    func remappingPools(_ map: [String: String]) -> Layout {
        guard !map.isEmpty else { return self }
        func remap(_ blocks: [Block]) -> [Block] {
            blocks.map { block in
                var block = block
                if case let .one(.budget, id) = block.subject, let moved = map[id] { block.subject = .pool(moved) }
                return block
            }
        }
        var layout = self
        for index in layout.items.indices {
            layout.items[index].menuBar = remap(layout.items[index].menuBar)
            for column in layout.items[index].columns.indices {
                layout.items[index].columns[column].blocks = remap(layout.items[index].columns[column].blocks)
            }
        }
        for index in layout.hoverPanels.indices {
            layout.hoverPanels[index].blocks = remap(layout.hoverPanels[index].blocks)
        }
        return layout
    }
}

public extension StudioDocument {
    /// The document with these budgets, and the layout following them in the same undo step:
    /// blocks follow the steps they renumber, and a budget that goes takes its card's saved
    /// position with it. A budget named after an account keeps it, since that account's own pool
    /// card comes back in its place.
    func with(budgets next: [Config.Budget], world: StudioWorld) -> StudioDocument {
        var layout = layout.remappingPools(StepRenumbering.map(from: budgets, to: next))
        let accounts = Set(world.accounts.map(\.id.rawValue))
        let gone = Set(budgets.map(\.id)).subtracting(next.map(\.id)).subtracting(accounts)
        for id in gone {
            layout.canvas[.pool(id)] = nil
        }
        return StudioDocument(budgets: next, layout: layout, sources: sources)
    }
}

public extension [String] {
    /// Pool ids following the steps they renumber; two that land on one pool keep the first.
    func remappingPools(_ map: [String: String]) -> [String] {
        var seen: Set<String> = []
        return self.map { map[$0] ?? $0 }.filter { seen.insert($0).inserted }
    }
}
