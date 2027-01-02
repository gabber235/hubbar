import Testing
@testable import HubbarCore

struct ListPriceTests {
    private let million = TokenCounts(input: 1_000_000, output: 1_000_000, cacheRead: 1_000_000, cacheWrite: 1_000_000)

    @Test func `each kind of token has the price of its model`() {
        let opus = ListPrice.of(model: "claude-opus-5-6").cost(TokenCounts(input: 1000, output: 2000, cacheRead: 50_000, cacheWrite: 4000), hourWrites: 1000)
        #expect(abs(opus.input - 0.004) < 1e-12 && abs(opus.output - 0.04) < 1e-12 && abs(opus.cacheRead - 0.01) < 1e-12)
        // 3,000 kept for minutes at 1.25 times input, and 1,000 for an hour at twice.
        #expect(abs(opus.cacheWrite - (0.015 + 0.008)) < 1e-12)
        #expect(ListPrice.of(model: "gpt-6.3-astra").dollars(TokenCounts(input: 1_000_000, output: 1_000_000, cacheRead: 1_000_000)) == 8 + 40 + 0.40)
        #expect(ListPrice.of(model: "gpt-6-luna").dollars(TokenCounts(input: 1_000_000, output: 1_000_000, cacheRead: 1_000_000)) == 0.10 + 0.50 + 0.01)
    }

    @Test func `a cache write is for an hour with Claude and for minutes with Codex when nobody tells`() {
        #expect(ListPrice.of(model: "claude-sonnet-5-5").dollars(million) == 2 + 10 + 0.10 + 4)
        #expect(ListPrice.of(model: "gpt-6.1-sol").dollars(million) == 2 + 10 + 0.10 + 2.5)
    }

    @Test func `a very long prompt is dearer as a whole, and only when it is one request`() {
        let codex = ListPrice.of(model: "gpt-6.1-sol"), long = TokenCounts(input: 73_000, output: 1000, cacheRead: 200_000), short = TokenCounts(input: 72_000, output: 1000, cacheRead: 200_000)
        #expect(abs(codex.cost(long).total - (0.146 * 2 + 0.01 * 1.5 + 0.02 * 2)) < 1e-12)
        #expect(abs(codex.cost(short).total - (0.144 + 0.01 + 0.02)) < 1e-12)
        #expect(abs(codex.dollars(long) - (0.146 + 0.01 + 0.02)) < 1e-12)
        #expect(ListPrice.of(model: "claude-opus-5-6").cost(long).total == ListPrice.of(model: "claude-opus-5-6").dollars(long))
    }

    @Test func `fast mode doubles all tokens and a web search has a price of its own`() {
        let price = ListPrice.of(model: "claude-opus-5-6"), tokens = TokenCounts(input: 1000, output: 1000, cacheRead: 1000, cacheWrite: 1000)
        #expect(abs(price.cost(tokens, isFast: true, searches: 3).total - (price.cost(tokens).total * 2 + 0.03)) < 1e-12)
    }

    @Test(arguments: [
        ("claude-opus-5", "opus-5-20260301", 5.0), ("claude-opus-4-7", "claude-opus-4-7-20260101", 5), ("claude-opus-5-9", "claude-next", 4), ("claude-haiku-5-5", "haiku", 0.10),
        ("gpt-6-sol", "gpt-6-sol", 2), ("gpt-5.6-sol", "gpt-5.6-sol", 5), ("gpt-7-sol", "gpt-6.2-sol", 2), ("codex-auto-review", "gpt", 1.25),
    ]) func `a version has its own price and one nobody listed that of its family`(model: String, same: String, input: Double) {
        #expect(ListPrice.of(model: model) == ListPrice.of(model: same))
        #expect(ListPrice.of(model: model).input == input)
    }

    @Test func modelsGoByTheirFamily() {
        #expect(modelFamily("claude-opus-5-5") == "Opus")
        #expect(modelFamily("claude-sonnet-5-5-20261001") == "Sonnet")
        #expect(modelFamily("claude-instant") == "Claude")
        #expect(modelFamily("GPT-5.3-Codex") == "gpt-5.3-codex")
    }
}
