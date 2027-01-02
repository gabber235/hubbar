import Foundation

/// What each piece of work cost, when, and what for.
///
/// Where an agent's own log tells each request, a request belongs to the thread it was made in and
/// nothing is guessed. The hub charged the same request without knowing what it was for, so it is
/// counted once: as the log has it.
///
/// What is left comes from elsewhere, or from a machine that can't tell. Such a charge goes to the
/// runs of that provider that were going there at that moment, by how fast each reported to use
/// tokens. While nothing ran it is told apart.
public struct WorkLedger: Sendable {
    /// A request is written down with the moment it began or ended, a little outside its run.
    static let before: TimeInterval = 5
    static let after: TimeInterval = 20
    /// The hub and the log can write the same request down this far apart.
    static let sameWithin: TimeInterval = 600

    /// How long the steps of `Piece.steps` are, and how many there are.
    public static let step: TimeInterval = 180
    public static let steps = 30
    private static let week: TimeInterval = 7 * 86_400

    public struct Running: Hashable, Sendable {
        public var run: WorkRun
        public var spent: Double
    }

    /// What a piece took of one provider in a few minutes.
    public struct Step: Hashable, Sendable {
        public var start: Date
        /// What its own thread took, and what its helpers did.
        public var own = 0.0
        public var helpers = 0.0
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
        /// The same for the past 7 days alone.
        public var week: [Provider: Double]
        /// Only the steps in which it took something, in the order of time.
        public var steps: [Provider: [Step]]
        /// When it was worked on during those steps, without what overlaps.
        public var times: [ClosedRange<Date>]
    }

    /// What a provider's agents took together.
    public struct Together: Hashable, Sendable {
        /// Dollars an hour, over the last 15 minutes.
        public var pace = 0.0
        /// What the coming hour will probably take.
        public var nextHour = 0.0
        public var week = Cost()
        /// The share of `week` from 0 to 1 that had to be divided over what ran.
        public var divided = 0.0
        /// The share of everything from 0 to 1 that no thread here took.
        public var elsewhere = 0.0

        public init() {}
    }

    public let running: [Running]
    public let together: [Provider: Together]
    /// The last one worked on first.
    public let pieces: [Piece]

    /// What was taken, by whom as far as that is known.
    private struct Taken {
        let at: Date, provider: Provider, cost: Cost
        var thread: String?
        var run: Int?
        var isHelper = false, isDivided = false
    }

