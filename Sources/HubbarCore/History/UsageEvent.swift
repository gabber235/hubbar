import Foundation

/// The tokens one request used, split the way providers price them. Input here never contains
/// cache reads or writes; sources that fold them into input are normalized on the way in.
public struct TokenCounts: Hashable, Sendable, Codable {
    public var input: Int
    public var output: Int
    public var cacheRead: Int
    public var cacheWrite: Int

    public init(input: Int = 0, output: Int = 0, cacheRead: Int = 0, cacheWrite: Int = 0) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
    }

    public static func + (a: TokenCounts, b: TokenCounts) -> TokenCounts {
        TokenCounts(input: a.input + b.input, output: a.output + b.output, cacheRead: a.cacheRead + b.cacheRead, cacheWrite: a.cacheWrite + b.cacheWrite)
    }
}

/// One model request in the usage history, from Usage Keeper or from a local client log.
public struct UsageEvent: Hashable, Sendable, Codable {
    /// Unique across sources: each source prefixes its own ids (`keeper:`, `claude-code:`, `codex:`),
    /// so importing the same request twice keeps one copy.
    public var id: String
    public var timestamp: Date
    /// The hub account that served it. Local logs from before the hub do not know.
    public var account: AccountID?
    public var model: String
    public var tokens: TokenCounts

    public init(id: String, timestamp: Date, account: AccountID?, model: String, tokens: TokenCounts) {
        self.id = id
        self.timestamp = timestamp
        self.account = account
        self.model = model
        self.tokens = tokens
    }

    public var provider: Provider { Provider(model: model) }
}

public extension Provider {
    /// The provider a model name belongs to.
    init(model: String) {
        let name = model.lowercased()
        if name.hasPrefix("claude") { self = .claude }
        else if name.hasPrefix("gpt") || name.contains("codex") { self = .codex }
        else { self = .other(model) }
    }
}
