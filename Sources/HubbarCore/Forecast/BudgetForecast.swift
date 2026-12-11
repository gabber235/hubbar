import Foundation

/// A budget's forecast in plain words, as the foot of its open card says it: how far its steps
/// carry you, and what takes over after.
public struct BudgetForecast: Sendable {
    /// Outlooks by pool id, as `Outlook.compute` gives them.
    public var outlooks: [String: PoolOutlook]
    /// Remaining dollars by credits source id.
    public var credits: [String: Double]
    /// Names to say for account ids, credits source ids and budget ids; an id without one is said as is.
    public var names: [String: String]
    /// The moment "today" and "in six days" are measured from.
    public var now: Date
    /// The calendar, with the locale and time zone, that days read in.
    public var calendar: Calendar

    public init(outlooks: [String: PoolOutlook], credits: [String: Double], names: [String: String], now: Date, calendar: Calendar) {
        self.outlooks = outlooks
        self.credits = credits
        self.names = names
        self.now = now
        self.calendar = calendar
    }

    /// What the credits step at `index` of `budget` is likely to cost before the reset, in dollars.
    /// The simulation counts a credits balance in hundredths, so what it leaves unused is a percent
    /// of the balance. Nil while either is unknown.
    public func cost(ofStep index: Int, in budget: Config.Budget) -> Double? {
        guard budget.steps.indices.contains(index), case let .credits(source) = budget.steps[index],
              let balance = credits[source],
              let outlook = outlooks[Pool.stepID(budget: budget.id, index: index)] else { return nil }
        let unused = min(100, max(0, outlook.spareAtReset[Pool.creditsAccount(source)] ?? 0))
        return balance * (1 - unused / 100)
    }

    /// The budget's forecast in a sentence or two, read along its whole stack: the first step that
    /// runs out before the reset, and what takes over; or the spare of the step in use at the reset.
    public func sentence(for budget: Config.Budget) -> String {
        let accounts = budget.accountIDs.map(name)
        guard !accounts.isEmpty else { return creditsOnly(budget) }
        var carried: [String] = []
        var lastOut: Date?
        for (index, step) in budget.steps.enumerated() {
            let outlook = outlooks[Pool.stepID(budget: budget.id, index: index)]
            switch step {
            case let .accounts(ids):
                guard let outlook else { return "Still learning how fast you use \(Self.list(accounts))." }
                carried += ids.map(name)
                if outlook.runsOutAt == nil {
                    let who = Self.list(carried)
                    return "\(who) \(verb("cover", carried)) you until the reset, with \(Int(outlook.spare.rounded()))% to spare."
                }
                lastOut = outlook.runsOutAt
            case let .credits(source):
                let until = "\(Self.list(carried)) \(verb("cover", carried)) you until \(when(lastOut))."
                if let emptied = outlook?.runsOutAt {
                    return "\(until) After that \(name(source)) credits run out \(when(emptied)), before the reset."
                }
                if let cost = cost(ofStep: index, in: budget) {
                    return "\(until) After that about \(Self.dollars(cost)) of \(name(source)) credits."
                }
                return "\(until) After that \(name(source)) credits pay."
            case let .budget(other):
                return "\(Self.list(carried)) \(verb("cover", carried)) you until \(when(lastOut)). After that \(name(other)) takes over."
            }
        }
        return "\(Self.list(carried)) \(verb("run", carried)) out \(when(lastOut)), before the reset."
    }

    /// A budget of credits alone, said by its balance.
    private func creditsOnly(_ budget: Config.Budget) -> String {
        guard let index = budget.steps.firstIndex(where: { if case .credits = $0 { true } else { false } }),
              case let .credits(source) = budget.steps[index] else { return "Nothing pays for \(budget.name) yet." }
        guard let balance = credits[source] else { return "Waiting for the \(name(source)) balance." }
        let left = "\(Self.dollars(balance)) of \(name(source)) credits left"
        if let out = outlooks[Pool.stepID(budget: budget.id, index: index)]?.runsOutAt {
            return "\(left). At your usual pace they run out \(when(out))."
        }
        return "\(left)."
    }

    /// "later today", a weekday within six days, or a date further out.
    func when(_ date: Date?) -> String {
        guard let date else { return "the reset" }
        if calendar.isDate(date, inSameDayAs: now) { return "later today" }
        let style = Date.FormatStyle(locale: calendar.locale ?? .current, calendar: calendar, timeZone: calendar.timeZone)
        if date.timeIntervalSince(now) < 6 * 86_400 { return date.formatted(style.weekday(.wide)) }
        return date.formatted(style.day().month(.wide))
    }

    private func verb(_ plural: String, _ names: [String]) -> String {
        names.count > 1 ? plural : plural + "s"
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
