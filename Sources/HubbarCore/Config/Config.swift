import Foundation

/// Everything hubbar keeps in `~/.config/hubbar/hubbar.json`. Secrets are never here; they live in
/// the Keychain.
public struct Config: Codable, Equatable, Sendable {
    public var hub: Service?
    /// CPA Usage Keeper, where the usage history comes from.
    public var usageKeeper: Service?

    public init(hub: Service? = nil, usageKeeper: Service? = nil) {
        self.hub = hub
        self.usageKeeper = usageKeeper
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
