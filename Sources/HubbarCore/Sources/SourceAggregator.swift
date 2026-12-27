import Foundation

/// Combines the latest snapshot and health of every source into one ordered view for pools and menus.
public struct SourceAggregator: Sendable {
    public private(set) var snapshots: [String: SourceSnapshot] = [:]
    public private(set) var health: [String: SourceHealth] = [:]
    public private(set) var busy: AccountID?
    private var lastActiveAt: [AccountID: Date] = [:]

    public init() {}

    /// Records the latest poll snapshot from one source and updates cross-source busy tracking.
    public mutating func observe(_ snapshot: SourceSnapshot) {
        snapshots[snapshot.sourceID] = snapshot
        health[snapshot.sourceID] = .live(snapshot.observedAt)

        for id in snapshot.activeAccounts {
            lastActiveAt[id] = snapshot.observedAt
        }
        if let freshest = snapshot.activeAccounts.sorted(by: { $0.rawValue < $1.rawValue }).first {
            busy = freshest
        } else if busy == nil {
            busy = orderedAccounts.first?.id
        }
        if let current = busy, !allAccountIDs.contains(current) {
            busy = orderedAccounts.first?.id
        }
    }

    /// Updates a source's health without wiping its last known accounts/quotas (so a transient
    /// failure on one source never hides the others).
    public mutating func setHealth(_ newHealth: SourceHealth, for sourceID: String) {
        health[sourceID] = newHealth
    }

    /// Removes a source completely (when disabled or deleted from configuration).
    public mutating func remove(sourceID: String) {
        snapshots.removeValue(forKey: sourceID)
        health.removeValue(forKey: sourceID)
        if let current = busy, !allAccountIDs.contains(current) {
            busy = orderedAccounts.first?.id
        }
    }

    /// All accounts across every live source, busiest and most recently active first.
    public var orderedAccounts: [Account] {
        orderedAccounts(customOrder: nil)
    }

    /// All accounts across every live source. When `customOrder` is non-empty, listed account ids
    /// come first in that exact order, followed by any unlisted accounts busiest first.
    public func orderedAccounts(customOrder: [String]?) -> [Account] {
        let all = snapshots.keys.sorted().flatMap { snapshots[$0]?.accounts ?? [] }
        let defaultOrdered = all.sorted { lhs, rhs in
            if (lhs.id == busy) != (rhs.id == busy) { return lhs.id == busy }
            let lTime = lastActiveAt[lhs.id] ?? .distantPast
            let rTime = lastActiveAt[rhs.id] ?? .distantPast
            if lTime != rTime { return lTime > rTime }
            let lRecent = lhs.recentRequests.reduce(0, +)
            let rRecent = rhs.recentRequests.reduce(0, +)
            if lRecent != rRecent { return lRecent > rRecent }
            if lhs.requestsServed != rhs.requestsServed { return lhs.requestsServed > rhs.requestsServed }
            return lhs.id.rawValue < rhs.id.rawValue
        }
        guard let customOrder, !customOrder.isEmpty else { return defaultOrdered }
        let rank = Dictionary(customOrder.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return defaultOrdered.enumerated().sorted { lhs, rhs in
            let lRank = rank[lhs.element.id.rawValue]
            let rRank = rank[rhs.element.id.rawValue]
            switch (lRank, rRank) {
            case let (l?, r?): return l < r
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    /// Merged quota windows across all sources.
    public var quotas: [AccountID: [QuotaWindow]] {
        var merged: [AccountID: [QuotaWindow]] = [:]
        for key in snapshots.keys.sorted() {
            for (account, windows) in snapshots[key]?.quotas ?? [:] {
                merged[account] = windows
            }
        }
        return merged
    }

    /// Merged plan labels across all sources.
    public var plans: [AccountID: String] {
        var merged: [AccountID: String] = [:]
        for key in snapshots.keys.sorted() {
            for (account, plan) in snapshots[key]?.plans ?? [:] {
                merged[account] = plan
            }
        }
        return merged
    }

    /// Saved resets across all sources.
    public var savedResets: [AccountID: SavedResets] {
        snapshots.values.reduce(into: [:]) { $0.merge($1.savedResets) { first, _ in first } }
    }

    /// Credits to go on with after the limits, across all sources.
    public var spareCredits: [AccountID: SpareCredits] {
        snapshots.values.reduce(into: [:]) { $0.merge($1.spareCredits) { first, _ in first } }
    }

    /// The machines, by source id.
    public var machines: [MachineState] { snapshots.keys.sorted().compactMap { snapshots[$0]?.machine } }

    /// The credits balances, by source id.
    public var credits: [CreditSnapshot] { snapshots.keys.sorted().compactMap { snapshots[$0]?.credits } }

    /// When each source last answered, for as long as what it said is still shown.
    public var lastSeen: [String: Date] { snapshots.mapValues(\.observedAt) }

    private var allAccountIDs: Set<AccountID> {
        Set(snapshots.values.flatMap { $0.accounts.map(\.id) })
    }
}
