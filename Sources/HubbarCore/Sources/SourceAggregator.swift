import Foundation

/// Combines live accounts, quotas, plans, and activity across multiple independent sources
/// (CLIProxy hubs, Antigravity CLI, etc.) into one ordered view for pools and menus.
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

    /// Sets the busy account explicitly (for example, when CLIProxy `Activity` observes request growth).
    public mutating func markBusy(_ account: AccountID?, at date: Date = Date()) {
        guard let account, allAccountIDs.contains(account) else { return }
        busy = account
        lastActiveAt[account] = date
    }

    /// All accounts across every live source, busiest and most recently active first.
    public var orderedAccounts: [Account] {
        let all = snapshots.keys.sorted().flatMap { snapshots[$0]?.accounts ?? [] }
        return all.sorted { lhs, rhs in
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

    private var allAccountIDs: Set<AccountID> {
        Set(snapshots.values.flatMap { $0.accounts.map(\.id) })
    }
}
