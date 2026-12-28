import Foundation

/// What each piece of work cost, and what the runs still going will probably use.
///
/// The hub knows what every request was charged but not what it was for. So a charge goes to the
/// runs of that provider that were going at that moment, by how fast each reported to use tokens. A
/// charge while nothing ran here came from elsewhere, such as another machine, and is told apart.
public struct WorkLedger: Sendable {
    /// Fewer past runs than this that lasted as long say nothing.
    static let fewestPeers = 30
    static let mostPeers = 200
    static let futures = 400
    /// A request is written down with the moment it began or ended, a little outside its run.
    static let before: TimeInterval = 5
    static let after: TimeInterval = 20

    /// A run's part of a charge, `at` seconds after it began.
    private struct Part { let at: TimeInterval, dollars: Double }

    /// What is still to come: half the time at most `expected`, and 4 times out of 5 at most `careful`.
    public struct Remaining: Hashable, Sendable {
        public var expected: Double
        public var careful: Double
    }

    public struct Running: Hashable, Sendable {
        public var run: WorkRun
        public var spent: Double
        /// Nil when too few past runs went on for this long.
        public var remaining: Remaining?
    }

    /// Everything done for one thread, with its helpers.
    public struct Piece: Hashable, Sendable {
        public var id: String
        public var title: String
        public var project: String?
        /// Where it was last worked on, as `WorkRun.machine`.
        public var machine: String?
        public var start: Date
        public var last: Date
        public var isRunning: Bool
        public var runs: Int
        public var helpers: Int
        /// How long agents worked on it, added up.
        public var worked: TimeInterval
        public var dollars: [Provider: Double]
    }

    public let running: [Running]
    /// The runs of a provider together, without those nobody can say anything about.
    public let together: [Provider: Remaining]
    /// The last one worked on first.
    public let pieces: [Piece]
    /// The share of a provider's charges from 0 to 1 that came while nothing ran here.
    public let elsewhere: [Provider: Double]

    public init(runs: [WorkRun], charges all: [Charge], now: Date) {
        let runs = runs.filter { $0.start <= now && ($0.end ?? now) >= $0.start }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        let (parts, missed, total) = Self.share(all.filter { $0.at <= now }.sorted { $0.at < $1.at }, over: runs, now: now)
        elsewhere = total.filter { $0.value > 0 }.reduce(into: [:]) { $0[$1.key] = (missed[$1.key] ?? 0) / $1.value }

        let done = runs.indices.filter { runs[$0].isComplete && runs[$0].end != nil && !parts[$0].isEmpty }.sorted { runs[$0].end! < runs[$1].end! }
        var random = SplitMix64(seed: 41), sums: [Provider: [Double]] = [:]
        running = runs.indices.filter { runs[$0].end == nil }.map { index in
            let run = runs[index], age = now.timeIntervalSince(run.start)
            let spent = parts[index].reduce(0) { $0 + $1.dollars }
            // What runs that lasted at least this long still used from here on.
            let rest = done.filter { runs[$0].provider == run.provider && runs[$0].end!.timeIntervalSince(runs[$0].start) > age }.suffix(Self.mostPeers)
                .map { parts[$0].reduce(0) { $1.at > age ? $0 + $1.dollars : $0 } }
            guard rest.count >= Self.fewestPeers else { return Running(run: run, spent: spent) }
            var sum = sums[run.provider] ?? Array(repeating: 0, count: Self.futures)
            for future in sum.indices { sum[future] += rest[Int.random(in: rest.indices, using: &random)] }
            sums[run.provider] = sum
            return Running(run: run, spent: spent, remaining: Self.remaining(rest))
        }
        together = sums.mapValues(Self.remaining)
        pieces = Dictionary(grouping: runs.indices, by: { runs[$0].piece }).map { id, members in
            var dollars: [Provider: Double] = [:]
            for index in members { dollars[runs[index].provider, default: 0] += parts[index].reduce(0) { $0 + $1.dollars } }
            let newest = runs[members.last!]
            return Piece(
                id: id, title: newest.title, project: newest.project, machine: newest.machine, start: runs[members[0]].start, last: members.map { runs[$0].end ?? now }.max()!,
                isRunning: members.contains { runs[$0].end == nil }, runs: members.count, helpers: Set(members.map { runs[$0].thread }).subtracting([id]).count,
                worked: members.reduce(0) { $0 + (runs[$1].end ?? now).timeIntervalSince(runs[$1].start) }, dollars: dollars
            )
        }.sorted { ($0.last, $0.id) > ($1.last, $1.id) }
    }

    private static func remaining(_ amounts: [Double]) -> Remaining {
        let amounts = amounts.sorted()
        return Remaining(expected: amounts[(amounts.count - 1) / 2], careful: amounts[(amounts.count * 4 - 1) / 5])
    }

    /// Both lists in the order of time.
    private static func share(_ charges: [Charge], over runs: [WorkRun], now: Date) -> (parts: [[Part]], missed: [Provider: Double], total: [Provider: Double]) {
        // How fast a run uses tokens. One that reported nothing yet goes at the usual speed.
        func speed(_ run: WorkRun) -> Double? { run.end.flatMap { end in run.reported.map { $0 / max(20, end.timeIntervalSince(run.start)) } } }
        let usual = Dictionary(grouping: runs, by: \.provider).mapValues { runs in
            let known = runs.compactMap(speed).sorted()
            return known.isEmpty ? 1 : known[known.count / 2]
        }
        // Never quite nothing, so a charge always has somewhere to go.
        let speeds = runs.map { (speed($0) ?? usual[$0.provider] ?? 1) + 1e-9 }

        var parts = [[Part]](repeating: [], count: runs.count), missed: [Provider: Double] = [:], total: [Provider: Double] = [:]
        var next = 0, going: [Int] = []
        for charge in charges {
            while next < runs.count, runs[next].start.addingTimeInterval(-before) <= charge.at {
                going.append(next)
                next += 1
            }
            going.removeAll { (runs[$0].end ?? now).addingTimeInterval(after) < charge.at }
            let provider = charge.provider
            total[provider, default: 0] += charge.dollars
            let mine = going.filter { runs[$0].provider == provider }, all = mine.reduce(0) { $0 + speeds[$1] }
            if mine.isEmpty { missed[provider, default: 0] += charge.dollars }
            for index in mine { parts[index].append(Part(at: charge.at.timeIntervalSince(runs[index].start), dollars: charge.dollars * speeds[index] / all)) }
        }
        return (parts, missed, total)
    }
}
