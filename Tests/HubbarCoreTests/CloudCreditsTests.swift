import Foundation
import Testing
@testable import HubbarCore

struct CloudCreditsTests {
    let now = date("2026-12-05T12:00:00Z")

    /// Reads a credits source whose provider answers with `answers`, by the last part of the path.
    /// Anything else is not found.
    private func fetch(
        _ provider: String, key: String? = "key", at url: String? = "https://stub.test", ledger: [CreditLedgerEntry] = [], answers: [String: String]
    ) async throws -> CreditSnapshot {
        let web = FakeWeb()
        web.answer("stub.test") { request in
            let page = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "page" }?.value
            let name = request.url!.lastPathComponent + (page.map { "?\($0)" } ?? "")
            return answers[name].map { (200, Data($0.utf8)) } ?? (404, Data())
        }
        let source = SourceConfig(id: provider, kind: .cloudCredits, options: ["provider": provider].merging(url.map { ["url": $0] } ?? [:]) { $1 })
        return try await CreditClient(source: source, apiKey: key, transport: web.transport).fetch(now: now, ledger: ledger)
    }

    @Test func openRouterReportsItsBalanceAndTheKeysUse() async throws {
        let credits = #"{"data":{"total_credits":200.0,"total_usage":55.5}}"#
        let snap = try await fetch("openrouter", answers: [
            "credits": credits, "key": #"{"data":{"label":"t3-work","usage":55.5,"usage_daily":4.5,"usage_monthly":45.0}}"#,
        ])
        #expect(snap.provider == .openRouter)
        #expect(snap.remainingDollars == 144.5)
        #expect(snap.totalPurchasedDollars == 200)
        #expect(snap.spentTodayDollars == 4.5 && snap.spent30dDollars == 45)
        #expect(snap.breakdown.first?.label == "t3-work")
        #expect(snap.dailyBurnRate == 1.5)
        #expect(abs((snap.runwayDays ?? 0) - 144.5 / 1.5) < 1e-6)

        // Without the key's use there is a balance, and use since the account began is no daily burn.
        let bare = try await fetch("openrouter", answers: ["credits": credits])
        #expect(bare.remainingDollars == 144.5)
        #expect(bare.dailyBurnRate == nil && bare.runwayDays == nil)
        await #expect(throws: HubError.unauthorized) { try await fetch("openrouter", key: " ", answers: ["credits": credits]) }
    }

    @Test func anthropicCostsCountAgainstTheLedger() async throws {
        let ledger = [CreditLedgerEntry(sourceID: "anth", timestamp: date("2026-12-01T00:00:00Z"), amountDollars: 100.0, note: "Dec top-up")]
        let costJSON = """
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
        """

        let snap = try await fetch("anthropic", ledger: ledger, answers: ["cost_report": costJSON])
        #expect(snap.provider == .anthropic)
        #expect(abs(snap.spent30dDollars - 40.0) < 1e-6)
        #expect(abs(snap.spentTodayDollars - 20.0) < 1e-6)
        // $100 ledger - $40 spent = $60 remaining; ~$20/day burn => ~3 days runway
        #expect(abs((snap.remainingDollars ?? 0) - 60.0) < 1e-6)
        #expect(abs((snap.runwayDays ?? 0) - 3.0) < 0.2)
        #expect(snap.breakdown.first?.label == "Claude Opus")
    }

    @Test func openAICostsAndAPlainSummaryAreRead() async throws {
        let oaiJSON = """
        {
          "data": [
            {"start_time": 1796342400, "results": [{"amount": {"value": 12.5}, "line_item": "gpt-5-codex"}]},
            {"start_time": 1796428800, "results": [{"amount": {"value": 7.5}, "line_item": "gpt-5-codex"}]}
          ]
        }
        """
        let topUp = CreditLedgerEntry(sourceID: "oai", timestamp: date("2026-12-01T00:00:00Z"), amountDollars: 80.0)
        let oaiSnap = try await fetch("openai", ledger: [topUp], answers: ["costs": oaiJSON])
        #expect(oaiSnap.provider == .openAI)
        #expect(abs(oaiSnap.spent30dDollars - 20.0) < 1e-6)
        #expect(abs((oaiSnap.remainingDollars ?? 0) - 60.0) < 1e-6)

        let ocJSON = """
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
        """
        let ocSnap = try await fetch("opencode", at: "https://stub.test/zen", answers: ["zen": ocJSON])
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

    @Test func creditProviderMetadataAndLedgerOnlyFetch() async throws {
        let providers: [CreditProvider] = [.anthropic, .openAI, .google, .openCode, .openRouter, .claude, .other("custom")]
        for provider in providers {
            let encoded = try JSONEncoder().encode(provider)
            let decoded = try JSONDecoder().decode(CreditProvider.self, from: encoded)
            #expect(decoded == provider)
            #expect(!provider.displayName.isEmpty)
        }
        #expect(CreditProvider(rawValue: "zen") == .openCode)
        #expect(CreditProvider(rawValue: "gemini") == .google)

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

    @Test func onlySpendSinceTheFirstTopUpCountsAndOldDaysAreNotToday() async throws {
        // Timestamps with a fraction keep their day.
        let costs = #"{"data":[{"starting_at":"2026-12-03T00:00:00.000Z","results":[{"amount":"1000","description":"Opus"}]},{"starting_at":"2026-12-05T00:00:00.000Z","results":[{"amount":"500","description":"Opus"}]}]}"#
        let topUp = CreditLedgerEntry(sourceID: "anthropic", timestamp: date("2026-12-04T12:00:00Z"), amountDollars: 50, note: "Top up")
        let snap = try await fetch("anthropic", ledger: [topUp], answers: ["cost_report": costs])
        #expect(snap.spentTodayDollars == 5)
        // The $10 of 3 December came before the top-up.
        #expect(snap.remainingDollars == 45)

        let old = try await fetch("opencode", at: "https://stub.test/zen", answers: ["zen": #"{"remaining": 30.0, "daily": [{"date": "2026-12-04", "dollars": 9.5}]}"#])
        #expect(old.spentTodayDollars == 0)
        #expect(old.dailySpend.map(\.start) == [date("2026-12-04T00:00:00Z")])
    }

    @Test func prunesExpiredMachineSamplesInHistoryStore() throws {
        let store = try HistoryStore(file: nil)
        let old = MachineSample(observedAt: now.addingTimeInterval(-10 * 86_400), cpuPercent: 10, memoryUsedBytes: 1, memoryTotalBytes: 2, load1m: 0.5)
        let fresh = MachineSample(observedAt: now.addingTimeInterval(-60), cpuPercent: 45, memoryUsedBytes: 1, memoryTotalBytes: 2, load1m: 1.5)
        try store.recordMachineSamples([old, fresh], machineID: "mac-studio")
        try store.pruneMachineSamples(olderThan: now.addingTimeInterval(-7 * 86_400))
        let loaded = try store.machineSamples(machineID: "mac-studio", since: now.addingTimeInterval(-30 * 86_400))
        #expect(loaded == [fresh])
    }

    @Test func reportsAreFollowedPageByPage() async throws {
        let anthropic = try await fetch("anthropic", answers: [
            "cost_report": #"{"data":[{"starting_at":"2026-12-04T00:00:00Z","results":[{"amount":"600","description":"Opus"}]}],"has_more":true,"next_page":"p2"}"#,
            "cost_report?p2": #"{"data":[{"starting_at":"2026-12-05T00:00:00Z","results":[{"amount":"400","description":"Opus"}]}],"has_more":false}"#,
        ])
        #expect(anthropic.dailySpend.map(\.dollars) == [6, 4])
        #expect(anthropic.breakdown == [CreditBreakdownItem(category: .model, label: "Opus", dollars: 10)])

        let openAI = try await fetch("openai", answers: [
            "costs": #"{"data":[{"start_time":1796342400,"results":[{"amount":{"value":7.5},"line_item":"gpt-5"}]}],"has_more":true,"next_page":"p2"}"#,
            "costs?p2": #"{"data":[{"start_time":1796428800,"results":[{"amount":{"value":2.5},"line_item":"gpt-5"}]}],"has_more":false}"#,
        ])
        #expect(openAI.dailySpend.map(\.dollars) == [7.5, 2.5])
        #expect(openAI.spent30dDollars == 10)
    }

    /// Lines per kind of token count under their model.
    @Test func anthropicLinesCountUnderTheirModel() async throws {
        let report = """
        {"data": [{"starting_at": "2026-12-05T00:00:00Z", "results": [
          {"amount": "646.1155", "description": "Claude Opus 5.5 - Input Tokens, Cache Write", "model": "claude-opus-5-5"},
          {"amount": "80.294", "description": "Claude Opus 5.5 - Output Tokens", "model": "claude-opus-5-5"},
          {"amount": "150.0", "description": "Claude Haiku 5.5 - Input Tokens", "model": "claude-haiku-5-5"}
        ]}]}
        """
        let snap = try await fetch("anthropic", key: "sk-ant-admin01-test", answers: ["cost_report": report])
        #expect(snap.breakdown.map(\.label) == ["Claude Opus 5.5", "Claude Haiku 5.5"])
        #expect(abs((snap.breakdown.first?.dollars ?? 0) - 7.264095) < 1e-4)
    }

    @Test func aLineWithoutADescriptionCountsUnderWhatIsKnown() async throws {
        let snap = try await fetch("anthropic", answers: ["cost_report": #"{"data":[{"starting_at":"2026-12-05T00:00:00Z","results":[{"amount":"300","model":"claude-opus-5-5"},{"amount":"200","workspace_id":"w1"},{"amount":"100"}]}]}"#])
        #expect(snap.breakdown.map(\.label) == ["claude-opus-5-5", "w1", "API Usage"])
    }

    @Test func anAnswerThatIsNotCreditsIsRefused() async throws {
        do {
            _ = try await fetch("openai", answers: ["costs": "<html>"])
            Issue.record("Read credits from a web page")
        } catch HubError.malformed {}
    }

    @Test func aRefusalUsesTheProvidersOwnWords() async throws {
        let problem = try #require(CreditClient.anthropicKeyProblem("sk-ant-api03-example"))
        #expect(problem.contains("sk-ant-admin"))
        #expect(CreditClient.anthropicKeyProblem("sk-ant-admin01-example") == nil)
        await #expect(throws: HubError.provider(status: 401, message: problem)) {
            try await fetch("anthropic", key: "sk-ant-api03-example", answers: [:])
        }

        let answers: [(Int, String, HubError)] = [
            (401, #"{"type":"error","error":{"type":"authentication_error","message":"The Admin API requires an Admin API key."}}"#, .provider(status: 401, message: "The Admin API requires an Admin API key.")),
            (429, #"{"message":"Quota exceeded"}"#, .provider(status: 429, message: "Quota exceeded")),
            (401, "", .unauthorized), (403, "not-json", .unauthorized), (500, "{}", .http(status: 500)),
        ]
        for (status, body, error) in answers {
            let web = FakeWeb()
            web.answer("stub.test") { _ in (status, Data(body.utf8)) }
            let source = SourceConfig(id: "oc", kind: .cloudCredits, options: ["provider": "opencode", "url": "https://stub.test"])
            await #expect(throws: error) { try await CreditClient(source: source, apiKey: "k", transport: web.transport).fetch(now: now) }
        }
    }
}
