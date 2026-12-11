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

        /// Saved as one plain key, like `{"accounts": ["b"]}`, so the file stays easy to edit by hand.
        public enum Step: Codable, Equatable, Sendable {
            /// Accounts used together: demand takes the one that resets soonest first.
            case accounts([String])
            /// A pay as you go balance, by credits source id. It never resets, so it comes last.
            case credits(String)
            /// Another budget, by id. It has its own way on once it runs out, so it comes last.
            case budget(String)

            private enum CodingKeys: String, CodingKey { case accounts, credits, budget }

            public init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                if let ids = try container.decodeIfPresent([String].self, forKey: .accounts) {
                    self = .accounts(ids)
                } else if let source = try container.decodeIfPresent(String.self, forKey: .credits) {
                    self = .credits(source)
                } else if let next = try container.decodeIfPresent(String.self, forKey: .budget) {
                    self = .budget(next)
                } else {
                    throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "A step names accounts, credits or a budget."))
                }
            }

            public func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                switch self {
                case let .accounts(ids): try container.encode(ids, forKey: .accounts)
                case let .credits(source): try container.encode(source, forKey: .credits)
                case let .budget(next): try container.encode(next, forKey: .budget)
                }
            }

            /// Whether the step holds room of its own, rather than handing over to another budget.
            var holdsRoom: Bool {
                if case .budget = self { false } else { true }
            }
        }

        public init(id: String, name: String, short: String? = nil, steps: [Step], localLogs: Bool? = nil) {
            self.id = id
            self.name = name
            self.short = short
            self.steps = steps
            self.localLogs = localLogs
        }

        /// The budgets that saved pools stand for: a pool's accounts are one step, and the pool it
        /// overflowed into is the step after. Overflow into itself, or the overflow that closes a
        /// circle, is dropped, as the old settings ignored it.
        public static func migrate(_ pools: [Pool]) -> [Budget] {
            var budgets: [Budget] = []
            for pool in pools {
                var steps: [Step] = [.accounts(pool.accounts)]
                if let overflow = pool.overflow, overflow != pool.id { steps.append(.budget(overflow)) }
                budgets.append(Budget(id: pool.id, name: pool.name, short: pool.short, steps: steps, localLogs: pool.localLogs))
                if circle(from: pool.id, in: budgets) { budgets[budgets.count - 1].steps.removeLast() }
            }
            return budgets
        }

        /// Whether following the budgets that `id` hands over to comes back to `id`.
        private static func circle(from id: String, in budgets: [Budget]) -> Bool {
            let byID = Dictionary(budgets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var seen: Set<String> = []
            var current = id
            while let budget = byID[current], case let .budget(next)? = budget.steps.last {
                if next == id { return true }
                guard seen.insert(next).inserted else { return false }
                current = next
            }
            return false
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

        /// The budgets without the step that plays out as the pool `poolID`. A budget left with no
        /// accounts or credits goes too, with the steps of other budgets that handed over to it.
        public static func removing(_ poolID: String, from budgets: [Budget]) -> [Budget] {
            guard let ref = step(ofPool: poolID, in: budgets) else { return budgets }
            var list = budgets
            list[ref.budget].steps.remove(at: ref.step)
            guard !list[ref.budget].steps.contains(where: \.holdsRoom) else { return list }
            let gone = list.remove(at: ref.budget).id
            return list.map { budget in
                var budget = budget
                budget.steps.removeAll { $0 == .budget(gone) }
                return budget
            }
        }

        /// Why these budgets cannot work as written, for the first budget that cannot; nil when all can.
        /// Handing over to an id no budget has is fine: it names a lone account's pool, or nothing,
        /// and the forecast ignores it then.
        public static func problem(in budgets: [Budget]) -> String? {
            let byID = Dictionary(budgets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for budget in budgets {
                guard budget.steps.contains(where: \.holdsRoom) else { return "\(budget.name) has no accounts or credits of its own." }
                for (index, step) in budget.steps.enumerated() where index < budget.steps.count - 1 {
                    switch step {
                    case .credits: return "In \(budget.name), credits never reset, so they can only be the last step."
                    case .budget: return "In \(budget.name), another budget can only be the last step: it goes its own way once it runs out."
                    case .accounts: continue
                    }
                }
                if case let .budget(next)? = budget.steps.last {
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
