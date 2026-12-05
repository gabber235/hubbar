import Foundation

/// Derives hourly quota consumption directly from stored `QuotaSample` readings.
///
/// Providers that do not expose a request-level log API (such as the Antigravity CLI, or a hub
/// without Usage Keeper) still report high-precision quota readings over time. By storing those
/// readings locally and measuring consecutive rises, Hubbar builds an hourly demand series in
/// percent-of-window units that feeds directly into `TypicalDays`, `PoolSimulation`, and `PoolStats`.
public enum QuotaBookkeeper {
    /// Default interval at which unchanged readings are still recorded as a heartbeat, so Hubbar
    /// can tell "observed idle" apart from "machine was asleep".
    public static let defaultHeartbeat: TimeInterval = 15 * 60
    /// Minimum floating-point change in `usedPercent` treated as real consumption.
    public static let epsilon = 1e-6

    /// Whether `sample` should be persisted given the most recent stored reading for the same
    /// account and window length.
    public static func shouldRecord(
        _ sample: QuotaSample,
        after previous: QuotaSample?,
        heartbeatInterval: TimeInterval = defaultHeartbeat
    ) -> Bool {
        guard let previous else { return true }
        if abs(sample.window.usedPercent - previous.window.usedPercent) > epsilon { return true }
        if resetsDiffer(sample.window.resetsAt, previous.window.resetsAt) { return true }
        return sample.observedAt.timeIntervalSince(previous.observedAt) >= heartbeatInterval
    }

    /// Hourly percent-of-window consumption derived from `samples` for `windowLength`, clipped to
    /// `[start, end)`. Values are keyed by the start of each clock hour.
    public static func hourlyPercentDeltas(
        samples: [QuotaSample],
        windowLength: WindowLength,
        from start: Date,
        to end: Date,
        calendar: Calendar
    ) -> [Date: Double] {
        guard start < end else { return [:] }
        let ordered = samples
            .filter { $0.window.length == windowLength }
            .sorted { $0.observedAt < $1.observedAt }
        guard ordered.count >= 2 else { return [:] }

        var hourly: [Date: Double] = [:]
        for index in 1 ..< ordered.count {
            let prev = ordered[index - 1]
            let curr = ordered[index]
            guard curr.observedAt > prev.observedAt else { continue }

            let span = consumptionSpan(from: prev, to: curr, windowLength: windowLength)
            guard span.percent > epsilon else { continue }
            distribute(
                amount: span.percent,
                from: span.start,
                to: span.end,
                clipFrom: start,
                clipTo: end,
                calendar: calendar,
                into: &hourly
            )
        }
        return hourly
    }

    /// Total percent-of-window consumption observed within `[start, end)`.
    public static func percentConsumed(
        samples: [QuotaSample],
        windowLength: WindowLength,
        from start: Date,
        to end: Date
    ) -> Double {
        guard start < end else { return 0 }
        let ordered = samples
            .filter { $0.window.length == windowLength }
            .sorted { $0.observedAt < $1.observedAt }
        guard ordered.count >= 2 else { return 0 }

        var total = 0.0
        for index in 1 ..< ordered.count {
            let prev = ordered[index - 1]
            let curr = ordered[index]
            guard curr.observedAt > prev.observedAt else { continue }
            let span = consumptionSpan(from: prev, to: curr, windowLength: windowLength)
            guard span.percent > epsilon else { continue }
            let duration = span.end.timeIntervalSince(span.start)
            if duration <= 0 {
                if span.end >= start && span.end < end { total += span.percent }
            } else {
                let overlap = max(0, min(span.end, end).timeIntervalSince(max(span.start, start)))
                total += span.percent * (overlap / duration)
            }
        }
        return total
    }

    private struct Span {
        let start: Date
        let end: Date
        let percent: Double
    }

    /// Determines how much quota was consumed between two consecutive readings and over what span.
    private static func consumptionSpan(from prev: QuotaSample, to curr: QuotaSample, windowLength: WindowLength) -> Span {
        let prevReset = prev.window.resetsAt
        let currReset = curr.window.resetsAt

        // Window just started from idle (previous reading had no reset time and 0% used).
        if prevReset == nil, let currReset, prev.window.usedPercent <= epsilon {
            let windowStart = currReset.addingTimeInterval(-Double(windowLength.seconds))
            let effectiveStart = min(curr.observedAt, max(prev.observedAt, windowStart))
            return Span(start: effectiveStart, end: curr.observedAt, percent: max(0, curr.window.usedPercent))
        }

        // Same window is decided solely by whether the reset timestamp moved. Small downward
        // rounding jitter inside the same window contributes 0 instead of a phantom reset.
        let sameWindow = !resetsDiffer(prevReset, currReset)
        if sameWindow {
            return Span(
                start: prev.observedAt,
                end: curr.observedAt,
                percent: max(0, curr.window.usedPercent - prev.window.usedPercent)
            )
        }

        // Window reset between prev and curr: count what was spent in the new window since its start.
        if curr.window.usedPercent > epsilon {
            let windowStart = currReset.map { $0.addingTimeInterval(-Double(windowLength.seconds)) } ?? prev.observedAt
            let effectiveStart = min(curr.observedAt, max(prev.observedAt, windowStart))
            return Span(start: effectiveStart, end: curr.observedAt, percent: curr.window.usedPercent)
        }
        return Span(start: prev.observedAt, end: curr.observedAt, percent: 0)
    }

    /// Splits `amount` proportionally across every clock hour overlapped by `[start, end]`, keeping
    /// only the portion inside `[clipFrom, clipTo)`.
    private static func distribute(
        amount: Double,
        from start: Date,
        to end: Date,
        clipFrom: Date,
        clipTo: Date,
        calendar: Calendar,
        into hourly: inout [Date: Double]
    ) {
        let duration = end.timeIntervalSince(start)
        guard duration > 0 else {
            if end >= clipFrom && end < clipTo, let hour = calendar.dateInterval(of: .hour, for: end)?.start {
                hourly[hour, default: 0] += amount
            }
            return
        }
        let clampedStart = max(start, clipFrom)
        let clampedEnd = min(end, clipTo)
        guard clampedEnd > clampedStart, var slot = calendar.dateInterval(of: .hour, for: clampedStart)?.start else { return }

        while slot < clampedEnd {
            let next = slot.addingTimeInterval(3600)
            let overlap = min(next, clampedEnd).timeIntervalSince(max(slot, clampedStart))
            if overlap > 0 {
                hourly[slot, default: 0] += amount * (overlap / duration)
            }
            slot = next
        }
    }

    private static func resetsDiffer(_ lhs: Date?, _ rhs: Date?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): false
        case let (a?, b?): abs(a.timeIntervalSince(b)) >= Calibration.sameWindow
        default: true
        }
    }
}
