import Foundation

/// Learns how many list price dollars one percent of an account's window is, by comparing what the
/// provider reported with what the history says was spent.
///
/// A window that resets at `resetsAt` began one window length earlier at 0%. So a reading of `p`%
/// at time `t` means the spend from the window's start to `t` cost `p` percent. Each past window
/// contributes its latest reading; the estimate is total spend over total percent across the most
/// recent windows, so a window with more use (and less rounding error) counts for more.
public enum Calibration {
    /// Readings under this are too coarse to learn from: providers round to whole percents.
    public static let minimumPercent = 2.0
    /// How many recent windows the estimate looks at, so it follows a provider changing its limits.
    public static let windows = 4
    static let sameWindow: TimeInterval = 5 * 60

    /// - Parameters:
    ///   - samples: one account's readings of one window length, in any order.
    ///   - historyStart: when the usage history begins; windows that began earlier are skipped,
    ///     because part of their spend is missing.
    ///   - spent: list price dollars the account spent between two moments.
    /// - Returns: dollars per percent, or nil while no window has enough use to tell.
    public static func dollarsPerPercent(samples: [QuotaSample], historyStart: Date, spent: (Date, Date) -> Double) -> Double? {
        // Readings of one window agree on its reset to within rounding, so readings whose resets
        // lie within a few minutes of each other belong to the same window.
        let usable = samples
            .filter { $0.window.usedPercent >= minimumPercent && $0.window.resetsAt != nil }
            .sorted { $0.window.resetsAt! < $1.window.resetsAt! }
        var groups: [[QuotaSample]] = []
        for sample in usable {
            if let last = groups.last?.last, sample.window.resetsAt!.timeIntervalSince(last.window.resetsAt!) < sameWindow {
                groups[groups.count - 1].append(sample)
            } else {
                groups.append([sample])
            }
        }
        let latestPerWindow = groups.compactMap { group -> (start: Date, sample: QuotaSample)? in
            let latest = group.max { $0.observedAt < $1.observedAt }!
            let start = latest.window.resetsAt!.addingTimeInterval(-Double(latest.window.length.seconds))
            return start >= historyStart && latest.observedAt > start ? (start, latest) : nil
        }
        let recent = latestPerWindow.sorted { $0.start > $1.start }.prefix(windows)
        let percent = recent.reduce(0) { $0 + $1.sample.window.usedPercent }
        guard percent > 0 else { return nil }
        let dollars = recent.reduce(0) { $0 + spent($1.start, $1.sample.observedAt) }
        return dollars > 0 ? dollars / percent : nil
    }
}
