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
    /// Until when a shorter limit that is full keeps the account from serving, whatever room this
    /// window has.
    public var blockedUntil: Date?

    public init(id: AccountID, usedPercent: Double, resetsAt: Date, windowSeconds: Int, dollarsPerPercent: Double, unseenPerHour: Double = 0, blockedUntil: Date? = nil) {
        self.id = id
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.windowSeconds = windowSeconds
        self.dollarsPerPercent = dollarsPerPercent
        self.unseenPerHour = unseenPerHour
        self.blockedUntil = blockedUntil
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
    /// The median dollars this pool serves of its own chain's demand until the horizon. Where
    /// several budgets share a credits balance, this is only this budget's draw on it.
    public var served: Double

    public init(pool: String, runOutChance: Double, runsOutAt: Date?, spareAtReset: [AccountID: Double], days: [DayOutlook] = [], usedToday: Double = 0, served: Double = 0) {
        self.pool = pool
        self.runOutChance = runOutChance
        self.runsOutAt = runsOutAt
        self.spareAtReset = spareAtReset
        self.days = days
        self.usedToday = usedToday
        self.served = served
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
    /// What usual demand asks for that day, also once the pool is empty. Nil after
    /// its first reset, and for a pool while one before it has room.
    public var wantedPercent: Double?

    public init(start: Date, usualPercent: Double, wantedPercent: Double? = nil) {
        self.start = start
        self.usualPercent = usualPercent
        self.wantedPercent = wantedPercent
    }
}

/// Plays demand paths through a chain of pools: demand goes to the first pool, and what a pool
/// cannot serve goes on to its overflow. Inside a pool, demand takes the account that resets
/// soonest first, which wastes the least room; the hub's own order is not known.
public enum PoolSimulation {
    /// A budget's pools in the order demand reaches them, each with its members.
    public typealias Chain = [(pool: String, accounts: [AccountBudget])]

    /// Whether the account serves in the hour from `slot`: its short limit is back before half of it.
    private static func serves(_ account: AccountBudget, in slot: Date) -> Bool {
        account.blockedUntil.map { $0 < slot + 1800 } ?? true
    }

    public static func run(chain: Chain, demand: DemandPaths, calendar: Calendar = .current) -> [PoolOutlook] {
        run(together: [(chain, demand)], calendar: calendar)[0]
    }

    /// Plays several chains side by side, hour by hour, each with its own demand. Members with one
    /// id are one room: a credits balance that more than one budget ends in pays for all of them
    /// once, not once each. Every chain's demand starts at the same hour and has as many paths,
    /// though a chain may stop earlier. The outlooks come back per chain, in order.
    public static func run(together plays: [(chain: Chain, demand: DemandPaths)], calendar: Calendar = .current) -> [[PoolOutlook]] {
        let pathCount = plays.first?.demand.paths.count ?? 0
        let start = plays.lazy.compactMap(\.demand.slots.first).first
        precondition(plays.allSatisfy { $0.demand.paths.count == pathCount && ($0.demand.slots.isEmpty || $0.demand.slots.first == start) },
                     "chains played together start at one hour with as many paths")
        var key: [AccountID: Int] = [:]
        for member in plays.flatMap({ $0.chain.flatMap(\.accounts) }) where key[member.id] == nil {
            key[member.id] = key.count
        }
        let hours = plays.map(\.demand.slots.count).max() ?? 0
        var runOuts = plays.map { Array(repeating: [Date](), count: $0.chain.count) }
        var spares = plays.map { _ in [AccountID: [Double]]() }
        // Which day each hour falls on, and per pool and day the dollars each path served.
        var dayStarts = plays.map { _ in [Date]() }
        let dayOfSlot = plays.indices.map { c in
            plays[c].demand.slots.map { slot in
                let day = calendar.startOfDay(for: slot)
                if dayStarts[c].last != day { dayStarts[c].append(day) }
                return dayStarts[c].count - 1
            }
        }
        var served = plays.indices.map { c in Array(repeating: Array(repeating: [Double](), count: dayStarts[c].count), count: plays[c].chain.count) }
        var servedInAll = plays.map { Array(repeating: [Double](), count: $0.chain.count) }

        for path in 0..<pathCount {
            var servedToday = plays.indices.map { c in Array(repeating: Array(repeating: 0.0, count: dayStarts[c].count), count: plays[c].chain.count) }
            var pools = plays.map { $0.chain.map(\.accounts) }
            var resetPassed = pools.map { $0.map { $0.map { _ in false } } }
            var room = Array(repeating: 0.0, count: key.count)
            for member in pools.joined().joined() {
                room[key[member.id]!] = (member.usedPercent < 100 ? 100 - member.usedPercent : 0) * member.dollarsPerPercent
            }
            var ranOut = plays.map { $0.chain.map { _ in false } }
            // Members whose reset lies past a chain's horizon report the room they end it with.
            func finish(_ c: Int) {
                for p in pools[c].indices {
                    for a in pools[c][p].indices where !resetPassed[c][p][a] {
                        spares[c][pools[c][p][a].id, default: []].append(room[key[pools[c][p][a].id]!] / pools[c][p][a].dollarsPerPercent)
                    }
                }
            }
            for c in plays.indices where plays[c].demand.slots.isEmpty { finish(c) }

            for hour in 0..<hours {
                let playing = plays.indices.filter { hour < plays[$0].demand.slots.count }
                for c in playing {
                    let slot = plays[c].demand.slots[hour]
                    for p in pools[c].indices {
                        for a in pools[c][p].indices where slot >= pools[c][p][a].resetsAt {
                            let k = key[pools[c][p][a].id]!
                            if !resetPassed[c][p][a] {
                                resetPassed[c][p][a] = true
                                spares[c][pools[c][p][a].id, default: []].append(room[k] / pools[c][p][a].dollarsPerPercent)
                            }
                            room[k] = 100 * pools[c][p][a].dollarsPerPercent
                            pools[c][p][a].resetsAt += Double(pools[c][p][a].windowSeconds)
                        }
                        for member in pools[c][p] {
                            room[key[member.id]!] = max(0, room[key[member.id]!] - member.unseenPerHour)
                        }
                    }
                }
                for c in playing {
                    var left = plays[c].demand.paths[path][hour]
                    for p in pools[c].indices {
                        for a in pools[c][p].indices.sorted(by: { pools[c][p][$0].resetsAt < pools[c][p][$1].resetsAt }) where left > 0 && serves(pools[c][p][a], in: plays[c].demand.slots[hour]) {
                            let k = key[pools[c][p][a].id]!
                            let take = min(room[k], left)
                            room[k] -= take
                            left -= take
                            servedToday[c][p][dayOfSlot[c][hour]] += take
                        }
                    }
                }
                // A pool runs out once every member is empty, whichever chain took the last of a shared room.
                for c in playing {
                    for p in pools[c].indices where !ranOut[c][p] && !pools[c][p].isEmpty && pools[c][p].allSatisfy({ room[key[$0.id]!] <= 0 }) {
                        ranOut[c][p] = true
                        runOuts[c][p].append(plays[c].demand.slots[hour])
                    }
                    if hour == plays[c].demand.slots.count - 1 { finish(c) }
                }
            }
            for c in plays.indices {
                for p in plays[c].chain.indices {
                    for d in dayStarts[c].indices { served[c][p][d].append(servedToday[c][p][d]) }
                    servedInAll[c][p].append(servedToday[c][p].reduce(0, +))
                }
            }
        }

        return plays.indices.map { c in
            let chain = plays[c].chain
            return chain.indices.map { p in
                let times = runOuts[c][p].sorted()
                let chance = pathCount == 0 ? 0 : Double(times.count) / Double(pathCount)
                let perPercent = chain[p].accounts.reduce(0) { $0 + $1.dollarsPerPercent }
                return PoolOutlook(
                    pool: chain[p].pool,
                    runOutChance: chance,
                    runsOutAt: chance >= 0.5 ? times[times.count / 2] : nil,
                    spareAtReset: Dictionary(uniqueKeysWithValues: chain[p].accounts.map { ($0.id, median(spares[c][$0.id] ?? [])) }),
                    days: dayStarts[c].indices.map { d in
                        DayOutlook(start: dayStarts[c][d], usualPercent: perPercent > 0 ? median(served[c][p][d]) / perPercent : 0)
                    },
                    served: median(servedInAll[c][p])
                )
            }
        }
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted.count.isMultiple(of: 2) ? (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2 : sorted[sorted.count / 2]
    }
}
