import Foundation

/// The runs of a machine's agents, kept between reads: only what changed is asked for again.
struct MachineRuns {
    /// How far back runs are kept, as far as `work` looks.
    static let days = 21.0
    private static let every: TimeInterval = 60
    /// Asked for again a little further back, since the other clock can run behind.
    private static let overlap: TimeInterval = 300
    /// What ran when a machine was last heard says nothing about now after this long.
    private static let stale: TimeInterval = 600

    private var kept: [String: WorkRun] = [:]
    private var waits: [WaitingThread] = []
    private var asked: Date?
    private var heard: Date?

    /// Asks when it is time. A machine that can't tell is no trouble: the rest of it still reads.
    mutating func read(from client: MachineClient, now: Date) async {
        guard asked.map({ now.timeIntervalSince($0) >= Self.every }) ?? true else { return }
        asked = now
        let since = now.addingTimeInterval(-Self.days * 86_400)
        guard let told = try? await client.runs(since: since, changed: heard?.addingTimeInterval(-Self.overlap)) else { return }
        // What still ran is always told again, so what is not told any more was cut off.
        kept = kept.filter { $0.value.end != nil && $0.value.start >= since }
        for run in told.runs { kept[run.id] = run }
        waits = told.waiting
        heard = now
    }

    func waiting(at now: Date) -> [WaitingThread] { isFresh(at: now) ? waits : [] }

    private func isFresh(at now: Date) -> Bool { heard.map { now.timeIntervalSince($0) < Self.stale } ?? false }

    func known(at now: Date) -> [WorkRun] {
        let isFresh = isFresh(at: now)
        return kept.values.filter { isFresh || $0.end != nil }
    }
}
