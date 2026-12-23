import Foundation

/// Everything hubbar keeps in `~/.config/hubbar/hubbar.json`. Secrets are never here; they live in
/// the Keychain. Reading a file in an older form gives the current one (see `OldConfig`).
public struct Config: Codable, Equatable, Sendable {
    /// What hubbar reads: CLIProxy hubs, the Antigravity CLI, machines and cloud credits.
    public var sources: [SourceConfig]
    /// Accounts, credits and other budgets that act as one, used in order. Accounts in none get a
    /// pool of their own.
    public var budgets: [Budget]
    /// Settings per account, keyed by account id.
    public var accounts: [String: AccountSettings]?
    /// Custom display order for pools (by pool id). Pools not listed follow in their natural order.
    public var poolOrder: [String]?
    /// Custom display order for accounts (by account id). Accounts not listed follow busiest first.
    public var accountOrder: [String]?

    public init(
        sources: [SourceConfig] = [],
        budgets: [Budget] = [],
        accounts: [String: AccountSettings]? = nil,
        poolOrder: [String]? = nil,
        accountOrder: [String]? = nil
    ) {
        self.sources = sources
        self.budgets = budgets
        self.accounts = accounts
        self.poolOrder = poolOrder
        self.accountOrder = accountOrder
    }

    enum CodingKeys: String, CodingKey {
        case sources, budgets, accounts, poolOrder, accountOrder
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let old = try OldConfig(from: decoder)
        sources = old.completing(try container.decodeIfPresent([SourceConfig].self, forKey: .sources) ?? [])
        budgets = try container.decodeIfPresent([Budget].self, forKey: .budgets) ?? old.budgets
        accounts = try container.decodeIfPresent([String: AccountSettings].self, forKey: .accounts)
        poolOrder = try container.decodeIfPresent([String].self, forKey: .poolOrder)
        accountOrder = try container.decodeIfPresent([String].self, forKey: .accountOrder)
    }

    public struct AccountSettings: Codable, Equatable, Sendable {
        /// The account is also used without the hub (by someone else, or another tool), so the hub
        /// sees only part of its use. hubbar then estimates the rest from its quota readings.
        public var usedOutsideHub: Bool?

        public init(usedOutsideHub: Bool? = nil) {
            self.usedOutsideHub = usedOutsideHub
        }
    }
}

public enum ConfigError: LocalizedError {
    case unreadable(path: String, underlying: any Error)

    public var errorDescription: String? {
        switch self {
        case let .unreadable(path, underlying): "\(path) can't be read. \(underlying.localizedDescription)"
        }
    }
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

    /// Writes `config`. A file still in an older form is copied beside itself first; when that copy
    /// cannot be made, nothing is written.
    public func save(_ config: Config) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(config)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try keepOldForm()
        // Write through a resolved symlink so a config linked from a dotfiles repo stays linked.
        try data.write(to: file.resolvingSymlinksInPath(), options: .atomic)
    }

    private func keepOldForm() throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let current = try Data(contentsOf: file)
        guard OldConfig.isOldForm(current) else { return }
        // An earlier copy is never replaced: it may be the only one of an even older file.
        var copy = file.appendingPathExtension("old")
        var number = 2
        while let kept = try? Data(contentsOf: copy) {
            if kept == current { return }
            copy = file.appendingPathExtension("old-\(number)")
            number += 1
        }
        try current.write(to: copy, options: .withoutOverwriting)
    }
}
