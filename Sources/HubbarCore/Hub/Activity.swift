import Foundation

/// Which account the hub is using right now, and how the accounts rank by recent use.
///
/// The hub keeps a running request count per account. An account whose count grew since the last
/// snapshot just served a request, so it is the busy one. Without growth, the newest 10 minute slot
/// with traffic decides; when nothing happens the last busy account stays busy.
public struct Activity: Sendable {
    public private(set) var busy: AccountID?
    public private(set) var ordered: [Account] = []
    /// Accounts whose request count actually increased on the latest `observe` call (or the
    /// initial busy account on the first snapshot).
    public private(set) var lastGrown: Set<AccountID> = []
    private var served: [AccountID: Int] = [:]

    public init() {}

    public mutating func observe(_ snapshot: HubSnapshot) {
        let accounts = snapshot.accounts
        let deltas: [(AccountID, Int)] = accounts
            .compactMap { account in
                // A count that went down means the hub restarted; it is a new baseline, not traffic.
                guard let before = served[account.id], account.requestsServed > before else { return nil }
                return (account.id, account.requestsServed - before)
            }
        let grown = deltas.max { lhs, rhs in
            lhs.1 != rhs.1 ? lhs.1 < rhs.1 : lhs.0.rawValue > rhs.0.rawValue
        }?.0

        if let grown {
            busy = grown
            lastGrown = Set(deltas.map(\.0))
        } else if served.isEmpty {
            busy = Self.latestActive(in: accounts)
            lastGrown = busy.map { [$0] } ?? []
        } else {
            lastGrown = []
        }
        if let current = busy, !accounts.contains(where: { $0.id == current }) {
            busy = nil
        }

        served = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.requestsServed) })
        ordered = accounts.sorted { lhs, rhs in
            if (lhs.id == busy) != (rhs.id == busy) { return lhs.id == busy }
            let (l, r) = (lhs.recentRequests.reduce(0, +), rhs.recentRequests.reduce(0, +))
            return l != r ? l > r : lhs.requestsServed > rhs.requestsServed
        }
    }

    /// The account with the most requests in the newest slot that had any traffic.
    private static func latestActive(in accounts: [Account]) -> AccountID? {
        let slots = accounts.map(\.recentRequests.count).max() ?? 0
        for slot in stride(from: slots - 1, through: 0, by: -1) {
            let best = accounts
                .map { ($0.id, $0.recentRequests.indices.contains(slot) ? $0.recentRequests[slot] : 0) }
                .max { $0.1 < $1.1 }
            if let best, best.1 > 0 { return best.0 }
        }
        return nil
    }
}
