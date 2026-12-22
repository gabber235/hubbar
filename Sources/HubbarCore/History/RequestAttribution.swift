import Foundation

/// A snapshot of links, never additional spend. Recompute over the overlapping
/// input after either side syncs. A late collision must revoke an earlier link.
struct RequestAttribution: Sendable {
    private struct Signature: Hashable {
        let model: String
        let tokens: TokenCounts

        init(_ event: UsageEvent) {
            model = event.model
            tokens = event.tokens
        }
    }

    let byRequest: [String: UsageEvent]
    let unmatchedSpend: Double

    init(requests: [LocalRequest], keeper: KeeperSnapshot) {
        let candidates = Dictionary(grouping: keeper.events.filter { $0.tokens.output > 0 }, by: Signature.init)
        var hits: [String: [UsageEvent]] = [:]
        var counts: [String: Int] = [:]
        let visible = Set(requests.filter { $0.event.timestamp <= keeper.asOf })
        let observations = Dictionary(grouping: visible, by: { $0.event.id })
        for request in visible {
            let local = request.event
            for event in candidates[Signature(local)] ?? [] where abs(event.timestamp.timeIntervalSince(local.timestamp)) < 120 {
                hits[local.id, default: []].append(event)
                counts[event.id, default: 0] += 1
            }
        }
        // An ambiguous local ID must still compete for its possible charges,
        // but neither observation can safely use a link keyed by that ID.
        byRequest = hits.filter { observations[$0.key]?.count == 1 }.compactMapValues { matches in
            guard matches.count == 1, let event = matches.first, event.account != nil,
                  counts[event.id] == 1 else { return nil }
            return event
        }
        let linked = Set(byRequest.values.map(\.id))
        unmatchedSpend = keeper.events.lazy.filter { !linked.contains($0.id) }.reduce(0) { $0 + $1.dollars }
    }
}
