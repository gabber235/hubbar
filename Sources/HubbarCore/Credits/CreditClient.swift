import Foundation

/// Reads one credits source: what its provider reports, completed with the top-ups a person
/// entered and how long the balance lasts.
public struct CreditClient: Sendable {
    public let source: SourceConfig
    public let provider: CreditProvider
    private let api: CreditAPI

    public init(source: SourceConfig, apiKey: String?, transport: @escaping Transport = URLSession.shared.transport) {
        self.source = source
        provider = CreditProvider(rawValue: source.options["provider"] ?? source.id)
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        api = CreditAPI(customURL: source.url, key: key.isEmpty ? nil : key, transport: transport)
    }

    public func fetch(now: Date = Date(), ledger: [CreditLedgerEntry] = []) async throws -> CreditSnapshot {
        let report = try await provider.reader.read(api, now: now)
        let forecast = CreditForecaster.evaluate(report, ledger: ledger, now: now)
        return CreditSnapshot(
            sourceID: source.id,
            provider: provider,
            name: source.displayName,
            observedAt: now,
            remainingDollars: forecast.remainingDollars,
            totalPurchasedDollars: forecast.totalPurchasedDollars,
            spentTodayDollars: report.spentToday,
            spent30dDollars: report.spent30d,
            dailySpend: report.daily,
            breakdown: report.breakdown,
            dailyBurnRate: forecast.dailyBurnRate,
            runwayDays: forecast.runwayDays,
            runsOutAt: forecast.runsOutAt
        )
    }

    /// Why an Anthropic key can never read costs, to say so before it is saved; nil when it may.
    public static func anthropicKeyProblem(_ apiKey: String) -> String? {
        AnthropicCosts.keyProblem(apiKey)
    }
}

extension CreditProvider {
    /// Where the provider answers itself; nil for one that is only asked at an address a person gave.
    var address: URL? {
        switch self {
        case .openRouter: URL(string: "https://openrouter.ai/api/v1")
        case .anthropic: URL(string: "https://api.anthropic.com")
        case .openAI: URL(string: "https://api.openai.com")
        case .openCode, .google, .claude, .other: nil
        }
    }
}

private extension CreditProvider {
    var reader: any CreditProviderReader {
        switch self {
        case .openRouter: OpenRouterCredits()
        case .anthropic: AnthropicCosts()
        case .openAI: OpenAICosts()
        case .openCode, .google, .claude, .other: CreditSummary()
        }
    }
}
