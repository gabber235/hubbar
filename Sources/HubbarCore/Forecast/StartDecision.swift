import Foundation

/// A replay at a decision boundary. Supply only the workers already active
/// immediately before the proposed start, never the proposed worker itself.
struct StartDecision: Sendable {
    typealias Call = ShadowBudget.Call

    /// A complete local turn, with the time this version became available.
    /// A correction replaces the whole turn, including deleted calls.
    struct Example: Sendable {
        let id: TurnID
        let start: Date
        let end: Date
        let arrived: Date
        let calls: [Call]
    }

    struct Choice: Sendable {
        let continuing: ShadowBudget.Outcome
        let starting: ShadowBudget.Outcome
        let ignoringWorkers: ShadowBudget.Outcome
    }

    enum Result: Sendable {
        case missingCoverage
        case unavailableBalance
        case insufficientHistory
        case unsupportedAge(TimeInterval)
        case invalidSnapshot
        case paths([Choice])
    }

    private let budget: ShadowBudget
    private let history: [Example]

    init(budget: ShadowBudget, examples: [Example]) {
        self.budget = budget
        var latest: [TurnID: Example] = [:]
        for example in examples where example.arrived <= budget.asOf {
            if let prior = latest[example.id], prior.arrived > example.arrived { continue }
            latest[example.id] = example
        }
        history = latest.values.filter { example in
            example.end <= example.arrived && example.start < example.end && !example.calls.isEmpty
                && example.calls.allSatisfy { $0.time >= example.start && $0.time <= example.end
                    && $0.dollars.isFinite && $0.dollars > 0 }
        }.sorted {
            if $0.end != $1.end { return $0.end < $1.end }
            if $0.id.session != $1.id.session { return $0.id.session < $1.id.session }
            return $0.id.turn < $1.id.turn
        }
    }

    /// Compare the same ongoing work with and without one new turn. Later
    /// voluntary work is an explicit scenario shared by the two alternatives.
    func simulate(active: [TurnID: Date], later: [Call] = []) -> Result {
        let now = budget.asOf
        guard active.values.allSatisfy({ $0 <= now }), later.allSatisfy({ $0.time > now }) else {
            return .invalidSnapshot
        }
        let eligible = history.filter { active[$0.id] == nil }
        guard eligible.count >= 30 else { return .insufficientHistory }
        let candidates = eligible.suffix(300)
        var workers: [[Example]] = []
        let ages = active.values.map { now.timeIntervalSince($0) }.sorted(by: >)
        for age in ages {
            let peers = eligible.filter { $0.end.timeIntervalSince($0.start) > age }.suffix(300)
            guard peers.count >= 30 else { return .unsupportedAge(age) }
            workers.append(Array(peers))
        }

        func shift(_ example: Example, age: TimeInterval?) -> [Call] {
            let cutoff = example.start.addingTimeInterval(age ?? 0)
            return example.calls.compactMap { call in
                if age != nil && call.time <= cutoff { return nil }
                return Call(time: now.addingTimeInterval(call.time.timeIntervalSince(cutoff)), dollars: call.dollars)
            }
        }

        var random = SplitMix64(seed: 41)
        var paths: [Choice] = []
        for _ in 0..<500 {
            var running: [Call] = []
            for (age, peers) in zip(ages, workers) {
                let peer = peers[Int.random(in: peers.indices, using: &random)]
                running += shift(peer, age: age)
            }
            let candidate = candidates[Int.random(in: candidates.indices, using: &random)]
            let proposed = shift(candidate, age: nil)
            guard let continuing = budget.play(running + later),
                  let starting = budget.play(running + proposed + later),
                  let ignoring = budget.play(proposed + later) else { return .invalidSnapshot }
            paths.append(Choice(continuing: continuing, starting: starting, ignoringWorkers: ignoring))
        }
        return .paths(paths)
    }
}

/// One fully monitored hour per observation, including hours with no starts.
/// Compare like clock hours and day types. This is descriptive only. Scarcity
/// can suppress observed starts and cannot establish unconstrained demand.
struct StartExposure: Sendable {
    let start: Date
    let knownAt: Date
    let shortLeft: Double
    let weeklyLeft: Double
    let voluntaryStarts: Int

    struct Rate: Equatable {
        var hours = 0
        var starts = 0
        var perHour: Double? { hours == 0 ? nil : Double(starts) / Double(hours) }
    }

    static func rates(_ observations: [StartExposure], before time: Date, calendar: Calendar,
                      limit: WindowLength) -> (low: Rate, other: Rate)? {
        guard limit == .fiveHours || limit == .weekly else { return nil }
        var unique: [Date: StartExposure] = [:]
        for hour in observations where hour.knownAt <= time && hour.start.addingTimeInterval(3600) <= hour.knownAt {
            if let prior = unique[hour.start], prior.knownAt > hour.knownAt { continue }
            unique[hour.start] = hour
        }
        var rates = [Rate(), Rate()]
        for hour in unique.values where calendar.component(.hour, from: hour.start) == calendar.component(.hour, from: time)
            && calendar.isDateInWeekend(hour.start) == calendar.isDateInWeekend(time) {
            guard hour.voluntaryStarts >= 0, (0...100).contains(hour.shortLeft), (0...100).contains(hour.weeklyLeft) else { continue }
            let left = limit == .fiveHours ? hour.shortLeft : hour.weeklyLeft
            let bucket = left <= 20 ? 0 : 1
            rates[bucket].hours += 1
            rates[bucket].starts += hour.voluntaryStarts
        }
        return (rates[0], rates[1])
    }
}

/// Score only a choice actually taken with independent interruption evidence.
/// Simulated outcomes for the alternative never become ground truth.
struct DecisionReplay {
    struct Trial {
        let prediction: StartDecision.Result
        /// Nil for an unobserved alternative, missing telemetry or unconfirmed handback.
        let observedInterruption: Bool?
    }

    struct Errors {
        var falseReassurance = 0
        var needlessWarning = 0
        var squaredError = 0.0

        mutating func record(probability: Double, interrupted: Bool) {
            if probability < 0.5 && interrupted { falseReassurance += 1 }
            if probability >= 0.5 && !interrupted { needlessWarning += 1 }
            let error = probability - (interrupted ? 1 : 0)
            squaredError += error * error
        }
    }

    let total: Int
    var missingOutcome = 0
    var abstained = 0
    var unsupportedAge = 0
    var scored = 0
    var starting = Errors()
    var ignoringWorkers = Errors()
    var alwaysSafe = Errors()

    init(_ trials: [Trial]) {
        total = trials.count
        for trial in trials {
            if trial.observedInterruption == nil { missingOutcome += 1 }
            if case .unsupportedAge = trial.prediction { unsupportedAge += 1 }
            guard case let .paths(paths) = trial.prediction, !paths.isEmpty else {
                abstained += 1
                continue
            }
            guard let actual = trial.observedInterruption else { continue }
            scored += 1
            let count = Double(paths.count)
            starting.record(probability: Double(paths.count { $0.starting.interrupted != nil }) / count, interrupted: actual)
            ignoringWorkers.record(probability: Double(paths.count { $0.ignoringWorkers.interrupted != nil }) / count, interrupted: actual)
            alwaysSafe.record(probability: 0, interrupted: actual)
        }
    }
}
