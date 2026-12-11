import Foundation

extension Config {
    /// Room to work with, as a person thinks of it: "Claude: my main account, then the spare, then
    /// OpenRouter credits". A budget is a list of steps used in order; when one step runs out the
    /// next takes over.
    public struct Budget: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        /// One to three letters that stand for the budget where room is tight, like the menu bar.
        public var short: String?
        public var steps: [Step]
        /// Whether this machine's local logs are this budget's history.
        public var localLogs: Bool?

        public enum Step: Codable, Equatable, Sendable {
            /// Accounts used together: demand takes the one that resets soonest first.
            case accounts([String])
            /// A pay as you go balance, by credits source id. It never resets, so it comes last.
            case credits(String)
            /// Another budget, by id. It has its own way on once it runs out, so it comes last.
            case budget(String)
        }

        public init(id: String, name: String, short: String? = nil, steps: [Step], localLogs: Bool? = nil) {
            self.id = id
            self.name = name
            self.short = short
            self.steps = steps
            self.localLogs = localLogs
        }

        /// The budgets that saved pools stand for: a pool's accounts are one step, and the pool it
        /// overflowed into is the step after.
        public static func migrate(_ pools: [Pool]) -> [Budget] {
            pools.map { pool in
                var steps: [Step] = [.accounts(pool.accounts)]
                if let overflow = pool.overflow { steps.append(.budget(overflow)) }
                return Budget(id: pool.id, name: pool.name, short: pool.short, steps: steps, localLogs: pool.localLogs)
            }
        }

        /// A budget of one step for a pool hubbar made for a lone account, so it can be named and
        /// edited like any other.
        public init(lone pool: HubbarCore.Pool) {
            self.init(id: pool.id, name: pool.name, steps: [.accounts(pool.accounts.map(\.rawValue))])
        }

        /// The budget and step that play out as the pool `poolID`, or nil for a pool hubbar made
        /// for a lone account.
        public static func step(ofPool poolID: String, in budgets: [Budget]) -> (budget: Int, step: Int)? {
            for (index, budget) in budgets.enumerated() {
                for (stepIndex, step) in budget.steps.enumerated() where HubbarCore.Pool.stepID(budget: budget.id, index: stepIndex) == poolID {
                    if case .budget = step { continue }
                    return (index, stepIndex)
                }
            }
            return nil
        }

        /// The budgets with a pool's panel saved: the pool's budget takes the name, short name and
        /// local logs, and the step behind the pool holds `accounts` when it holds accounts. A pool
        /// hubbar made for a lone account becomes a budget of its own first. Nil leaves a value as is.
        public static func saving(
            _ pool: HubbarCore.Pool,
            name: String,
            short: String?,
            accounts: [String]? = nil,
            localLogs: Bool? = nil,
            in budgets: [Budget]
        ) -> [Budget] {
            var list = budgets
            let ref = step(ofPool: pool.id, in: list) ?? {
                list.append(Budget(lone: pool))
                return (list.count - 1, 0)
            }()
            list[ref.budget].name = name
            list[ref.budget].short = short
            if let localLogs { list[ref.budget].localLogs = localLogs }
            if let accounts, case .accounts = list[ref.budget].steps[ref.step] {
                list[ref.budget].steps[ref.step] = .accounts(accounts)
            }
            return list
        }

        /// The budgets without `id`, and without the steps that handed over to it.
        public static func removing(_ id: String, from budgets: [Budget]) -> [Budget] {
            budgets.filter { $0.id != id }.map { budget in
                var budget = budget
                budget.steps.removeAll { $0 == .budget(id) }
                return budget
            }
        }

        /// Why these budgets cannot work as written, for the first budget that cannot; nil when all can.
        public static func problem(in budgets: [Budget]) -> String? {
            let byID = Dictionary(budgets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for budget in budgets {
                for (index, step) in budget.steps.enumerated() where index < budget.steps.count - 1 {
                    switch step {
                    case .credits: return "In \(budget.name), credits never reset, so they can only be the last step."
                    case .budget: return "In \(budget.name), another budget can only be the last step: it goes its own way once it runs out."
                    case .accounts: continue
                    }
                }
                if case let .budget(next)? = budget.steps.last {
                    guard byID[next] != nil else { return "\(budget.name) hands over to a budget that no longer exists." }
                    var seen: Set<String> = [budget.id]
                    var current = next
                    while let other = byID[current] {
                        guard seen.insert(current).inserted else { return "\(budget.name) would go in a circle: it ends up handing over to itself." }
                        guard case let .budget(after)? = other.steps.last else { break }
                        current = after
                    }
                }
            }
            return nil
        }
    }

    /// The budgets in effect: the saved ones, or the saved pools as budgets in a file from before
    /// budgets existed.
    public var resolvedBudgets: [Budget] {
        budgets ?? Budget.migrate(pools ?? [])
    }
}
