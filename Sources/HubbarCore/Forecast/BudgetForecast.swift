import Foundation

/// A budget's forecast in plain words, as the foot of its open card says it: how far its accounts
/// carry you, and what takes over after.
public struct BudgetForecast: Sendable {
    /// Outlooks by pool id, as `Outlook.compute` gives them.
    public var outlooks: [String: PoolOutlook]
    /// Remaining dollars by credits source id.
    public var credits: [String: Double]
    /// Names to say for account ids, credits source ids and budget ids; an id without one is said as is.
    public var names: [String: String]
    /// How a day reads, such as "Wednesday".
    public var day: @Sendable (Date) -> String

    public init(outlooks: [String: PoolOutlook], credits: [String: Double], names: [String: String], day: @escaping @Sendable (Date) -> String) {
        self.outlooks = outlooks
        self.credits = credits
        self.names = names
        self.day = day
    }

    /// What the credits step at `index` of `budget` is likely to cost before the reset, in dollars:
    /// the balance less what the forecast leaves of it. Nil while either is unknown.
    public func cost(ofStep index: Int, in budget: Config.Budget) -> Double? {
        guard budget.steps.indices.contains(index), case let .credits(source) = budget.steps[index],
              let balance = credits[source],
              let outlook = outlooks[Pool.stepID(budget: budget.id, index: index)] else { return nil }
        let left = outlook.spareAtReset[Pool.creditsAccount(source)] ?? 0
        return max(0, balance - left)
    }

    /// The budget's forecast in a sentence or two.
    public func sentence(for budget: Config.Budget) -> String {
        let accounts = budget.accountIDs.map(name)
        let who = Self.list(accounts.isEmpty ? [budget.name] : accounts)
        let lastQuota = budget.steps.indices.last { budget.steps[$0].isAccounts }
        guard let lastQuota, let outlook = outlooks[Pool.stepID(budget: budget.id, index: lastQuota)] else {
            return "Still learning how fast you use \(who)."
        }
        guard let out = outlook.runsOutAt else {
            return "\(who) \(accounts.count > 1 ? "cover" : "covers") you until the reset, with \(Int(outlook.spare.rounded()))% to spare."
        }
        let carried = "\(who) \(accounts.count > 1 ? "cover" : "covers") you to \(day(out))."
        let nextIndex = lastQuota + 1
        guard budget.steps.indices.contains(nextIndex) else {
            return "\(who) \(accounts.count > 1 ? "run" : "runs") out \(day(out)), before the reset."
        }
        switch budget.steps[nextIndex] {
        case let .credits(source):
            let creditsOutlook = outlooks[Pool.stepID(budget: budget.id, index: nextIndex)]
            if let emptied = creditsOutlook?.runsOutAt {
                return "\(carried) After that \(name(source)) credits run out \(day(emptied)), before the reset."
            }
            if let cost = cost(ofStep: nextIndex, in: budget) {
                return "\(carried) After that about \(Self.dollars(cost)) of \(name(source)) credits."
            }
            return "\(carried) After that \(name(source)) credits pay."
        case let .budget(other):
            return "\(carried) After that \(name(other)) takes over."
        case .accounts:
            return carried
        }
    }

    private func name(_ id: String) -> String {
        names[id] ?? id
    }

    /// "Main", "Main and Spare", "Main, Spare and Old".
    public static func list(_ words: [String]) -> String {
        guard words.count > 1 else { return words.first ?? "" }
        return words.dropLast().joined(separator: ", ") + " and " + words[words.count - 1]
    }

    /// Whole dollars, at least one: "$12".
    public static func dollars(_ amount: Double) -> String {
        "$\(max(1, Int(amount.rounded())))"
    }
}
