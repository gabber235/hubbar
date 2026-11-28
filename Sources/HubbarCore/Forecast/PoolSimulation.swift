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

    public init(pool: String, runOutChance: Double, runsOutAt: Date?, spareAtReset: [AccountID: Double]) {
        self.pool = pool
        self.runOutChance = runOutChance
        self.runsOutAt = runsOutAt
        self.spareAtReset = spareAtReset
    }
}

/// Plays demand paths through a chain of pools: demand goes to the first pool, and what a pool
/// cannot serve goes on to its overflow. Inside a pool, demand takes the account that resets
/// soonest first, which wastes the least room; the hub's own order is not known.
public enum PoolSimulation {
    public static func run(chain: [(pool: String, accounts: [AccountBudget])], demand: DemandPaths) -> [PoolOutlook] {
        let paths = demand.paths
        var runOuts: [[Date]] = Array(repeating: [], count: chain.count)
        var spares: [AccountID: [Double]] = [:]

        for path in paths {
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
                    }
                    if !ranOut[p], !pools[p].isEmpty, room[p].allSatisfy({ $0 <= 0 }) {
                        ranOut[p] = true
                        runOuts[p].append(slot)
                    }
                }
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
                spareAtReset: Dictionary(uniqueKeysWithValues: chain[p].accounts.map { ($0.id, median(spares[$0.id] ?? [])) })
            )
        }
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted.count.isMultiple(of: 2) ? (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2 : sorted[sorted.count / 2]
    }
}
