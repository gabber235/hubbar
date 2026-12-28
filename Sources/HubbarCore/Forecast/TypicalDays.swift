import Foundation

/// Forecasts demand by replaying whole past days: the rest of the window is filled with days drawn
/// from the history, weekdays for weekdays and weekend days for weekend days, recent days more
/// likely than old ones. Drawing whole days keeps the shape of a real day (quiet nights, busy
/// afternoons, the occasional day off) instead of averaging it away.
///
/// The level is nudged a little toward how this window has gone so far, so a busy week leans busy.
/// In a five week backtest on real logs this missed the weekly total by 12% at the median, against
/// 15 to 17% for time series foundation models and 21% for straight line extrapolation.
public struct TypicalDays: Sendable {
    /// Days this old count half as much as today. What someone works on changes within a week: over six
    /// weeks of real logs 4 days missed the next day by a third less than 14 where the level had
    /// shifted, and about as much where it had not.
    public static let halfLifeDays = 4.0
    /// How far the level moves toward this window's pace: 0 ignores it, 1 follows it fully.
    public static let nudge = 0.2

    struct Day: Sendable {
        let start: Date
        let weekend: Bool
        /// Demand per hour of the day, by the hour on the clock (a day with a clock change still has 24).
        let hours: [Double]
    }

    let days: [Day]
    let calendar: Calendar

    /// - Parameters:
    ///   - hourly: demand per hour, keyed by the start of the hour; hours missing are zero.
    ///   - historyStart: when the history begins. Only whole days after it and before today count.
    public init(hourly: [Date: Double], historyStart: Date, now: Date, calendar: Calendar) {
        self.calendar = calendar
        var days: [Day] = []
        guard var day = calendar.nextDate(after: historyStart.addingTimeInterval(-1), matching: DateComponents(hour: 0), matchingPolicy: .nextTime) else {
            self.days = []
            return
        }
        let today = calendar.startOfDay(for: now)
        while day < today {
            let next = calendar.date(byAdding: .day, value: 1, to: day)!
            var hours = [Double](repeating: 0, count: 24)
            var slot = day
            while slot < next {
                hours[calendar.component(.hour, from: slot)] += hourly[slot] ?? 0
                slot += 3600
            }
            days.append(Day(start: day, weekend: calendar.isDateInWeekend(day), hours: hours))
            day = next
        }
        self.days = days
    }

    public var isEmpty: Bool { days.isEmpty }

    /// Demand paths for the hours from `now` to `end`: `paths[i][h]` is path i's demand in the hour
    /// starting at `slots[h]` (the first slot counts only its part after `now`). `spentSoFar` is
    /// what was actually spent since `windowStart`, which sets the level nudge.
    public func paths(from now: Date, to end: Date, count: Int, windowStart: Date, spentSoFar: Double, seed: UInt64 = 1) -> DemandPaths {
        let first = calendar.dateInterval(of: .hour, for: now)!.start
        var slots: [Date] = []
        var slot = first
        while slot < end {
            slots.append(slot)
            slot += 3600
        }
        guard !days.isEmpty, !slots.isEmpty else { return DemandPaths(slots: slots, paths: Array(repeating: Array(repeating: 0, count: slots.count), count: count)) }

        let weights = days.map { pow(0.5, now.timeIntervalSince($0.start) / 86_400 / Self.halfLifeDays) }
        let scale = levelScale(windowStart: windowStart, now: now, spent: spentSoFar, weights: weights)
        let firstFraction = 1 - now.timeIntervalSince(first) / 3600

        // Slots grouped by the day they fall on, so each path draws one past day per future day.
        var segments: [(weekend: Bool, slots: [(index: Int, hour: Int)])] = []
        var lastDay: Date?
        for (index, slot) in slots.enumerated() {
            let day = calendar.startOfDay(for: slot)
            if day != lastDay {
                segments.append((calendar.isDateInWeekend(day), []))
                lastDay = day
            }
            segments[segments.count - 1].slots.append((index, calendar.component(.hour, from: slot)))
        }

        let pools = [false, true].map { weekend in Sampler(days: days, weights: weights, weekend: weekend) }
        var random = SplitMix64(seed: seed)
        var paths: [[Double]] = []
        paths.reserveCapacity(count)
        for _ in 0 ..< count {
            var path = [Double](repeating: 0, count: slots.count)
            for segment in segments {
                let day = days[pools[segment.weekend ? 1 : 0].draw(&random)]
                for (index, hour) in segment.slots {
                    path[index] = day.hours[hour] * scale * (index == 0 ? firstFraction : 1)
                }
            }
            paths.append(path)
        }
        return DemandPaths(slots: slots, paths: paths)
    }

    /// How this window's spend so far compares with what typical days would have spent in the same
    /// hours, moved only `nudge` of the way and kept within a factor of four.
    private func levelScale(windowStart: Date, now: Date, spent: Double, weights: [Double]) -> Double {
        let expected = usual(from: windowStart, to: now, weights: weights)
        guard expected > 0 else { return 1 }
        return min(4, max(0.25, 1 - Self.nudge + Self.nudge * spent / expected))
    }

    /// What usual days spend between two moments, recent days weighing more, as seen from `end`.
    public func usual(from start: Date, to end: Date) -> Double {
        guard !days.isEmpty else { return 0 }
        return usual(from: start, to: end, weights: days.map { pow(0.5, end.timeIntervalSince($0.start) / 86_400 / Self.halfLifeDays) })
    }

    private func usual(from start: Date, to end: Date, weights: [Double]) -> Double {
        var total = 0.0
        var slot = calendar.dateInterval(of: .hour, for: start)!.start
        let means = [false, true].map { weekend in meanDay(weekend: weekend, weights: weights) }
        while slot < end {
            // The first and last hour count only the part inside the stretch.
            let overlap = (min(slot + 3600, end).timeIntervalSince(max(slot, start))) / 3600
            total += max(0, overlap) * means[calendar.isDateInWeekend(slot) ? 1 : 0][calendar.component(.hour, from: slot)]
            slot += 3600
        }
        return total
    }

    /// The weighted average day of one kind, or of all days when there are none of that kind.
    private func meanDay(weekend: Bool, weights: [Double]) -> [Double] {
        let picked = days.indices.filter { days[$0].weekend == weekend }
        let chosen = picked.isEmpty ? Array(days.indices) : picked
        let total = chosen.reduce(0) { $0 + weights[$1] }
        var mean = [Double](repeating: 0, count: 24)
        for index in chosen {
            for hour in 0 ..< 24 { mean[hour] += days[index].hours[hour] * weights[index] / total }
        }
        return mean
    }
}

/// Possible futures of demand, one value per hour.
public struct DemandPaths: Sendable {
    public let slots: [Date]
    public let paths: [[Double]]
}

/// Draws past days of one kind by weight; falls back to all days when there are none of that kind.
private struct Sampler {
    let indices: [Int]
    let cumulative: [Double]

    init(days: [TypicalDays.Day], weights: [Double], weekend: Bool) {
        let picked = days.indices.filter { days[$0].weekend == weekend }
        indices = picked.isEmpty ? Array(days.indices) : picked
        var running = 0.0
        cumulative = indices.map { running += weights[$0]; return running }
    }

    func draw(_ random: inout SplitMix64) -> Int {
        let target = Double(random.next() >> 11) / Double(1 << 53) * cumulative.last!
        var low = 0, high = cumulative.count - 1
        while low < high {
            let mid = (low + high) / 2
            if cumulative[mid] > target { high = mid } else { low = mid + 1 }
        }
        return indices[low]
    }
}

/// A small seeded generator, so the same history always gives the same forecast.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