    /// `requests` are those of each machine that can tell them, by its name in `WorkRun.machine`.
    public init(runs: [WorkRun], charges: [Charge], requests: [String: [AgentRequest]] = [:], now: Date) {
        let runs = runs.filter { $0.start <= now && ($0.end ?? now) >= $0.start }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        var prices = Prices()
        var taken = requests.values.joined().filter { $0.charge.at <= now }.map { one in
            let (provider, cost) = prices.cost(of: one.charge)
            return Taken(at: one.charge.at, provider: provider, cost: cost, thread: one.thread, isHelper: one.isHelper)
        }
        let rest = Self.without(requests, charges.filter { $0.at <= now }).sorted { $0.at < $1.at }.map { ($0.at, prices.cost(of: $0)) }
        taken += Self.divided(rest.map { ($0, $1.0, $1.1) }, over: runs.indices.filter { runs[$0].machine.map { requests[$0] == nil } ?? true }, of: runs, now: now)

        let piece = Dictionary(runs.map { ($0.thread, $0.piece) }, uniquingKeysWith: { first, _ in first })
        var sums: [String: Sums] = [:], together: [Provider: Together] = [:], recent: [Provider: [Double]] = [:], all: [Provider: (taken: Double, missed: Double, divided: Double)] = [:]
        var byRun = [Double](repeating: 0, count: runs.count)
        let going = Dictionary(runs.indices.filter { runs[$0].end == nil }.map { (runs[$0].thread, $0) }, uniquingKeysWith: { $1 })
        let firstStep = now.addingTimeInterval(-Self.step * Double(Self.steps))
        for one in taken {
            let dollars = one.cost.total, age = now.timeIntervalSince(one.at), isInWeek = age < Self.week, provider = one.provider
            let thread = one.run.map { runs[$0].thread } ?? one.thread, owner = thread.flatMap { piece[$0] }
            all[provider, default: (0, 0, 0)].taken += dollars
            if owner == nil { all[provider]!.missed += dollars }
            if isInWeek {
                together[provider, default: Together()].week += one.cost
                if one.isDivided { all[provider]!.divided += dollars }
            }
            for (index, length) in Self.looksBack.enumerated() where age < length { recent[provider, default: [0, 0, 0]][index] += dollars }
            guard let owner, let thread else { continue }
            if let run = one.run ?? going[thread], one.at >= runs[run].start.addingTimeInterval(-Self.before) { byRun[run] += dollars }
            sums[owner, default: Sums()].add(dollars, provider, isInWeek: isInWeek, step: one.at > firstStep ? min(Self.steps - 1, Int(one.at.timeIntervalSince(firstStep) / Self.step)) : nil, isHelper: one.isHelper || thread != owner)
        }
        self.together = all.reduce(into: [:]) { result, entry in
            var one = together[entry.key] ?? Together()
            let past = recent[entry.key] ?? [0, 0, 0]
            let paces = zip(past, Self.looksBack).map { $0 / $1 * 3600 }
            one.pace = paces[0]
            one.nextHour = zip(paces, Self.weights).reduce(0) { $0 + $1.0 * $1.1 }
            one.divided = one.week.total > 0 ? entry.value.divided / one.week.total : 0
            one.elsewhere = entry.value.taken > 0 ? entry.value.missed / entry.value.taken : 0
            result[entry.key] = one
        }
        running = runs.indices.filter { runs[$0].end == nil }.map { Running(run: runs[$0], spent: byRun[$0]) }
        pieces = Dictionary(grouping: runs.indices, by: { runs[$0].piece }).map { id, members in
            let newest = runs[members.last!], sum = sums[id] ?? Sums()
            return Piece(
                id: id, title: newest.title, project: newest.project, machine: newest.machine, start: runs[members[0]].start, last: members.map { runs[$0].end ?? now }.max()!,
                isRunning: members.contains { runs[$0].end == nil }, runs: members.count, helpers: Set(members.map { runs[$0].thread }).subtracting([id]).count,
                worked: members.reduce(0) { $0 + (runs[$1].end ?? now).timeIntervalSince(runs[$1].start) }, dollars: sum.dollars, week: sum.week,
                steps: sum.steps.mapValues { steps in steps.sorted { $0.key < $1.key }.map { Step(start: firstStep.addingTimeInterval(Double($0.key) * Self.step), own: $0.value.own, helpers: $0.value.helpers) } },
                times: Self.joined(members.map { runs[$0].start ... (runs[$0].end ?? now) }, since: firstStep)
            )
        }.sorted { ($0.last, $0.id) > ($1.last, $1.id) }
    }

    /// What the coming hour takes follows best from the last quarter of an hour, the hour and the
    /// three hours before it together. On two weeks of real use it came within twice or half of
    /// what was taken 7 times out of 10; what one thread still takes can't be told even half as well.
    private static let looksBack: [TimeInterval] = [900, 3600, 10_800]
    private static let weights = [0.3, 0.5, 0.2]

    private struct Sums {
        var dollars: [Provider: Double] = [:], week: [Provider: Double] = [:]
        var steps: [Provider: [Int: (own: Double, helpers: Double)]] = [:]

