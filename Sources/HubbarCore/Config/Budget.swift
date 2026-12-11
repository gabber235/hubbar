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
