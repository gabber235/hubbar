import Foundation

/// Learns how many list price dollars one percent of an account's window is, by comparing what the
/// provider reported with what the history says was spent.
///
/// Within one window, the rise in percent between two moments was caused by the spend between
/// them. The earlier moment is the window's start (at 0%) when the history covers it, else the
/// window's first reading. Each window contributes its largest such rise; the estimate is total
/// spend over total rise across the most recent windows, so a window with more use (and less
/// rounding error) counts for more.
public enum Calibration {
    /// Rises under this are too coarse to learn from: providers round to whole percents.
    public static let minimumPercent = 2.0
    /// How many recent windows the estimate looks at, so it follows a provider changing its limits.
    public static let windows = 4
    static let sameWindow: TimeInterval = 5 * 60

    /// - Parameters:
    ///   - samples: one account's readings of one window length, in any order.
    ///   - historyStart: when the usage history begins.
    ///   - spent: list price dollars the account spent between two moments.
    /// - Returns: dollars per percent, or nil while no window has risen enough to tell.
    public static func dollarsPerPercent(samples: [QuotaSample], historyStart: Date, spent: (Date, Date) -> Double) -> Double? {
        let rises = windowRises(samples: samples, historyStart: historyStart)
            .filter { $0.percent >= minimumPercent }
            .sorted { $0.from > $1.from }
            .prefix(windows)
        let percent = rises.reduce(0) { $0 + $1.percent }
        guard percent > 0 else { return nil }
        let dollars = rises.reduce(0) { $0 + spent($1.from, $1.to) }
        return dollars > 0 ? dollars / percent : nil
    }

    /// Use the history does not show, per hour, for an account that is also used without the hub:
    /// the rise in its current window beyond what the seen spend explains, spread over the time it
    /// took. Nil until the current window has two moments to compare.
    public static func unseenPerHour(samples: [QuotaSample], historyStart: Date, dollarsPerPercent: Double, spent: (Date, Date) -> Double) -> Double? {
        guard let current = windowRises(samples: samples, historyStart: historyStart).max(by: { $0.to < $1.to }),
              current.to > current.from
        else { return nil }
        let unseenPercent = max(0, current.percent - spent(current.from, current.to) / dollarsPerPercent)
        return unseenPercent * dollarsPerPercent / (current.to.timeIntervalSince(current.from) / 3600)
    }

    struct Rise {
        let reset: Date
        let from: Date
        let to: Date
        let percent: Double
    }

    /// Per window, the rise from its start (or first reading inside the history) to its latest reading.
    static func windowRises(samples: [QuotaSample], historyStart: Date) -> [Rise] {
        // Readings of one window agree on its reset to within rounding, so readings whose resets
        // lie within a few minutes of each other belong to the same window.
        let usable = samples
            .filter { $0.window.resetsAt != nil && $0.observedAt >= historyStart }
            .sorted { $0.window.resetsAt! < $1.window.resetsAt! }
        var groups: [[QuotaSample]] = []
        for sample in usable {
            if let last = groups.last?.last, sample.window.resetsAt!.timeIntervalSince(last.window.resetsAt!) < sameWindow {
                groups[groups.count - 1].append(sample)
            } else {
                groups.append([sample])
            }
        }
        return groups.map { group in
            let latest = group.max { $0.observedAt < $1.observedAt }!
            let start = latest.window.resetsAt!.addingTimeInterval(-Double(latest.window.length.seconds))
            if start >= historyStart {
                return Rise(reset: latest.window.resetsAt!, from: start, to: latest.observedAt, percent: latest.window.usedPercent)
            }
            let earliest = group.min { $0.observedAt < $1.observedAt }!
            return Rise(reset: latest.window.resetsAt!, from: earliest.observedAt, to: latest.observedAt, percent: latest.window.usedPercent - earliest.window.usedPercent)
        }
    }
}
