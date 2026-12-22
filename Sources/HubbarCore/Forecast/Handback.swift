import Foundation

/// A passive estimate in list price dollars. The cutoff is inclusive for
/// observed usage. Nothing started after it belongs to the running workload.
struct Handback: Sendable {
    private struct Run: Sendable {
        let turn: TurnActivity
        let calls: [UsageEvent]

        func remaining(at time: Date) -> Double {
            calls.lazy.filter { $0.timestamp > time }.reduce(0) { $0 + $1.dollars }
        }

        func active(at time: Date) -> Bool {
            turn.start <= time && (turn.end.map { time < $0 } ?? true)
        }
    }

    struct Estimate: Sendable {
        let workers: Int
        let median: Double
        let upper80: Double
        let unconditional: Double
        let recentMinute: Double
    }

    private let runs: [Run]

    init(activity: [LocalActivity]) {
        self.init(turns: activity.flatMap { $0.turns.values }, requests: activity.flatMap { $0.requests.values })
    }

    init(turns: [TurnActivity], requests: [LocalRequest]) {
        let calls = Dictionary(grouping: Set(requests), by: \.turn)
        let distinct = Dictionary(turns.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        runs = distinct.values.map { turn in
            let events = (calls[turn.id] ?? []).map(\.event).filter {
                $0.timestamp >= turn.start && $0.timestamp <= (turn.end ?? .distantFuture)
            }.sorted { $0.timestamp < $1.timestamp }
            return Run(turn: turn, calls: events)
        }.sorted {
            if $0.turn.start != $1.turn.start { return $0.turn.start < $1.turn.start }
            if $0.turn.id.session != $1.turn.id.session { return $0.turn.id.session < $1.turn.id.session }
            return $0.turn.id.turn < $1.turn.id.turn
        }
    }

    /// Use the local call stream to determine
    /// what was known at the checkpoint. A late Keeper sync cannot leak ahead.
    func estimate(at time: Date) -> Estimate? {
        let running = runs.filter { $0.active(at: time) }
        guard !running.isEmpty else { return nil }
        return estimate(for: running, at: time)
    }

    private func estimate(for running: [Run], at time: Date) -> Estimate? {
        let history = runs.filter {
            $0.turn.ending == .completed && ($0.turn.end ?? .distantFuture) <= time && !$0.calls.isEmpty
        }
        let typical = history.suffix(300).map { $0.calls.reduce(0) { $0 + $1.dollars } }.sorted()
        var random = SplitMix64(seed: 41)
        var totals = Array(repeating: 0.0, count: 500)
        var recent = 0.0
        for worker in running {
            let age = time.timeIntervalSince(worker.turn.start)
            let peers = history.filter { run in
                run.active(at: run.turn.start.addingTimeInterval(age))
            }.suffix(300)
            // Abstain for the entire group instead of silently omitting a long runner.
            guard peers.count >= 30 else { return nil }
            let residuals = peers.map { $0.remaining(at: $0.turn.start.addingTimeInterval(age)) }
            for i in totals.indices {
                totals[i] += residuals[Int.random(in: residuals.indices, using: &random)]
            }
            for call in worker.calls where call.timestamp <= time && time.timeIntervalSince(call.timestamp) < 60 {
                recent += call.dollars
            }
        }
        totals.sort()
        return Estimate(workers: running.count, median: totals[249], upper80: totals[399],
                        unconditional: typical[(typical.count - 1) / 2] * Double(running.count), recentMinute: recent)
    }

    struct Score: Sendable {
        let time: Date
        let estimate: Estimate?
        let actual: Double?
    }

    /// Compare all baselines on the same checkpoints. Keep the denominator
    /// visible because abstaining on long runs can make error look smaller.
    struct Metrics: Sendable {
        let checkpoints: Int
        let unknownOutcome: Int
        let scored: Int
        let medianForecastMAE: Double?
        let unconditionalMAE: Double?
        let recentMinuteMAE: Double?
        let zeroMAE: Double?
        let coverage80: Double?

        init(_ scores: [Score]) {
            checkpoints = scores.count
            unknownOutcome = scores.filter { $0.actual == nil }.count
            let rows = scores.compactMap { score -> (Estimate, Double)? in
                guard let estimate = score.estimate, let actual = score.actual else { return nil }
                return (estimate, actual)
            }
            scored = rows.count
            func mean(_ measure: (Estimate, Double) -> Double) -> Double? {
                guard !rows.isEmpty else { return nil }
                return rows.reduce(0) { $0 + measure($1.0, $1.1) } / Double(rows.count)
            }
            medianForecastMAE = mean { abs($0.median - $1) }
            unconditionalMAE = mean { abs($0.unconditional - $1) }
            recentMinuteMAE = mean { abs($0.recentMinute - $1) }
            zeroMAE = mean { _, actual in actual }
            coverage80 = mean { $0.upper80 >= $1 ? 1 : 0 }
        }
    }

    /// Score exactly the workers in flight. Unknown endings remain unscored.
    /// A cancellation has a real observed cost, but does not train a normal handback.
    func replay(at checkpoints: [Date]) -> [Score] {
        checkpoints.compactMap { time in
            let running = runs.filter { $0.active(at: time) }
            guard !running.isEmpty else { return nil }
            let known = running.allSatisfy { $0.turn.ending == .completed || $0.turn.ending == .cancelled }
            let actual = known ? running.reduce(0) { $0 + $1.remaining(at: time) } : nil
            return Score(time: time, estimate: estimate(for: running, at: time), actual: actual)
        }
    }
}
