import Foundation

/// The requests of a machine's agents, kept between reads: only what is new is asked for again.
struct MachineRequests {
    private static let every: TimeInterval = 60
    /// A machine tells them in parts. It has no more than this, so a wrong answer ends as well.
    private static let mostParts = 100

    private var kept: [Int: AgentRequest] = [:]
    private var log: String?
    private var last = 0
    private var asked: Date?
    /// Whether `kept` has something `known` has not.
    private var hasNews = true
    /// Nil as long as the machine can't tell, or still reads its logs for the first time.
    private(set) var known: [AgentRequest]?

    /// Asks when it is time. A machine that can't tell is no trouble: what its agents cost is then
    /// worked out from what the hub charged.
    mutating func read(from client: MachineClient, now: Date) async {
        guard asked.map({ now.timeIntervalSince($0) >= Self.every }) ?? true else { return }
        asked = now
        let since = now.addingTimeInterval(-MachineRuns.days * 86_400)
        for _ in 0 ..< Self.mostParts {
            guard let told = try? await client.requests(since: since, after: last) else { return }
            if log != told.log {
                // It started over, so its numbers mean something else now.
                let isFirst = log == nil
                (kept, log, last, known, hasNews) = ([:], told.log, 0, nil, true)
                if !isFirst { continue }
            }
            for (id, request) in told.requests { kept[id] = request }
            hasNews = hasNews || !told.requests.isEmpty
            last = told.last
            guard !told.more else { continue }
            guard told.isComplete else { return }
            if hasNews {
                kept = kept.filter { $0.value.charge.at >= since }
                known = kept.values.sorted { $0.charge.at < $1.charge.at }
                hasNews = false
            }
            return
        }
    }
}
