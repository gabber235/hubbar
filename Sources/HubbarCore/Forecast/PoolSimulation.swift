import Foundation

/// One account's budget as the simulation sees it, in list price dollars.
public struct AccountBudget: Hashable, Sendable {
    public var id: AccountID
    public var usedPercent: Double
    /// When the current window ends; it starts again full right after.
    public var resetsAt: Date
    public var windowSeconds: Int
    public var dollarsPerPercent: Double
    /// Use the hub does not see (the account is also used elsewhere), per hour.
    public var unseenPerHour: Double

    public init(id: AccountID, usedPercent: Double, resetsAt: Date, windowSeconds: Int, dollarsPerPercent: Double, unseenPerHour: Double = 0) {
        self.id = id
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.windowSeconds = windowSeconds
        self.dollarsPerPercent = dollarsPerPercent
        self.unseenPerHour = unseenPerHour
    }
}

/// Where a pool is headed if demand follows the usual pattern.
public struct PoolOutlook: Hashable, Sendable {
    public var pool: String
    /// The share of simulated futures in which every member is out of room at once.
    public var runOutChance: Double
    /// The median moment it runs out, among the futures where it does; nil when most futures never do.
    public var runsOutAt: Date?
    /// Per member, the median percent still unused just before its window resets: room that use
    /// could have taken.
    public var spareAtReset: [AccountID: Double]
    /// The days ahead, each with the median share of the pool that usual demand takes from it.
    public var days: [DayOutlook]
    /// Share of the pool used since the start of today.
    public var usedToday: Double

    public init(pool: String, runOutChance: Double, runsOutAt: Date?, spareAtReset: [AccountID: Double], days: [DayOutlook] = [], usedToday: Double = 0) {
        self.pool = pool
        self.runOutChance = runOutChance
        self.runsOutAt = runsOutAt
        self.spareAtReset = spareAtReset
        self.days = days
        self.usedToday = usedToday
    }

    /// The members' unused room at their resets, as a share of the whole pool.
    public var spare: Double {
        spareAtReset.isEmpty ? 0 : spareAtReset.values.reduce(0, +) / Double(spareAtReset.count)
    }
}

/// One day ahead in a pool's outlook. "Percent" is a share of the whole pool: for a pool of two
/// accounts, 100% is both accounts' windows.
public struct DayOutlook: Hashable, Sendable {
    public var start: Date
    /// For today, only the part still ahead.
    public var usualPercent: Double

    public init(start: Date, usualPercent: Double) {
        self.start = start
        self.usualPercent = usualPercent
    }
}

/// Plays demand paths through a chain of pools: demand goes to the first pool, and what a pool
/// cannot serve goes on to its overflow. Inside a pool, demand takes the account that resets
/// soonest first, which wastes the least room; the hub's own order is not known.
public enum PoolSimulation {
    public static func run(chain: [(pool: String, accounts: [AccountBudget])], demand: DemandPaths, calendar: Calendar = .current) -> [PoolOutlook] {
        let paths = demand.paths
        var runOuts: [[Date]] = Array(repeating: [], count: chain.count)
        var spares: [AccountID: [Double]] = [:]
        // Which day each hour falls on, and per pool and day the dollars each path served.
        var dayStarts: [Date] = []
        let dayOfSlot = demand.slots.map { slot in
            let day = calendar.startOfDay(for: slot)
            if dayStarts.last != day { dayStarts.append(day) }
            return dayStarts.count - 1
        }
        var served = Array(repeating: Array(repeating: [Double](), count: dayStarts.count), count: chain.count)

        for path in paths {
            var servedToday = Array(repeating: Array(repeating: 0.0, count: dayStarts.count), count: chain.count)
            var pools = chain.map { $0.accounts }
            var resetPassed = pools.map { $0.map { _ in false } }
            var room = pools.map { $0.map { ($0.usedPercent < 100 ? 100 - $0.usedPercent : 0) * $0.dollarsPerPercent } }
            var ranOut = chain.map { _ in false }

            for (hour, slot) in demand.slots.enumerated() {
                for p in pools.indices {
                    for a in pools[p].indices where slot >= pools[p][a].resetsAt {
                        if !resetPassed[p][a] {
                            resetPassed[p][a] = true
                            spares[pools[p][a].id, default: []].append(room[p][a] / pools[p][a].dollarsPerPercent)
                        }
                        room[p][a] = 100 * pools[p][a].dollarsPerPercent
                        pools[p][a].resetsAt += Double(pools[p][a].windowSeconds)
                    }
                    for a in pools[p].indices {
                        room[p][a] = max(0, room[p][a] - pools[p][a].unseenPerHour)
                    }
                }
                var left = path[hour]
                for p in pools.indices {
                    for a in pools[p].indices.sorted(by: { pools[p][$0].resetsAt < pools[p][$1].resetsAt }) where left > 0 {
                        let take = min(room[p][a], left)
                        room[p][a] -= take
                        left -= take
                        servedToday[p][dayOfSlot[hour]] += take
                    }
                    if !ranOut[p], !pools[p].isEmpty, room[p].allSatisfy({ $0 <= 0 }) {
                        ranOut[p] = true
                        runOuts[p].append(slot)
                    }
                }
            }
            for p in chain.indices {
                for d in dayStarts.indices { served[p][d].append(servedToday[p][d]) }
            }
            // Members whose reset lies past the horizon report the room they end with.
            for p in pools.indices {
                for a in pools[p].indices where !resetPassed[p][a] {
                    spares[pools[p][a].id, default: []].append(room[p][a] / pools[p][a].dollarsPerPercent)
                }
            }
        }

        return chain.indices.map { p in
            let times = runOuts[p].sorted()
            let chance = paths.isEmpty ? 0 : Double(times.count) / Double(paths.count)
            return PoolOutlook(
                pool: chain[p].pool,
                runOutChance: chance,
                runsOutAt: chance >= 0.5 ? times[times.count / 2] : nil,
                spareAtReset: Dictionary(uniqueKeysWithValues: chain[p].accounts.map { ($0.id, median(spares[$0.id] ?? [])) }),
                days: dayStarts.indices.map { d in
                    let perPercent = chain[p].accounts.reduce(0) { $0 + $1.dollarsPerPercent }
                    return DayOutlook(start: dayStarts[d], usualPercent: perPercent > 0 ? median(served[p][d]) / perPercent : 0)
                }
            )
        }
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted.count.isMultiple(of: 2) ? (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2 : sorted[sorted.count / 2]
    }
}
