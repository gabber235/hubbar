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

    public static func evaluate(
        reportedRemaining: Double?,
        reportedTotalPurchased: Double?,
        ledger: [CreditLedgerEntry],
        dailySpend: [CreditDaySpend],
        spentSinceLedger: Double,
        now: Date
    ) -> Forecast {
        let ledgerTotal = ledger.reduce(0.0) { $0 + $1.amountDollars }
        let totalPurchased: Double? = reportedTotalPurchased ?? (ledger.isEmpty ? nil : ledgerTotal)
        let effectiveSpent: Double
        if let earliestLedger = ledger.map(\.timestamp).min(), !dailySpend.isEmpty {
            // Only subtract spend on or after the day of the earliest ledger top-up entry.
            let anchorDay = utcCalendar.startOfDay(for: earliestLedger)
            effectiveSpent = dailySpend.filter { $0.start >= anchorDay }.reduce(0.0) { $0 + $1.dollars }
        } else {
            effectiveSpent = spentSinceLedger
        }
        let remaining: Double? = if let reportedRemaining {
            max(0, reportedRemaining)
        } else if !ledger.isEmpty {
            max(0, ledgerTotal - effectiveSpent)
        } else {
            nil
        }

        let burn = weightedDailyBurn(dailySpend: dailySpend, now: now)
        var runwayDays: Double?
        var runsOutAt: Date?
        if let remaining, let burn, burn > 1e-6 {
            runwayDays = remaining / burn
            runsOutAt = now.addingTimeInterval(runwayDays! * 86_400)
        }

        return Forecast(
            remainingDollars: remaining,
            totalPurchasedDollars: totalPurchased,
            dailyBurnRate: burn,
            runwayDays: runwayDays,
            runsOutAt: runsOutAt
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

    private static let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }()
}
