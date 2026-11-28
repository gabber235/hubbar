import Foundation

/// How much a pool has used, measured in list price dollars, with what usual days would have used
/// by now. Unlike `PoolOutlook` it exists for every pool with history, also while hubbar is still
/// learning what a percent is worth; the percent figures are nil until then.
public struct PoolStats: Hashable, Sendable {
    public var pool: String
    /// The start of the pool's current window (the earliest member's), or of the last seven days
    /// when no window is known.
    public var windowStart: Date
    /// Spent since `windowStart`.
    public var spent: Double
    /// Spent since the start of today.
    public var spentToday: Double
    /// Spent since `windowStart` per model family, most first.
    public var models: [ModelSpend]
    /// The last fourteen days, today last, with what each spent.
    public var pastDays: [DaySpend]
    /// What usual days spend from the start of today until now.
    public var usualToday: Double?
    /// Today hour by hour on the clock: what each hour so far spent, and what a usual day spends
    /// in each of the 24 (empty while hubbar has no whole day to learn from).
    public var todayHours: [Double]
    public var usualHours: [Double]
    /// The members' dollars per percent added up, so a dollar amount reads as a share of the pool.
    public var dollarsPerPercent: Double?
    /// The share of the pool usual days would have used by now in this window, counting the use
    /// the hub does not see.
    public var usualUsed: Double?

    public init(pool: String, windowStart: Date, spent: Double, spentToday: Double, models: [ModelSpend], pastDays: [DaySpend], usualToday: Double? = nil, todayHours: [Double] = [], usualHours: [Double] = [], dollarsPerPercent: Double? = nil, usualUsed: Double? = nil) {
        self.pool = pool
        self.windowStart = windowStart
        self.spent = spent
        self.spentToday = spentToday
        self.models = models
        self.pastDays = pastDays
        self.usualToday = usualToday
        self.todayHours = todayHours
        self.usualHours = usualHours
        self.dollarsPerPercent = dollarsPerPercent
        self.usualUsed = usualUsed
    }

    /// A dollar amount as a share of the pool, once that is known.
    public func percent(_ dollars: Double) -> Double? {
        dollarsPerPercent.map { $0 > 0 ? dollars / $0 : 0 }
    }
}

public struct ModelSpend: Hashable, Sendable {
    public var model: String
    public var dollars: Double

    public init(model: String, dollars: Double) {
        self.model = model
        self.dollars = dollars
    }
}

public struct DaySpend: Hashable, Sendable {
    public var start: Date
    public var dollars: Double

    public init(start: Date, dollars: Double) {
        self.start = start
        self.dollars = dollars
    }
}
