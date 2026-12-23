import Foundation

extension StartExposure {
    /// Compare complete clock hours on a single monitored account. Multiple
    /// accounts can transfer work to each other. Unclassified activity makes
    /// the hour unknown rather than artificially quiet.
    static func monitored(_ frames: [DecisionEvidence], turns: [TurnActivity], calendar: Calendar,
                          ambiguousCharges: [Date] = []) -> [Self] {
        guard let last = frames.last, let since = frames.first?.time, let route = last.route,
              route.count == 1, let account = route.first,
              var hour = calendar.dateInterval(of: .hour, for: since)?.start else { return [] }
        if hour < since { hour += 3600 }
        let sorted = frames.sorted { $0.time < $1.time }
        let excluded = Set(ambiguousCharges.compactMap { calendar.dateInterval(of: .hour, for: $0)?.start })
        var result: [Self] = []
        var index = 0
        while hour + 3600 <= last.time {
            defer { hour += 3600 }
            while index + 1 < sorted.count && sorted[index + 1].time <= hour { index += 1 }
            let opening = sorted[index]
            guard !excluded.contains(hour), opening.time <= hour,
                  let finish = sorted[index...].firstIndex(where: { $0.time >= hour + 3600 }) else { continue }
            let interval = sorted[index...finish]
            guard interval.allSatisfy({ frame in
                frame.route == route && frame.creditSource == last.creditSource && frame.active != nil
                    && (frame.coveredSince ?? .distantFuture) <= hour
            }), zip(interval, interval.dropFirst()).allSatisfy({
                $1.time.timeIntervalSince($0.time) <= PredictionEvaluation.freshness
            }) else { continue }
            func reading(_ length: WindowLength) -> DecisionEvidence.Reading? {
                opening.readings.first {
                    $0.account == account && $0.seconds == length.seconds && $0.observedAt <= opening.time
                        && hour.timeIntervalSince($0.observedAt) <= PredictionEvaluation.freshness
                        && ($0.reset ?? .distantPast) > hour
                }
            }
            guard let short = reading(.fiveHours), let week = reading(.weekly),
                  short.observedAt == week.observedAt else { continue }
            let starts = turns.filter { $0.start >= hour && $0.start < hour + 3600 }
            guard starts.allSatisfy({ $0.origin != nil }) else { continue }
            result.append(Self(start: hour, knownAt: last.time, shortLeft: 100 - short.usedPercent,
                               weeklyLeft: 100 - week.usedPercent,
                               voluntaryStarts: starts.count { $0.origin == .voluntary }))
        }
        return result
    }
}
