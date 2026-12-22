import Foundation

/// Offline, fixed-order routing of *whole requests*. A request that cannot
/// fit in both windows moves to the next account, then to a shared balance.
/// This is a scenario assumption, not a reconstruction of hub routing.
struct ShadowBudget: Sendable {
    struct Call: Sendable {
        let time: Date
        let dollars: Double
    }

    struct Outcome: Sendable, Equatable {
        var firstFallback: Date?
        var paid = 0.0
        var interrupted: Date?
        var served: [AccountID: Double] = [:]
        var blocked: Set<WindowLength> = []
    }

    /// Subtract in decimal before multiplying by the exchange rate. At
    /// 99.9% used even one ULP of the binary remainder cannot recover 0.1.
    private struct Window: Sendable {
        let capacity: Decimal
        let seconds: Double
        var reset: Date
        var remaining: Decimal

        init?(_ budget: AccountBudget) {
            guard let rate = Decimal(string: String(budget.dollarsPerPercent)), rate > 0,
                  let used = Decimal(string: String(budget.usedPercent)) else { return nil }
            capacity = 100 * rate
            seconds = Double(budget.windowSeconds)
            reset = budget.resetsAt
            remaining = (100 - used) * rate
            guard !capacity.isNaN, !remaining.isNaN else { return nil }
        }

        mutating func advance(to time: Date) {
            guard time >= reset else { return }
            let periods = floor(time.timeIntervalSince(reset) / seconds) + 1
            reset.addTimeInterval(periods * seconds)
            remaining = capacity
        }
    }

    private struct Account: Sendable {
        let id: AccountID
        var short: Window
        var week: Window

        mutating func take(_ cost: Decimal, at time: Date, blocked: inout Set<WindowLength>) -> Bool {
            short.advance(to: time)
            week.advance(to: time)
            let fitsShort = short.remaining >= cost
            let fitsWeek = week.remaining >= cost
            if !fitsShort { blocked.insert(.fiveHours) }
            if !fitsWeek { blocked.insert(.weekly) }
            guard fitsShort && fitsWeek else { return false }
            short.remaining -= cost
            week.remaining -= cost
            return true
        }
    }

    let asOf: Date
    private let accounts: [Account]
    private let credits: Double

    /// Reconcile both limits using only revisions available at the cutoff.
    /// Require synchronized readings. Carrying an older balance forward could
    /// spend the intervening quota twice. Route and credit balance must also
    /// come from this checkpoint, never from today's configuration.
    init?(route: [AccountID], credits: Double, readings: [QuotaSample],
          keeper: KeeperSnapshot, historyStart: Date, freshness: TimeInterval = 0,
          coverage: [ClosedRange<Date>]? = nil) {
        var windows: [AccountBudget] = []
        var synchronized: Date?
        for id in route {
            for length in [WindowLength.fiveHours, .weekly] {
                guard let reading = readings.filter({
                    $0.account == id && $0.window.kind == LimitKind(length) && $0.observedAt <= keeper.asOf
                }).max(by: { $0.observedAt < $1.observedAt }),
                keeper.asOf.timeIntervalSince(reading.observedAt) <= freshness,
                synchronized == nil || synchronized == reading.observedAt,
                !keeper.events.contains(where: { $0.account == id && $0.timestamp > reading.observedAt }),
                let reset = reading.window.resetsAt,
                case let .stable(rate) = QuotaReconciliation.check(
                    account: id, length: length, samples: readings, keeper: keeper, historyStart: historyStart, coverage: coverage
                ) else { return nil }
                synchronized = reading.observedAt
                windows.append(AccountBudget(id: id, usedPercent: reading.window.usedPercent,
                                             resetsAt: reset, windowSeconds: length.seconds, dollarsPerPercent: rate))
            }
        }
        self.init(asOf: keeper.asOf, windows: windows, credits: credits)
    }

    /// Freeze one complete, reconciled snapshot at the decision time.
    /// No implicit unlimited room for missing windows or unknown balances.
    init?(asOf: Date, windows: [AccountBudget], credits: Double) {
        guard credits.isFinite, credits >= 0, !windows.isEmpty else { return nil }
        var pairs: [Account] = []
        let grouped = Dictionary(grouping: windows, by: \.id)
        for window in windows where window.windowSeconds == WindowLength.fiveHours.seconds {
            guard let group = grouped[window.id], group.count == 2,
                  let week = group.first(where: { $0.windowSeconds == WindowLength.weekly.seconds }),
                  group.allSatisfy({ $0.resetsAt > asOf && $0.resetsAt.timeIntervalSince(asOf) <= Double($0.windowSeconds)
                      && $0.dollarsPerPercent.isFinite && $0.dollarsPerPercent > 0
                      && (0...100).contains($0.usedPercent) && $0.blockedUntil == nil && $0.unseenPerHour == 0 })
            else { return nil }
            guard let short = Window(window), let long = Window(week) else { return nil }
            pairs.append(Account(id: window.id, short: short, week: long))
        }
        guard pairs.count == grouped.count else { return nil }
        self.asOf = asOf
        self.accounts = pairs
        self.credits = credits
    }

    /// Input order breaks timestamp ties, so callers put committed work first.
    func play(_ calls: [Call]) -> Outcome? {
        var route = accounts
        // Use the decimal spelling of the quoted amounts. Binary subtraction
        // can leave 0.30 minus 0.10 just below the next 0.20 charge.
        guard var balance = Decimal(string: String(credits)) else { return nil }
        var paid: Decimal = 0
        var result = Outcome()
        for call in calls.sorted(by: { $0.time < $1.time }) {
            guard call.time >= asOf, call.dollars.isFinite, call.dollars > 0,
                  let cost = Decimal(string: String(call.dollars)), cost > 0 else { return nil }
            if let index = route.indices.first(where: { route[$0].take(cost, at: call.time, blocked: &result.blocked) }) {
                if index > 0 && result.firstFallback == nil { result.firstFallback = call.time }
                result.served[route[index].id, default: 0] += call.dollars
            } else if cost <= balance {
                balance -= cost
                paid += cost
                result.paid = min(credits, NSDecimalNumber(decimal: paid).doubleValue)
            } else {
                result.interrupted = call.time
                break
            }
        }
        return result
    }
}
