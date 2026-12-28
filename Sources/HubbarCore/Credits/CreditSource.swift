import Foundation

/// A prepaid balance at a cloud provider.
public struct CreditSource: SourceAdapter {
    public static let declaration = SourceDeclaration(
        kind: .cloudCredits,
        defaultName: { $0.options["provider"]?.capitalized ?? "Cloud Credits" },
        title: { "\($0.options["provider"].map { CreditProvider(rawValue: $0).displayName } ?? "Prepaid") credits" },
        server: "the provider",
        settings: [
            .init(
                key: "provider",
                label: "Provider",
                input: .choice([CreditProvider.anthropic, .openAI, .google, .openCode, .openRouter, .claude].map { .init(value: $0.rawValue, label: $0.displayName) }),
                required: true
            ),
            .init(key: "url", label: "API Base URL", input: .url),
        ],
        secrets: [.init(key: "token", words: "API key")],
        pace: .init(standard: 300, fastest: 60),
        usualAddress: { CreditProvider(rawValue: $0.options["provider"] ?? $0.id).address }
    )

    private let client: CreditClient
    private let history: HistoryStore?

    public init(source: SourceConfig, secrets: [String: String], access: SourceAccess) {
        client = CreditClient(source: source, apiKey: secrets["token"], transport: access.transport)
        history = access.history
    }

    public func read(now: Date) async throws -> SourceSnapshot {
        var ledger: [CreditLedgerEntry] = []
        var problem: String?
        do {
            ledger = try history?.creditLedger(for: client.source.id) ?? []
        } catch {
            problem = "Could not read credit ledger: \(error)"
        }
        let credits = try await client.fetch(now: now, ledger: ledger)
        return SourceSnapshot(sourceID: client.source.id, observedAt: now, credits: credits, historyProblem: problem)
    }

    public static func connectedWords(_ snapshot: SourceSnapshot) -> String {
        let left = snapshot.credits?.remainingDollars.map { String(format: " $%.2f left.", $0) } ?? ""
        return "Connected.\(left)"
    }
}
