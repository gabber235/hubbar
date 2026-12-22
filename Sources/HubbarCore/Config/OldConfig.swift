import Foundation

/// The parts of the config file that hubbar no longer writes: one `hub` with its `usageKeeper`
/// from before sources, and `pools` from before budgets. Read here once and turned into the
/// current form; nothing else knows them.
struct OldConfig: Decodable {
    var hub: Service?
    /// CPA Usage Keeper, where the hub's usage history comes from.
    var usageKeeper: Service?
    var pools: [Pool]?

    struct Service: Decodable {
        var url: URL
    }

    struct Pool: Decodable {
        var id: String
        var name: String
        var short: String?
        var accounts: [String]
        /// The id of the pool that takes over once this one is out of room.
        var overflow: String?
        var localLogs: Bool?
    }

    /// Whether a config file still has any of these parts, or cannot be read as an object at all.
    static func isOldForm(_ data: Data) -> Bool {
        guard let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return true }
        return ["hub", "usageKeeper", "pools"].contains { file[$0] != nil }
    }

    /// `sources` with the old hub put first. A file with any hub in its sources already took the
    /// old one over.
    func completing(_ sources: [SourceConfig]) -> [SourceConfig] {
        guard let hub, !sources.contains(where: { $0.kind == .cliProxy }) else { return sources }
        return [.cliProxy(id: SourceConfig.firstHubID, url: hub.url, usageKeeperURL: usageKeeper?.url)] + sources
    }

    /// The budgets the old pools stand for: a pool's accounts are one step, and the pool it
    /// overflowed into is the step after. Overflow into itself, or the overflow that closes a
    /// circle, is dropped, as the old settings ignored it.
    var budgets: [Config.Budget] {
        var budgets: [Config.Budget] = []
        for pool in pools ?? [] {
            var steps: [Config.Budget.Step] = [.accounts(pool.accounts)]
            if let overflow = pool.overflow, overflow != pool.id { steps.append(.budget(overflow)) }
            budgets.append(Config.Budget(id: pool.id, name: pool.name, short: pool.short, steps: steps, localLogs: pool.localLogs))
            if Self.circle(from: pool.id, in: budgets) { budgets[budgets.count - 1].steps.removeLast() }
        }
        return budgets
    }

    /// Whether following the budgets that `id` hands over to comes back to `id`.
    private static func circle(from id: String, in budgets: [Config.Budget]) -> Bool {
        let byID = Dictionary(budgets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<String> = []
        var current = id
        while let budget = byID[current], case let .budget(next)? = budget.steps.last {
            if next == id { return true }
            guard seen.insert(next).inserted else { return false }
            current = next
        }
        return false
    }
}
