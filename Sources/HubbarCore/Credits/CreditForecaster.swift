import Foundation

/// Computes exponentially-weighted daily burn rate and runway (`days` until `$0`) for a prepaid
/// cloud credit balance, applying any manual top-up ledger entries when the upstream provider API
/// reports spend without an explicit remaining balance.
public enum CreditForecaster {
    /// Days this old weigh half as much as today, matching `TypicalDays.halfLifeDays`.
    public static let halfLifeDays = 14.0

    public struct Forecast: Equatable, Sendable {
        public var remainingDollars: Double?
        public var totalPurchasedDollars: Double?
        public var dailyBurnRate: Double?
        public var runwayDays: Double?
        public var runsOutAt: Date?
    }

    /// Works out what is left and how long it lasts. A balance the provider reports wins; otherwise
    /// it is the ledger's top-ups minus what was spent since the first of them.
    static func evaluate(_ report: CreditReport, ledger: [CreditLedgerEntry], now: Date) -> Forecast {
        let toppedUp = ledger.reduce(0.0) { $0 + $1.amountDollars }
        var remaining = report.remaining
        if remaining == nil, let first = ledger.map(\.timestamp).min() {
            let firstDay = Calendar.utc.startOfDay(for: first)
            let spent = report.daily.isEmpty
                ? report.spent30d
                : report.daily.filter { $0.start >= firstDay }.reduce(0.0) { $0 + $1.dollars }
            remaining = toppedUp - spent
        }
        remaining = remaining.map { max(0, $0) }

        let burn = switch report.burn {
        case .fromDays: weightedDailyBurn(dailySpend: report.daily, now: now)
        case let .reported(dollars): dollars
        }
        var runway: Double?
        if let remaining, let burn, burn > 1e-6 { runway = remaining / burn }
        return Forecast(
            remainingDollars: remaining,
            totalPurchasedDollars: report.purchased ?? (ledger.isEmpty ? nil : toppedUp),
            dailyBurnRate: burn,
            runwayDays: runway,
            runsOutAt: runway.map { now.addingTimeInterval($0 * 86_400) }
        )
    }

    /// Exponentially-weighted daily burn over completed/observed days.
    public static func weightedDailyBurn(dailySpend: [CreditDaySpend], now: Date) -> Double? {
        guard !dailySpend.isEmpty else { return nil }
        var weightedSum = 0.0
        var weightTotal = 0.0
        for day in dailySpend {
            let ageDays = max(0, now.timeIntervalSince(day.start) / 86_400)
            let weight = pow(0.5, ageDays / halfLifeDays)
            weightedSum += day.dollars * weight
            weightTotal += weight
        }
        guard weightTotal > 0, weightedSum > 0 else { return nil }
        return weightedSum / weightTotal
    }
}
