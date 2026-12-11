import Foundation

/// Everything hubbar keeps in `~/.config/hubbar/hubbar.json`. Secrets are never here; they live in
/// the Keychain.
public struct Config: Codable, Equatable, Sendable {
    public var hub: Service?
    /// CPA Usage Keeper, where the usage history comes from.
    public var usageKeeper: Service?
    /// Groups of accounts that act as one, from before budgets. Read for files that still have
    /// them; never written once `budgets` is set.
    public var pools: [Pool]?
    /// Accounts, credits and other budgets that act as one, used in order. Accounts in none get a
    /// pool of their own.
    public var budgets: [Budget]?
    /// Settings per account, keyed by the hub's account id (`auth_index`).
    public var accounts: [String: AccountSettings]?
    /// Configured telemetry & usage sources (CLIProxy hubs, Antigravity CLI, machines, cloud credits).
    /// When nil, legacy `hub` and `usageKeeper` fields are synthesized as a single `.cliProxy` source.
    public var sources: [SourceConfig]?
    /// Custom display order for pools (by pool id). Pools not listed follow in their natural order.
    public var poolOrder: [String]?
    /// Custom display order for accounts (by account id). Accounts not listed follow busiest first.
    public var accountOrder: [String]?

    public init(
        hub: Service? = nil,
        usageKeeper: Service? = nil,
        pools: [Pool]? = nil,
        budgets: [Budget]? = nil,
        accounts: [String: AccountSettings]? = nil,
        sources: [SourceConfig]? = nil,
        poolOrder: [String]? = nil,
        accountOrder: [String]? = nil
    ) {
        self.hub = hub
        self.usageKeeper = usageKeeper
        self.pools = pools
        self.budgets = budgets
        self.accounts = accounts
        self.sources = sources
        self.poolOrder = poolOrder
        self.accountOrder = accountOrder
    }

    enum CodingKeys: String, CodingKey {
        case hub, usageKeeper, pools, budgets, accounts, sources, poolOrder, accountOrder
    }

    /// Writes everything but the old pools once budgets stand in for them.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(hub, forKey: .hub)
        try container.encodeIfPresent(usageKeeper, forKey: .usageKeeper)
        try container.encodeIfPresent(budgets == nil ? pools : nil, forKey: .pools)
        try container.encodeIfPresent(budgets, forKey: .budgets)
        try container.encodeIfPresent(accounts, forKey: .accounts)
        try container.encodeIfPresent(sources, forKey: .sources)
        try container.encodeIfPresent(poolOrder, forKey: .poolOrder)
        try container.encodeIfPresent(accountOrder, forKey: .accountOrder)
    }

    /// All configured sources, synthesizing the legacy `hub` / `usageKeeper` pair when `sources`
    /// has not been written yet (or does not already include a `.cliProxy` entry).
    public var resolvedSources: [SourceConfig] {
        var list = sources ?? []
        if let hub, !list.contains(where: { $0.kind == .cliProxy }) {
            list.insert(.cliProxy(id: "hub", url: hub.url, usageKeeperURL: usageKeeper?.url), at: 0)
        }
        return list
    }

    public struct Pool: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        /// One to three letters that stand for the pool where room is tight, like the menu bar.
        public var short: String?
        /// Account ids (`auth_index`).
        public var accounts: [String]
        /// The id of the pool that takes over once this one is out of room.
        public var overflow: String?
        /// Whether this machine's local logs are this pool's history.
        public var localLogs: Bool?

        public init(id: String, name: String, short: String? = nil, accounts: [String], overflow: String? = nil, localLogs: Bool? = nil) {
            self.id = id
            self.name = name
            self.short = short
            self.accounts = accounts
            self.overflow = overflow
            self.localLogs = localLogs
        }
    }

    public struct AccountSettings: Codable, Equatable, Sendable {
        /// The account is also used without the hub (by someone else, or another tool), so the hub
        /// sees only part of its use. hubbar then estimates the rest from its quota readings.
        public var usedOutsideHub: Bool?

        public init(usedOutsideHub: Bool? = nil) {
            self.usedOutsideHub = usedOutsideHub
        }
    }

    public struct Service: Codable, Equatable, Sendable {
        public var url: URL
        public init(url: URL) { self.url = url }
    }
}

public enum ConfigError: Error {
    case unreadable(path: String, underlying: any Error)
}

/// Reads and writes the config file. The file may also be edited by hand or linked from a dotfiles
/// repo, so writes replace it atomically and keep keys sorted for readable diffs.
public struct ConfigStore: Sendable {
    public let file: URL

    public init(file: URL = ConfigStore.defaultFile()) {
        self.file = file
    }

    public static func defaultFile(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appending(path: ".config/hubbar/hubbar.json")
    }

    public func load() throws -> Config {
        guard FileManager.default.fileExists(atPath: file.path) else { return Config() }
        do {
            return try JSONDecoder().decode(Config.self, from: Data(contentsOf: file))
        } catch {
            throw ConfigError.unreadable(path: file.path, underlying: error)
        }
    }

    public func save(_ config: Config) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Write through a resolved symlink so a config linked from a dotfiles repo stays linked.
        try encoder.encode(config).write(to: file.resolvingSymlinksInPath(), options: .atomic)
    }
}
