import Foundation

/// One request and what it used, as the hub charged it or as the agent that made it wrote it down.
public struct Charge: Hashable, Sendable {
    public var at: Date
    public var model: String
    public var tokens: TokenCounts
    /// How many of the cache writes are kept for an hour. The hub does not tell.
    public var hourWrites: Int?
    public var isFast: Bool
    public var searches: Int

    public init(at: Date, model: String, tokens: TokenCounts, hourWrites: Int? = nil, isFast: Bool = false, searches: Int = 0) {
        self.at = at
        self.model = model
        self.tokens = tokens
        self.hourWrites = hourWrites
        self.isFast = isFast
        self.searches = searches
    }
}

/// A request from an agent's own log, so it is known what it was for.
public struct AgentRequest: Hashable, Sendable {
    public var charge: Charge
    /// The thread of T3 Code it was made in. Nil when the agent was started elsewhere.
    public var thread: String?
    /// Whether a helper inside that agent made it.
    public var isHelper: Bool

    public init(charge: Charge, thread: String?, isHelper: Bool = false) {
        self.charge = charge
        self.thread = thread
        self.isHelper = isHelper
    }
}
