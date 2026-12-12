import Foundation

/// Where a budget stands at the reset, read along its own steps, as one list row says it.
public enum BudgetStanding: Equatable, Sendable {
    /// No outlook yet for a step the budget gets to.
    case learning
    /// An accounts step lasts to the reset, with this percent of its room unused.
    case spare(Double)
    /// A credits step pays until the reset, with about these dollars left then.
    case creditsLeft(Double)
    /// A credits step pays until the reset; its balance is not known.
    case creditsPay
    /// Every step of the budget runs out before the reset; the last one at this moment.
    case runsOut(Date)

    /// The standing of the budget `pool` leads, from the first of its steps that lasts to the
    /// reset. Steps of another budget it hands over to are that budget's own row.
    /// `credits` holds remaining dollars by credits source id.
    public static func of(_ pool: Pool, pools: [Pool], outlooks: [String: PoolOutlook], credits: [String: Double]) -> BudgetStanding {
        let steps = Pool.chain(from: pool, in: pools).filter { $0.budget == pool.budget }
        var lastOut: Date?
        for step in steps {
            guard let outlook = outlooks[step.id] else { return .learning }
            if let out = outlook.runsOutAt {
                lastOut = out
                continue
            }
            guard let source = step.credits else { return .spare(outlook.spare) }
            guard let balance = credits[source] else { return .creditsPay }
            // The simulation counts a credits balance in hundredths, so its spare is a percent of it.
            let unused = min(100, max(0, outlook.spareAtReset[Pool.creditsAccount(source)] ?? 0))
            return .creditsLeft(balance * unused / 100)
        }
        return lastOut.map(BudgetStanding.runsOut) ?? .learning
    }
}
