import Testing
@testable import HubbarCore

struct ListPriceTests {
    @Test func pricesEachKindOfTokenAtItsModelsRate() {
        let tokens = TokenCounts(input: 1_000_000, output: 1_000_000, cacheRead: 1_000_000, cacheWrite: 1_000_000)
        #expect(ListPrice.of(model: "claude-opus-5-5").dollars(tokens) == 4 + 20 + 0.20 + 5)
        #expect(ListPrice.of(model: "claude-fable-5-2").dollars(tokens) == 8 + 40 + 0.20 + 10)
        #expect(ListPrice.of(model: "claude-sonnet-5-5").dollars(tokens) == 2 + 10 + 0.10 + 2.5)
    }

    @Test func unknownModelsFallBackToTheirProvidersMainTier() {
        #expect(ListPrice.of(model: "claude-next") == ListPrice.of(model: "claude-opus-5-5"))
        #expect(ListPrice.of(model: "gpt-6.1-sol").output == 10)
    }

    @Test func modelsGoByTheirFamily() {
        #expect(modelFamily("claude-opus-5-5") == "Opus")
        #expect(modelFamily("claude-sonnet-5-5-20261001") == "Sonnet")
        #expect(modelFamily("claude-instant") == "Claude")
        #expect(modelFamily("GPT-5.3-Codex") == "gpt-5.3-codex")
    }
}
