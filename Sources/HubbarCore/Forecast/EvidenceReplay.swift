import Foundation

extension EvidenceStore.Snapshot {
    /// Whole calls compete for accounts. Break timestamp ties consistently
    /// even when the journal was reconstructed from a different row order.
    static func orderedCalls(_ requests: [LocalRequest]) -> [LocalRequest] {
        Set(requests).sorted {
            if $0.event.timestamp != $1.event.timestamp { return $0.event.timestamp < $1.event.timestamp }
            return $0.event.id < $1.event.id
        }
    }

    /// Rebuild one hypothetical start from the frozen decision only. Missing
    /// observations never imply zero spend, no workers or an unlimited window.
    func simulateStart(previous: [DecisionEvidence] = []) -> StartDecision.Result {
        guard let since = facts.coveredSince, since >= retainedSince, since < facts.time,
              let active = facts.active else { return .missingCoverage }
        guard let route = facts.route, !route.isEmpty, let credits = facts.credits else { return .unavailableBalance }
        let frames = previous + [facts]
        let intervals = DecisionEvidence.intervals(frames, retainedSince: retainedSince)
        guard !intervals.isEmpty else { return .missingCoverage }
        let samples = frames.flatMap(\.readings).filter { $0.observedAt <= facts.time }.map { reading in
            QuotaSample(account: reading.account, observedAt: reading.observedAt, window: QuotaWindow(
                length: .seconds(reading.seconds), usedPercent: reading.usedPercent, resetsAt: reading.reset))
        }
        guard let budget = ShadowBudget(route: route, credits: credits, readings: samples,
                                        keeper: keeper, historyStart: since,
                                        freshness: facts.keeperObservedAt == nil ? 0 : PredictionEvaluation.freshness,
                                        coverage: intervals) else { return .unavailableBalance }

        let links = RequestAttribution(requests: requests, keeper: keeper)
        let calls = Dictionary(grouping: Self.orderedCalls(requests), by: \.turn)
        var workers: [TurnID: Date] = [:]
        var examples: [StartDecision.Example] = []
        let running = Set(active)
        var seen = Set<TurnID>()
        for turn in turns {
            guard seen.insert(turn.id).inserted else { return .invalidSnapshot }
            if running.contains(turn.id) {
                guard turn.start >= since, turn.start <= facts.time, turn.end == nil else { return .missingCoverage }
                workers[turn.id] = turn.start
                continue
            }
            guard turn.ending == .completed, let end = turn.end, end <= facts.time,
                  intervals.contains(where: { $0.contains(turn.start) && $0.contains(end) }),
                  let requests = calls[turn.id] else { continue }
            let path: [ShadowBudget.Call] = requests.compactMap { request in
                guard let charge = links.byRequest[request.event.id], let account = charge.account,
                      route.contains(account) else { return nil }
                return .init(time: request.event.timestamp, dollars: charge.dollars)
            }
            // Partial matches would teach the model that these turns were cheap.
            guard path.count == requests.count else { continue }
            // This derived example is assembled at the checkpoint. Visibility of
            // both source records was already bounded by arrival and sequence.
            examples.append(.init(id: turn.id, start: turn.start, end: end, arrived: facts.time, calls: path))
        }
        guard workers.count == running.count else { return .missingCoverage }
        return StartDecision(budget: budget, examples: examples).simulate(active: workers)
    }
}

extension DecisionEvidence {
    /// Each checkpoint attests only its own uninterrupted segment. Keep
    /// earlier segments separate, including after a night without observations.
    static func intervals(_ frames: [Self], retainedSince: Date) -> [ClosedRange<Date>] {
        var pieces: [ClosedRange<Date>] = []
        for frame in frames where frame.active != nil {
            guard let since = frame.coveredSince, since >= retainedSince, since < frame.time else { continue }
            if let prior = pieces.last, since <= prior.upperBound {
                pieces[pieces.count - 1] = min(since, prior.lowerBound)...max(frame.time, prior.upperBound)
            } else {
                pieces.append(since...frame.time)
            }
        }
        return pieces
    }
}

extension EvidenceStore.Snapshot {
    /// Re-evaluate historical ambiguity with the revisions available now.
    /// No earlier checkpoint or prediction is rewritten.
    var ambiguousChargeTimes: [Date] {
        let route = Set(facts.route ?? [])
        let links = RequestAttribution(requests: requests, keeper: keeper)
        let identified = Set(turns.filter { $0.origin != nil }.map(\.id))
        let explained = Set(requests.compactMap { request -> String? in
            guard let id = request.turn, identified.contains(id) else { return nil }
            return links.byRequest[request.event.id]?.id
        })
        return keeper.events.compactMap { event in
            guard let account = event.account, route.contains(account), !explained.contains(event.id),
                  event.dollars > 0 else { return nil }
            return event.timestamp
        }
    }
}
