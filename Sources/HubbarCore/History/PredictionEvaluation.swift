import Foundation

/// A shadow checkpoint after a successful Keeper sync. This never changes the
/// displayed forecast or sends work to a provider. One monitored Codex route
/// at a time: an active local turn does not identify a destination budget.
actor PredictionEvaluation {
    static let freshness = SyncStatus.interval + SyncStatus.firstRetry

    struct Frame: Sendable {
        let route: [AccountID]
        let creditSource: String?
        let creditObservedAt: Date?
        let credits: Double?
        let readings: [DecisionEvidence.Reading]

        init?(pools: [Pool], accounts: [Account], quotas: [AccountID: [QuotaWindow]],
              observed: [AccountID: Date], balances: [CreditSnapshot]) {
            let codex = Set(accounts.filter { $0.provider == .codex }.map(\.id))
            let roots = pools.filter { $0.leadsItsBudget && !codex.isDisjoint(with: $0.accounts) }
            guard roots.count == 1, var step = roots.first else { return nil }
            var visited = Set<String>()
            var ids: [AccountID] = []
            while true {
                guard visited.insert(step.id).inserted, codex.isSuperset(of: step.accounts) else { return nil }
                ids += step.accounts
                guard let next = step.overflow else { break }
                guard let pool = pools.first(where: { $0.id == next }) else { return nil }
                step = pool
            }
            guard Set(ids).count == ids.count else { return nil }
            route = ids
            creditSource = step.credits
            let balance = balances.first { $0.sourceID == step.credits }
            credits = step.credits == nil ? 0 : balance?.remainingDollars
            creditObservedAt = balance?.observedAt
            readings = ids.flatMap { account -> [DecisionEvidence.Reading] in
                guard let at = observed[account] else { return [] }
                return (quotas[account] ?? []).filter { $0.scope == .everything }.map {
                    .init(account: account, seconds: $0.length.seconds, observedAt: at,
                          usedPercent: $0.usedPercent, reset: $0.resetsAt)
                }
            }
        }
    }

    struct Report: Sendable {
        let decision: UUID
        let simulated: StartDecision.Result
        let exposure: [StartExposure]
        let shortStarts: (low: StartExposure.Rate, other: StartExposure.Rate)?
        let weeklyStarts: (low: StartExposure.Rate, other: StartExposure.Rate)?
    }

    private let file: URL
    private let logs: URL
    private let clock: AppClock
    private var database: EvidenceStore?

    init(file: URL, logs: URL, clock: AppClock) {
        self.file = file
        self.logs = logs
        self.clock = clock
    }

    private func open() throws -> EvidenceStore {
        if let database { return database }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let store = try EvidenceStore(file: file)
        database = store
        return store
    }

    /// Missing frames and failed syncs explicitly break continuity. A short
    /// restart may bridge only if the same route is observed within one poll.
    func observe(_ frame: Frame?, batch: [UsageEvent]?, arrived: Date) throws -> Report? {
        let store = try open()
        let previous = try store.decisions()
        let last = previous.last
        guard last.map({ $0.time <= arrived }) ?? true else { throw EvidenceStore.Failure.outOfOrder }
        guard let frame, let batch else {
            try store.capture(DecisionEvidence(id: UUID(), time: arrived))
            return nil
        }
        let same = last?.route == frame.route && last?.creditSource == frame.creditSource
        let contiguous = same && last?.coveredSince != nil && last?.keeperObservedAt.map { arrived.timeIntervalSince($0) <= Self.freshness } == true
        let since = contiguous ? max(last?.coveredSince ?? arrived, arrived.addingTimeInterval(-27 * 86400)) : arrived
        // Include corrections that moved a charge off the monitored account.
        // Keeping only rows still on the route would leave the old charge behind.
        let events = batch.filter { $0.timestamp >= arrived - EvidenceStore.retention && $0.provider == .codex }
        try store.recordKeeper(events, arrived: arrived)
        do {
            // The scan watermark survives gaps even though coverage does not.
            // A worker can finish after the last poll but before the Mac sleeps.
            let watermark = previous.last(where: { $0.keeperObservedAt != nil })?.keeperObservedAt ?? arrived
            try store.scanCodex(in: logs, since: max(watermark, arrived - EvidenceStore.retention), clock: clock)
        } catch {
            try store.capture(DecisionEvidence(id: UUID(), time: clock.now()))
            throw error
        }
        let now = clock.now()
        let fresh = now >= arrived && now.timeIntervalSince(arrived) <= Self.freshness
        var facts = DecisionEvidence(id: UUID(), time: now)
        facts.keeperObservedAt = arrived
        facts.route = frame.route
        facts.creditSource = frame.creditSource
        facts.creditObservedAt = frame.creditObservedAt
        if frame.creditSource == nil || frame.creditObservedAt.map({ (0...Self.freshness).contains(now.timeIntervalSince($0)) }) == true {
            facts.credits = frame.credits
        }
        facts.readings = frame.readings
        if fresh {
            facts.coveredSince = contiguous ? since : now
            facts.active = try store.activeTurns()
        }
        try store.capture(facts)
        guard let frozen = try store.snapshot(facts.id) else { return nil }
        let recent = previous.filter { $0.time >= frozen.retainedSince && $0.route == frame.route && $0.creditSource == frame.creditSource }
        let prediction = frozen.simulateStart(previous: recent)
        let exposure = StartExposure.monitored(recent + [facts], turns: frozen.turns, calendar: .current,
                                               ambiguousCharges: frozen.ambiguousChargeTimes)
        return Report(decision: facts.id, simulated: prediction, exposure: exposure,
                      shortStarts: StartExposure.rates(exposure, before: now, calendar: .current, limit: .fiveHours),
                      weeklyStarts: StartExposure.rates(exposure, before: now, calendar: .current, limit: .weekly))
    }
}