        mutating func add(_ amount: Double, _ provider: Provider, isInWeek: Bool, step: Int?, isHelper: Bool) {
            dollars[provider, default: 0] += amount
            if isInWeek { week[provider, default: 0] += amount }
            guard let step else { return }
            if isHelper { steps[provider, default: [:]][step, default: (0, 0)].helpers += amount } else { steps[provider, default: [:]][step, default: (0, 0)].own += amount }
        }
    }

    /// There are few models and very many requests.
    private struct Prices {
        private var known: [String: (Provider, ListPrice)] = [:]

        mutating func cost(of charge: Charge) -> (Provider, Cost) {
            let (provider, price) = known[charge.model] ?? (Provider(model: charge.model), ListPrice.of(model: charge.model))
            known[charge.model] = (provider, price)
            return (provider, price.cost(charge.tokens, hourWrites: charge.hourWrites, isFast: charge.isFast, searches: charge.searches))
        }
    }

    /// The charges no log tells of. The same request has the same tokens on both sides, and hardly
    /// any other has.
    private static func without(_ requests: [String: [AgentRequest]], _ charges: [Charge]) -> [Charge] {
        if requests.isEmpty { return charges }
        var open: [TokenCounts: [Date]] = [:]
        for one in requests.values.joined() { open[one.charge.tokens, default: []].append(one.charge.at) }
        return charges.filter { charge in
            guard let same = open[charge.tokens], let index = same.indices.min(by: { abs(same[$0].timeIntervalSince(charge.at)) < abs(same[$1].timeIntervalSince(charge.at)) }),
                  abs(same[index].timeIntervalSince(charge.at)) < sameWithin else { return true }
            open[charge.tokens]!.remove(at: index)
            return false
        }
    }

    /// Both lists in the order of time.
    private static func divided(_ charges: [(at: Date, provider: Provider, cost: Cost)], over able: [Int], of runs: [WorkRun], now: Date) -> [Taken] {
        // How fast a run uses tokens. One that reported nothing yet goes at the usual speed.
        func speed(_ run: WorkRun) -> Double? { run.end.flatMap { end in run.reported.map { $0 / max(20, end.timeIntervalSince(run.start)) } } }
        let usual = Dictionary(grouping: able, by: { runs[$0].provider }).mapValues { mine in
            let known = mine.compactMap { speed(runs[$0]) }.sorted()
            return known.isEmpty ? 1 : known[known.count / 2]
        }
        // Never quite nothing, so a charge always has somewhere to go.
        func share(_ run: WorkRun) -> Double { (speed(run) ?? usual[run.provider] ?? 1) + 1e-9 }

        var result: [Taken] = [], next = 0, going: [Int] = []
        for charge in charges {
            while next < able.count, runs[able[next]].start.addingTimeInterval(-before) <= charge.at {
                going.append(able[next])
                next += 1
            }
            going.removeAll { (runs[$0].end ?? now).addingTimeInterval(after) < charge.at }
            let mine = going.filter { runs[$0].provider == charge.provider }, all = mine.reduce(0) { $0 + share(runs[$1]) }
            if mine.isEmpty { result.append(Taken(at: charge.at, provider: charge.provider, cost: charge.cost)) }
            for index in mine { result.append(Taken(at: charge.at, provider: charge.provider, cost: charge.cost.part(share(runs[index]) / all), run: index, isDivided: mine.count > 1)) }
        }
        return result
    }

    private static func joined(_ times: [ClosedRange<Date>], since start: Date) -> [ClosedRange<Date>] {
        times.filter { $0.upperBound > start }.map { max($0.lowerBound, start) ... $0.upperBound }.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { all, next in
            if let last = all.last, next.lowerBound <= last.upperBound { all[all.count - 1] = last.lowerBound ... max(last.upperBound, next.upperBound) } else { all.append(next) }
        }
    }
}

private extension Cost {
    func part(_ share: Double) -> Cost { Cost(input: input * share, output: output * share, cacheRead: cacheRead * share, cacheWrite: cacheWrite * share, searches: searches * share) }
}
