import Foundation

/// A set of accounts that act as one budget: their room adds up, and demand goes to whichever
/// member still has some. A pool may name another pool that takes over what it cannot serve.
public struct Pool: Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// One to three letters for where room is tight, like the menu bar.
    public var short: String
    public var accounts: [AccountID]
    /// The pool that serves demand once this one is out of room.
    public var overflow: String?
    /// Whether this machine's Claude Code and Codex logs belong to this pool's demand. They fill in
    /// the history from before Usage Keeper, and know no account, so a person says whose they are.
    public var localLogs: Bool
    /// The credits source this pool pays from, for the credits step of a budget.
    public var credits: String?
    /// The budget this pool is a step of; nil for an account's own pool.
    public var budget: String?

    /// Whether a list shows this pool as a row of its own: a budget's first step speaks for the
    /// whole budget, so its later steps do not repeat its name.
    public var leadsItsBudget: Bool {
        budget == nil || budget == id
    }

    public init(id: String, name: String, short: String? = nil, accounts: [AccountID], overflow: String? = nil, localLogs: Bool = false, credits: String? = nil, budget: String? = nil) {
        self.id = id
        self.name = name
        self.short = short.flatMap { $0.isEmpty ? nil : String($0.prefix(3)) } ?? Pool.initials(name)
        self.accounts = accounts
        self.overflow = overflow
        self.localLogs = localLogs
        self.credits = credits
        self.budget = budget
    }

    /// The id a credits balance goes by in the simulation, next to the accounts.
    public static func creditsAccount(_ sourceID: String) -> AccountID {
        AccountID(rawValue: "credits:\(sourceID)")
    }

    /// The id of the pool a budget's step plays out as: the budget's own id for the first step,
    /// `<budget>/<n>` for later ones.
    public static func stepID(budget: String, index: Int) -> String {
        index == 0 ? budget : "\(budget)/\(index + 1)"
    }

    /// The pools budgets play out as: one per step, each handing over to the next. The first step
    /// keeps the budget's id, so menus that named a pool still find it; later steps are
    /// `<budget>/<n>`. A budget as the last step hands over to that budget's first step.
    public static func resolve(budgets: [Config.Budget], accounts: [Account], order: [String]? = nil) -> [Pool] {
        var steps: [Pool] = []
        for budget in budgets {
            var produced: [Int] = []
            for (index, step) in budget.steps.enumerated() {
                let id = stepID(budget: budget.id, index: index)
                let pool = Pool(id: id, name: budget.name, short: budget.short, accounts: [], localLogs: budget.localLogs ?? false, budget: budget.id)
                switch step {
                case let .accounts(members):
                    steps.append(pool.with(accounts: members.map(AccountID.init(rawValue:))))
                case let .credits(source):
                    steps.append(pool.with(credits: source))
                case let .budget(next):
                    if let last = produced.last { steps[last].overflow = next }
                    continue
                }
                if let last = produced.last { steps[last].overflow = id }
                produced.append(steps.count - 1)
            }
        }
        return settle(steps, accounts: accounts, order: order)
    }

    private func with(accounts: [AccountID]) -> Pool {
        var pool = self
        pool.accounts = accounts
        return pool
    }

    private func with(credits: String) -> Pool {
        var pool = self
        pool.credits = credits
        return pool
    }

    /// The configured pools, plus a pool of its own for every account no pool names, so a new
    /// account shows up without any setup. Members the hub no longer lists are dropped, an overflow
    /// to an unknown pool is ignored, and an account in two pools stays in the first.
    /// When `order` is provided, listed pool ids come first in that exact order, followed by any
    /// remaining pools in their natural order.
    private static func settle(_ configured: [Pool], accounts: [Account], order: [String]?) -> [Pool] {
        let known = Set(accounts.map(\.id))
        var claimed: Set<AccountID> = []
        var pools: [Pool] = configured.map { pool in
            pool.with(accounts: pool.accounts.filter { known.contains($0) && claimed.insert($0).inserted })
        }
        for account in accounts where !claimed.contains(account.id) {
            pools.append(Pool(id: account.id.rawValue, name: account.shortName, accounts: [account.id]))
        }
        let ids = Set(pools.map(\.id))
        let resolved = pools.map { pool in
            var pool = pool
            if let overflow = pool.overflow, !ids.contains(overflow) || overflow == pool.id { pool.overflow = nil }
            return pool
        }
        guard let order, !order.isEmpty else { return resolved }
        let rank = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return resolved.enumerated().sorted { lhs, rhs in
            let lRank = rank[lhs.element.id]
            let rRank = rank[rhs.element.id]
            switch (lRank, rRank) {
            case let (l?, r?): return l < r
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    /// The first letter of each word, up to three: "Claude spare" is "CS", "codex-c" is "CC".
    public static func initials(_ name: String) -> String {
        let words = name.split { !$0.isLetter && !$0.isNumber }
        return String(words.prefix(3).compactMap(\.first)).uppercased()
    }

    /// This pool followed by the pools it overflows into, in order, stopping at a loop.
    public static func chain(from start: Pool, in pools: [Pool]) -> [Pool] {
        var chain = [start]
        var seen: Set<String> = [start.id]
        while let next = chain.last?.overflow, seen.insert(next).inserted, let pool = pools.first(where: { $0.id == next }) {
            chain.append(pool)
        }
        return chain
    }
}

public extension Account {
    /// The part of the label before "@", capped so the menu bar stays narrow.
    var shortName: String {
        String((label.split(separator: "@").first.map(String.init) ?? label).prefix(10))
    }
}
