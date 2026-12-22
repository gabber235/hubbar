import Foundation

/// Writes what sources report into the history, away from the main actor.
actor HistoryRecorder {
    /// How long machine samples are kept, and how much of them a machine shows.
    private static let machineRetention: TimeInterval = 7 * 86_400
    private static let machineShown: TimeInterval = 6 * 3600
    private static let pruneInterval: TimeInterval = 3600

    private let store: HistoryStore
    private var prunedAt: Date?

    init(store: HistoryStore) {
        self.store = store
    }

    /// Stores the fresh quotas and machine samples of `snapshot`, and returns it with the machine's
    /// recent history from the store. A failure to store is told in `historyProblem`; what the
    /// source said still counts.
    func record(_ snapshot: SourceSnapshot) -> SourceSnapshot {
        var snapshot = snapshot
        let now = snapshot.observedAt
        do {
            let samples = snapshot.freshQuotas.flatMap { account in
                (snapshot.quotas[account] ?? []).map { QuotaSample(account: account, observedAt: now, window: $0) }
            }
            if !samples.isEmpty { try store.recordIfChanged(samples) }
        } catch {
            snapshot.historyProblem = "Could not store a quota reading: \(error)"
        }
        guard let machine = snapshot.machine else { return snapshot }
        do {
            try store.recordMachineSamples(machine.history, machineID: machine.id)
            if prunedAt.map({ now.timeIntervalSince($0) >= Self.pruneInterval }) ?? true {
                try store.pruneMachineSamples(olderThan: now.addingTimeInterval(-Self.machineRetention))
                prunedAt = now
            }
            snapshot.machine?.history = try store.machineSamples(machineID: machine.id, since: now.addingTimeInterval(-Self.machineShown))
        } catch {
            snapshot.historyProblem = "Could not update machine history: \(error)"
        }
        return snapshot
    }
}
