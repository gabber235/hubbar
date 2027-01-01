import Foundation

/// Writes what sources report into the history, away from the main actor.
actor HistoryRecorder {
    /// How long machine samples are kept, and how much of them a machine shows.
    private static let machineRetention: TimeInterval = 7 * 86_400
    private static let machineShown: TimeInterval = 6 * 3600
    private static let pruneInterval: TimeInterval = 3600
    /// Samples wait in memory this long, because each write to the store costs the disk far more
    /// than a sample. When hubbar stops, those are lost; the machine's own history fills most in.
    private static let saveInterval: TimeInterval = 60

    private struct Machine {
        /// What it shows, in the order of time.
        var shown: [MachineSample]
        var unsaved: [MachineSample] = []
        var savedAt: Date?
    }

    private let store: HistoryStore
    private var machines: [String: Machine] = [:]
    private var prunedAt: Date?

    init(store: HistoryStore) {
        self.store = store
    }

    /// Stores the fresh quotas and machine samples of `snapshot`, and returns it with the machine's
    /// recent history. A failure to store is told in `historyProblem`; what the source said still
    /// counts.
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
            snapshot.machine?.history = try remember(machine, now: now)
            try save(machine.id, now: now)
        } catch {
            snapshot.historyProblem = "Could not update machine history: \(error)"
        }
        return snapshot
    }

    /// Adds what `machine` just told, and gives everything it shows.
    private func remember(_ machine: MachineState, now: Date) throws -> [MachineSample] {
        let start = now.addingTimeInterval(-Self.machineShown)
        var known = try machines[machine.id] ?? Machine(shown: store.machineSamples(machineID: machine.id, since: start))
        known.shown = Self.adding(machine.history, to: known.shown).filter { $0.observedAt >= start }
        known.unsaved += machine.history
        machines[machine.id] = known
        return known.shown
    }

    /// Writes down what waits, once it waited long enough. What could not be written waits on.
    private func save(_ id: String, now: Date) throws {
        if let known = machines[id], known.savedAt.map({ !(0 ..< Self.saveInterval).contains(now.timeIntervalSince($0)) }) ?? true {
            try store.recordMachineSamples(known.unsaved, machineID: id)
            machines[id]?.unsaved = []
            machines[id]?.savedAt = now
        }
        if prunedAt.map({ now.timeIntervalSince($0) >= Self.pruneInterval }) ?? true {
            try store.pruneMachineSamples(olderThan: now.addingTimeInterval(-Self.machineRetention))
            prunedAt = now
        }
    }

    /// Both in the order of time. Of two samples of one moment the new one counts.
    private static func adding(_ new: [MachineSample], to old: [MachineSample]) -> [MachineSample] {
        let new = new.sorted { $0.observedAt < $1.observedAt }
        guard let first = new.first, let last = old.last else { return new.isEmpty ? old : new }
        if last.observedAt < first.observedAt { return old + new }
        let again = Set(new.map(\.observedAt))
        return (old.filter { !again.contains($0.observedAt) } + new).sorted { $0.observedAt < $1.observedAt }
    }
}
