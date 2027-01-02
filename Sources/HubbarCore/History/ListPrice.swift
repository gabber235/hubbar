import Foundation

/// What requests cost at API list prices, in dollars.
///
/// Subscription quotas do not publish their exchange rate, but they charge heavier models and
/// output more, roughly like list prices do. So list price is the common unit that makes requests
/// to different models comparable; `Calibration` then learns how many of these dollars one percent
/// of each account's window is.
public struct ListPrice: Sendable, Equatable {
    /// Dollars per million tokens. Input here is only what did not come from the cache.
    public var input: Double
    public var output: Double
    public var cacheRead: Double
    /// To write what is kept for some minutes.
    public var cacheWrite: Double
    /// To write what is kept for an hour or more.
    public var cacheWriteHour: Double
    /// Whether a write is taken to be kept for an hour when nobody tells. Claude Code does so for
    /// everything but its helpers.
    var keepsAnHour: Bool
    /// What makes a very long prompt dearer, all of it.
    var long: Long?

    struct Long: Sendable, Equatable {
        /// Counted with what came from the cache.
        let above: Int
        let input: Double, output: Double
    }

    /// What one request cost, by what it was for.
    public func cost(_ tokens: TokenCounts, hourWrites: Int? = nil, isFast: Bool = false, searches: Int = 0) -> Cost {
        var input = isFast ? 2.0 : 1, output = input
        if let long, tokens.input + tokens.cacheRead + tokens.cacheWrite > long.above {
            input *= long.input
            output *= long.output
        }
        let forAnHour = min(tokens.cacheWrite, hourWrites ?? (keepsAnHour ? tokens.cacheWrite : 0))
        func dollars(_ count: Int, _ price: Double) -> Double { Double(count) * price / 1_000_000 }
        return Cost(
            input: dollars(tokens.input, self.input) * input, output: dollars(tokens.output, self.output) * output, cacheRead: dollars(tokens.cacheRead, cacheRead) * input,
            cacheWrite: (dollars(tokens.cacheWrite - forAnHour, cacheWrite) + dollars(forAnHour, cacheWriteHour)) * input, searches: Double(searches) * 0.01
        )
    }

    /// What many requests cost together. How long each prompt was is no longer known then, which
    /// leaves out about a hundredth of what Codex costs.
    public func dollars(_ sum: TokenCounts) -> Double {
        var price = self
        price.long = nil
        return price.cost(sum).total
    }

    private static func claude(_ input: Double, _ output: Double, _ cacheRead: Double, long: Long? = nil) -> ListPrice {
        ListPrice(input: input, output: output, cacheRead: cacheRead, cacheWrite: input * 1.25, cacheWriteHour: input * 2, keepsAnHour: true, long: long)
    }

    private static func openAI(_ input: Double, _ output: Double, _ cacheRead: Double) -> ListPrice {
        ListPrice(input: input, output: output, cacheRead: cacheRead, cacheWrite: input * 1.25, cacheWriteHour: input * 2.5, keepsAnHour: false, long: Long(above: 272_000, input: 2, output: 1.5))
    }

    /// From the price lists of Anthropic and OpenAI on 2 January 2027.
    private static let models: [(name: String, price: ListPrice)] = [
        ("fable-5-2", claude(8, 40, 0.20)), ("fable-5-1", claude(10, 50, 0.25)), ("fable-5", claude(10, 50, 1)),
        ("opus-5-6", claude(4, 20, 0.20)), ("opus-5-5", claude(4, 20, 0.20)), ("opus-5", claude(5, 25, 0.50)),
        ("opus-4-8", claude(5, 25, 0.50)), ("opus-4-7", claude(5, 25, 0.50)), ("opus-4-6", claude(5, 25, 0.50)), ("opus-4-5", claude(5, 25, 0.50)),
        ("sonnet-5-6", claude(2, 10, 0.10)), ("sonnet-5-5", claude(2, 10, 0.10)), ("sonnet-5", claude(2, 10, 0.20)),
        ("sonnet-4-6", claude(3, 15, 0.30)), ("sonnet-4-5", claude(3, 15, 0.30)), ("sonnet-4", claude(3, 15, 0.30)),
        ("haiku-4-5", claude(1, 5, 0.10)),
        ("gpt-6-astra", openAI(10, 50, 1)), ("gpt-6-sol", openAI(2, 10, 0.20)),
        ("gpt-5.6-sol", openAI(5, 30, 0.50)), ("gpt-5.6-terra", openAI(2, 12, 0.20)), ("gpt-5.6-luna", openAI(0.20, 1.20, 0.02)),
    ]
    /// What the newest of a family costs, and any that is not listed above.
    private static let families: [(name: String, price: ListPrice)] = [
        ("fable", claude(8, 40, 0.20)), ("mythos", claude(8, 40, 0.20)), ("opus", claude(4, 20, 0.20)), ("sonnet", claude(2, 10, 0.10)),
        ("haiku", claude(0.10, 0.50, 0.01, long: Long(above: 100_000, input: 5, output: 5))), ("claude", claude(4, 20, 0.20)),
        ("astra", openAI(8, 40, 0.40)), ("sol", openAI(2, 10, 0.10)), ("terra", openAI(1, 5, 0.05)), ("luna", openAI(0.10, 0.50, 0.01)),
    ]

    /// The price of a model, matched by name. One that is on no list, such as the model with which
    /// Codex checks its own work, has that of a middling one.
    public static func of(model: String) -> ListPrice {
        let name = model.lowercased()
        let listed = models.first { known in
            guard let place = name.range(of: known.name) else { return false }
            // "opus-5" is not "opus-5-7", but it is "opus-5-20260301".
            let more = name[place.upperBound...]
            return !(more.hasPrefix("-") && (1 ... 3).contains(more.dropFirst().prefix(while: \.isNumber).count))
        }
        return (listed ?? families.first { name.contains($0.name) })?.price ?? openAI(1.25, 10, 0.125)
    }
}

/// What something cost in dollars, by what it was for.
public struct Cost: Hashable, Sendable {
    /// What was new to the model.
    public var input: Double
    public var output: Double
    /// What it read again from the cache, and what it wrote there to read later.
    public var cacheRead: Double
    public var cacheWrite: Double
    public var searches: Double

    public init(input: Double = 0, output: Double = 0, cacheRead: Double = 0, cacheWrite: Double = 0, searches: Double = 0) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
        self.searches = searches
    }

    public var total: Double { input + output + cacheRead + cacheWrite + searches }

    public static func += (a: inout Cost, b: Cost) {
        a.input += b.input
        a.output += b.output
        a.cacheRead += b.cacheRead
        a.cacheWrite += b.cacheWrite
        a.searches += b.searches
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
    /// As the hourly totals count it, so any stretch of the history adds up to its events.
    var dollars: Double { ListPrice.of(model: model).dollars(tokens) }
}
