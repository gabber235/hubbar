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

    @Test func handlesFractionalTimestampsLedgerAnchorsOpenRouterWithoutKeyAndOldGenericDays() throws {
        // Fractional ISO8601 timestamps in Anthropic cost reports keep their real calendar day.
        let anthropic = CreditClient(source: SourceConfig(id: "ant", kind: .cloudCredits, options: ["provider": "anthropic"]), apiKey: "k")
        let fracJSON = Data("""
        {
          "data": [
            {"starting_at": "2026-12-03T00:00:00.000Z", "results": [{"amount": "1000", "description": "Opus"}]},
            {"starting_at": "2026-12-05T00:00:00.000Z", "results": [{"amount": "500", "description": "Opus"}]}
          ]
        }
        """.utf8)
        let topUpOnDec4 = CreditLedgerEntry(sourceID: "ant", timestamp: date("2026-12-04T12:00:00Z"), amountDollars: 50.0, note: "Top up")
        let antSnap = try anthropic.decodeAnthropicCostReport(fracJSON, now: now, ledger: [topUpOnDec4])
        #expect(abs(antSnap.spentTodayDollars - 5.0) < 1e-6)
        // Pre-top-up spend ($10 on Dec 3) is NOT subtracted from the Dec 4 top-up; only $5 on Dec 5 is.
        #expect(abs((antSnap.remainingDollars ?? 0) - 45.0) < 1e-6)

        // OpenRouter without /key response reports remaining balance but does not divide lifetime usage by 30.
        let orClient = CreditClient(source: SourceConfig(id: "or", kind: .cloudCredits, options: ["provider": "openrouter"]), apiKey: "k")
        let orCredits = Data(#"{"data":{"total_credits":200.0,"total_usage":150.0}}"#.utf8)
        let orSnap = try orClient.decodeOpenRouter(creditsData: orCredits, keyData: nil, now: now)
        #expect(abs((orSnap.remainingDollars ?? 0) - 50.0) < 1e-6)
        #expect(orSnap.dailyBurnRate == nil)
        #expect(orSnap.runwayDays == nil)

        // Generic credits does not misreport yesterday's spend as today's spend.
        let generic = CreditClient(source: SourceConfig(id: "g", kind: .cloudCredits, options: ["provider": "opencode"]), apiKey: nil)
        let oldJSON = Data("""
        {"remaining": 30.0, "daily": [{"date": "2026-12-04", "dollars": 9.5}]}
        """.utf8)
        let genSnap = try generic.decodeGenericCredits(oldJSON, now: now)
        #expect(genSnap.spentTodayDollars == 0.0)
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

    @Test func fetchesOpenRouterAnthropicOpenAIAndGenericWithPagination() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CreditStubURLProtocol.self]
        let session = URLSession(configuration: config)

        CreditStubURLProtocol.setHandler { request in
            let url = request.url!
            let path = url.path
            let query = url.query ?? ""
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!

            if path.hasSuffix("/credits") {
                return (Data(#"{"data":{"total_credits":100.0,"total_usage":40.0}}"#.utf8), resp)
            }
            if path.hasSuffix("/key") {
                return (Data(#"{"data":{"label":"prod","usage":40.0,"usage_daily":3.0,"usage_monthly":30.0}}"#.utf8), resp)
            }
            if path.hasSuffix("/cost_report") {
                if query.contains("page=p2") {
                    return (Data(#"{"data":[{"starting_at":"2026-12-05T00:00:00Z","results":[{"amount":"400","description":"Opus"}]}],"has_more":false}"#.utf8), resp)
                }
                return (Data(#"{"data":[{"starting_at":"2026-12-04T00:00:00Z","results":[{"amount":"600","description":"Opus"}]}],"has_more":true,"next_page":"p2"}"#.utf8), resp)
            }
            if path.hasSuffix("/costs") {
                if query.contains("page=p2") {
                    return (Data(#"{"data":[{"start_time":1796428800,"results":[{"amount":{"value":2.5},"line_item":"gpt-5"}]}],"has_more":false}"#.utf8), resp)
                }
                return (Data(#"{"data":[{"start_time":1796342400,"results":[{"amount":{"value":7.5},"line_item":"gpt-5"}]}],"has_more":true,"next_page":"p2"}"#.utf8), resp)
            }
            if path.hasSuffix("/generic-401") {
                let unauth = HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!
                return (Data(), unauth)
            }
            return (Data(#"{"remaining":25.0,"spent_today":2.0,"daily":[{"date":"2026-12-05","dollars":2.0}]}"#.utf8), resp)
        }

        // OpenRouter fetch
        let orClient = CreditClient(
            source: SourceConfig(id: "or", kind: .cloudCredits, options: ["provider": "openrouter", "url": "https://stub.test/v1"]),
            apiKey: "or-key",
            session: session
        )
        let orSnap = try await orClient.fetch(now: now)
        #expect(abs((orSnap.remainingDollars ?? 0) - 60.0) < 1e-6)
        #expect(abs(orSnap.spent30dDollars - 30.0) < 1e-6)

        // Anthropic 2-page pagination fetch
        let antClient = CreditClient(
            source: SourceConfig(id: "ant", kind: .cloudCredits, options: ["provider": "anthropic", "url": "https://stub.test"]),
            apiKey: "ant-key",
            session: session
        )
        let antSnap = try await antClient.fetch(now: now)
        #expect(antSnap.dailySpend.count == 2)
        #expect(abs(antSnap.spent30dDollars - 10.0) < 1e-6)

        // OpenAI 2-page pagination fetch
        let oaClient = CreditClient(
            source: SourceConfig(id: "oa", kind: .cloudCredits, options: ["provider": "openai", "url": "https://stub.test"]),
            apiKey: "oa-key",
            session: session
        )
        let oaSnap = try await oaClient.fetch(now: now)
        #expect(oaSnap.dailySpend.count == 2)
        #expect(abs(oaSnap.spent30dDollars - 10.0) < 1e-6)

        // Generic endpoint + unauthorized check
        let genClient = CreditClient(
            source: SourceConfig(id: "oc", kind: .cloudCredits, options: ["provider": "opencode", "url": "https://stub.test/generic"]),
            apiKey: "oc-key",
            session: session
        )
        let genSnap = try await genClient.fetch(now: now)
        #expect(abs((genSnap.remainingDollars ?? 0) - 25.0) < 1e-6)

        let unauthClient = CreditClient(
            source: SourceConfig(id: "oc401", kind: .cloudCredits, options: ["provider": "opencode", "url": "https://stub.test/generic-401"]),
            apiKey: "bad",
            session: session
        )
        await #expect(throws: HubError.unauthorized) {
            _ = try await unauthClient.fetch(now: now)
        }
    }
}

private final class CreditStubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: (@Sendable (URLRequest) throws -> (Data, HTTPURLResponse))?

    static func setHandler(_ newHandler: @escaping @Sendable (URLRequest) throws -> (Data, HTTPURLResponse)) {
        lock.lock()
        handler = newHandler
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let current = Self.handler
        Self.lock.unlock()
        guard let current else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        do {
            let (data, response) = try current(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
