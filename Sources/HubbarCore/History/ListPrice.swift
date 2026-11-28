import Foundation

/// What a request would cost at API list prices, in dollars.
///
/// Subscription quotas do not publish their exchange rate, but they charge heavier models and
/// output more, roughly like list prices do. So list price is the common unit that makes requests
/// to different models comparable; `Calibration` then learns how many of these dollars one percent
/// of each account's window is.
public struct ListPrice: Sendable, Equatable {
    /// Dollars per million tokens.
    public var input: Double
    public var output: Double
    public var cacheRead: Double
    public var cacheWrite: Double

    public init(input: Double, output: Double, cacheRead: Double, cacheWrite: Double) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
    }

    public func dollars(_ tokens: TokenCounts) -> Double {
        (Double(tokens.input) * input + Double(tokens.output) * output
            + Double(tokens.cacheRead) * cacheRead + Double(tokens.cacheWrite) * cacheWrite) / 1_000_000
    }

    /// The price of a model family, matched by name. Cache writes cost 1.25 times input, cache
    /// reads a tenth of it (Anthropic's published rates; OpenAI does not bill writes separately,
    /// which only shifts a Codex account's calibration, not its pattern).
    public static func of(model: String) -> ListPrice {
        let name = model.lowercased()
        let family: (input: Double, output: Double, cacheRead: Double) =
            if name.contains("fable") || name.contains("mythos") { (8, 40, 0.20) }
            else if name.contains("opus") { (4, 20, 0.20) }
            else if name.contains("sonnet") { (2, 10, 0.10) }
            else if name.contains("haiku") { (0.10, 0.50, 0.01) }
            else if name.hasPrefix("claude") { (4, 20, 0.20) }
            else { (1.25, 10, 0.125) }
        return ListPrice(input: family.input, output: family.output, cacheRead: family.cacheRead, cacheWrite: family.input * 1.25)
    }
}

/// The name a model goes by in the menu: its family for Claude ("Opus"), the model itself otherwise.
public func modelFamily(_ model: String) -> String {
    let name = model.lowercased()
    for family in ["fable", "mythos", "opus", "sonnet", "haiku"] where name.contains(family) {
        return family.capitalized
    }
    return name.hasPrefix("claude") ? "Claude" : name
}

public extension UsageEvent {
    var dollars: Double { ListPrice.of(model: model).dollars(tokens) }
}
