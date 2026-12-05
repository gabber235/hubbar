import Foundation
import Testing
@testable import HubbarCore

struct CloudCreditsTests {
    let now = date("2026-12-05T12:00:00Z")

    @Test func decodesOpenRouterCreditsAndKeyUsage() throws {
        let source = SourceConfig(id: "or", kind: .cloudCredits, name: "OpenRouter", options: ["provider": "openrouter"])
        let client = CreditClient(source: source, apiKey: "sk-or-test")
        let creditsJSON = Data(#"{"data":{"total_credits":200.0,"total_usage":55.5}}"#.utf8)
        let keyJSON = Data(#"{"data":{"label":"t3-work","usage":55.5,"usage_daily":4.5,"usage_monthly":45.0}}"#.utf8)

        let snap = try client.decodeOpenRouter(creditsData: creditsJSON, keyData: keyJSON, now: now)
        #expect(snap.provider == .openRouter)
        #expect(abs((snap.remainingDollars ?? 0) - 144.5) < 1e-6)
        #expect(snap.totalPurchasedDollars == 200.0)
        #expect(snap.spentTodayDollars == 4.5)
        #expect(snap.breakdown.first?.label == "t3-work")
        #expect((snap.runwayDays ?? 0) > 90)
    }

    @Test func decodesAnthropicAdminCostReportWithLedgerRunway() throws {
        let source = SourceConfig(id: "anth", kind: .cloudCredits, name: "Anthropic", options: ["provider": "anthropic"])
        let client = CreditClient(source: source, apiKey: "sk-ant-admin")
        let ledger = [CreditLedgerEntry(sourceID: "anth", timestamp: date("2026-12-01T00:00:00Z"), amountDollars: 100.0, note: "Dec top-up")]
        let costJSON = Data("""
        {
          "data": [
            {
              "starting_at": "2026-12-04T00:00:00Z",
              "results": [
                {"amount": "1500", "description": "Claude Opus"},
                {"amount": "500", "description": "Claude Sonnet"}
              ]
            },
            {
              "starting_at": "2026-12-05T00:00:00Z",
              "results": [
                {"amount": "2000", "description": "Claude Opus"}
              ]
            }
          ]
        }
        """.utf8)

        let snap = try client.decodeAnthropicCostReport(costJSON, now: now, ledger: ledger)
        #expect(snap.provider == .anthropic)
        #expect(abs(snap.spent30dDollars - 40.0) < 1e-6)
        #expect(abs(snap.spentTodayDollars - 20.0) < 1e-6)
        // $100 ledger - $40 spent = $60 remaining; ~$20/day burn => ~3 days runway
        #expect(abs((snap.remainingDollars ?? 0) - 60.0) < 1e-6)
        #expect(abs((snap.runwayDays ?? 0) - 3.0) < 0.2)
        #expect(snap.breakdown.first?.label == "Claude Opus")
    }

    @Test func decodesOpenAICostsAndGenericOpenCodeCredits() throws {
        let openAISource = SourceConfig(id: "oai", kind: .cloudCredits, name: "OpenAI", options: ["provider": "openai"])
        let openAIClient = CreditClient(source: openAISource, apiKey: "sk-admin")
        let oaiJSON = Data("""
        {
          "data": [
            {"start_time": 1796342400, "results": [{"amount": {"value": 12.5}, "line_item": "gpt-5-codex"}]},
            {"start_time": 1796428800, "results": [{"amount": {"value": 7.5}, "line_item": "gpt-5-codex"}]}
          ]
        }
        """.utf8)
        let oaiSnap = try openAIClient.decodeOpenAICosts(oaiJSON, now: now, ledger: [
            CreditLedgerEntry(sourceID: "oai", timestamp: date("2026-12-01T00:00:00Z"), amountDollars: 80.0),
        ])
        #expect(oaiSnap.provider == .openAI)
        #expect(abs(oaiSnap.spent30dDollars - 20.0) < 1e-6)
        #expect(abs((oaiSnap.remainingDollars ?? 0) - 60.0) < 1e-6)

        let openCodeSource = SourceConfig(id: "oc", kind: .cloudCredits, name: "OpenCode Zen", options: ["provider": "opencode"])
        let openCodeClient = CreditClient(source: openCodeSource, apiKey: "oc-key")
        let ocJSON = Data("""
        {
          "remaining": 48.0,
          "total_purchased": 100.0,
          "spent_today": 4.0,
          "daily": [
            {"date": "2026-12-03", "dollars": 6.0},
            {"date": "2026-12-04", "dollars": 6.0},
            {"date": "2026-12-05", "dollars": 4.0}
          ],
          "breakdown": [
            {"category": "task", "label": "code-review", "dollars": 10.0},
            {"category": "task", "label": "refactor", "dollars": 6.0}
          ]
        }
        """.utf8)
        let ocSnap = try openCodeClient.decodeGenericCredits(ocJSON, now: now)
        #expect(ocSnap.provider == .openCode)
        #expect(abs((ocSnap.remainingDollars ?? 0) - 48.0) < 1e-6)
        #expect(ocSnap.breakdown.count == 2)
        #expect((ocSnap.runwayDays ?? 0) > 7 && (ocSnap.runwayDays ?? 0) < 11)
    }

    @Test func persistsAndDeletesCreditLedgerInHistoryStore() throws {
        let store = try HistoryStore(file: nil)
        let entry = CreditLedgerEntry(id: "topup-1", sourceID: "google", timestamp: now, amountDollars: 150.0, note: "Gemini prepaid")
        try store.addCreditLedgerEntry(entry)
        let loaded = try store.creditLedger(for: "google")
        #expect(loaded == [entry])

        try store.deleteCreditLedgerEntry(id: "topup-1")
        #expect(try store.creditLedger(for: "google").isEmpty)
    }

    @Test func creditProviderMetadataKeychainAndLedgerOnlyFetch() async throws {
        let providers: [CreditProvider] = [.anthropic, .openAI, .google, .openCode, .openRouter, .claude, .other("custom")]
        for provider in providers {
            let encoded = try JSONEncoder().encode(provider)
            let decoded = try JSONDecoder().decode(CreditProvider.self, from: encoded)
            #expect(decoded == provider)
            #expect(!provider.displayName.isEmpty)
        }
        #expect(CreditProvider(rawValue: "zen") == .openCode)
        #expect(CreditProvider(rawValue: "gemini") == .google)

        let item = KeychainItem.secret(for: "openrouter", key: "token")
        #expect(item.account == "source:openrouter:token")

        let source = SourceConfig(id: "google", kind: .cloudCredits, options: ["provider": "google"])
        #expect(source.displayName == "Google")
        #expect(SourceConfig(id: "m", kind: .machine).displayName == "Machine")
        #expect(SourceConfig(id: "a", kind: .antigravity).displayName == "Antigravity")
        #expect(SourceConfig(id: "h", kind: .cliProxy).displayName == "CLIProxy Hub")

        let client = CreditClient(source: source, apiKey: nil)
        let snap = try await client.fetch(now: now, ledger: [
            CreditLedgerEntry(sourceID: "google", timestamp: now, amountDollars: 75.0, note: "Initial"),
        ])
        #expect(snap.remainingDollars == 75.0)
        #expect(snap.totalPurchasedDollars == 75.0)
    }
}
