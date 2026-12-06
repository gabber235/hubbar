import Foundation

/// Polls prepaid credit balances, daily spend history, and key/model/workspace breakdowns across
/// OpenRouter, Anthropic Admin API, OpenAI Organization Costs API, OpenCode, Google, and Claude.
public struct CreditClient: Sendable {
    public let source: SourceConfig
    public let provider: CreditProvider
    public let apiKey: String?
    private let session: URLSession

    public init(source: SourceConfig, apiKey: String?, session: URLSession = .shared) {
        self.source = source
        self.provider = CreditProvider(rawValue: source.options["provider"] ?? source.id)
        self.apiKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
    }

    /// Fetches a live `CreditSnapshot`, combining upstream API responses with any manual credit
    /// top-up ledger entries stored locally in Hubbar.
    public func fetch(now: Date = Date(), ledger: [CreditLedgerEntry] = []) async throws -> CreditSnapshot {
        switch provider {
        case .openRouter:
            return try await fetchOpenRouter(now: now, ledger: ledger)
        case .anthropic:
            return try await fetchAnthropic(now: now, ledger: ledger)
        case .openAI:
            return try await fetchOpenAI(now: now, ledger: ledger)
        case .openCode, .google, .claude, .other:
            return try await fetchGenericOrLedger(now: now, ledger: ledger)
        }
    }

    // MARK: OpenRouter (/api/v1/credits + /api/v1/key)

    private func fetchOpenRouter(now: Date, ledger: [CreditLedgerEntry]) async throws -> CreditSnapshot {
        guard let apiKey, !apiKey.isEmpty else { throw HubError.unauthorized }
        let base = source.url ?? URL(string: "https://openrouter.ai/api/v1")!

        var creditsReq = URLRequest(url: base.appending(path: "credits"))
        creditsReq.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        creditsReq.timeoutInterval = 12
        let (creditsData, creditsResp) = try await send(creditsReq)
        try checkHTTP(creditsResp, data: creditsData)

        var keyData: Data?
        var keyReq = URLRequest(url: base.appending(path: "key"))
        keyReq.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        keyReq.timeoutInterval = 12
        if let (data, resp) = try? await send(keyReq), (200 ..< 300).contains(resp.statusCode) {
            keyData = data
        }
        return try decodeOpenRouter(creditsData: creditsData, keyData: keyData, now: now, ledger: ledger)
    }

    public func decodeOpenRouter(creditsData: Data, keyData: Data?, now: Date, ledger: [CreditLedgerEntry] = []) throws -> CreditSnapshot {
        let creditsWire = try decodeJSON(OpenRouterCreditsWire.self, from: creditsData)
        let total = creditsWire.data.totalCredits
        let used = creditsWire.data.totalUsage
        let remaining = max(0, total - used)

        var spentToday = 0.0
        var spent30d = 0.0
        var breakdown: [CreditBreakdownItem] = []
        if let keyData, let keyWire = try? decodeJSON(OpenRouterKeyWire.self, from: keyData) {
            spentToday = keyWire.data.usageDaily ?? 0
            // Only use monthly usage for 30-day burn; never divide lifetime total_usage by 30.
            spent30d = keyWire.data.usageMonthly ?? 0
            let label = keyWire.data.label?.isEmpty == false ? keyWire.data.label! : "Active Key"
            breakdown.append(CreditBreakdownItem(category: .apiKey, label: label, dollars: keyWire.data.usage ?? spent30d))
        }

        let daily: [CreditDaySpend] = spentToday > 0
            ? [CreditDaySpend(start: Calendar(identifier: .gregorian).startOfDay(for: now), dollars: spentToday)]
            : []
        let avgDaily = spent30d > 0 ? spent30d / 30.0 : nil
        let runway = avgDaily.flatMap { $0 > 1e-6 ? remaining / $0 : nil }
        return CreditSnapshot(
            sourceID: source.id,
            provider: .openRouter,
            name: source.displayName,
            observedAt: now,
            remainingDollars: remaining,
            totalPurchasedDollars: total,
            spentTodayDollars: spentToday,
            spent30dDollars: spent30d,
            dailySpend: daily,
            breakdown: breakdown,
            dailyBurnRate: avgDaily,
            runwayDays: runway,
            runsOutAt: runway.map { now.addingTimeInterval($0 * 86_400) }
        )
    }

    // MARK: Anthropic Admin Cost Report (/v1/organizations/cost_report)

    private func fetchAnthropic(now: Date, ledger: [CreditLedgerEntry]) async throws -> CreditSnapshot {
        guard let apiKey, !apiKey.isEmpty else {
            return ledgerOnlySnapshot(now: now, ledger: ledger)
        }
        if let keyProblem = Self.anthropicKeyProblem(apiKey) {
            throw HubError.provider(status: 401, message: keyProblem)
        }
        let base = source.url ?? URL(string: "https://api.anthropic.com")!
        let start = Calendar.utc.startOfDay(for: now.addingTimeInterval(-30 * 86_400))
        // Anthropic's ending_at is exclusive; advancing to tomorrow's UTC midnight includes today.
        let end = Calendar.utc.startOfDay(for: now).addingTimeInterval(86_400)
        let iso = ISO8601DateFormatter()

        var allBuckets: [AnthropicCostWire.Bucket] = []
        var pageToken: String?
        for _ in 0 ..< 10 {
            guard var components = URLComponents(url: base.appending(path: "v1/organizations/cost_report"), resolvingAgainstBaseURL: false) else {
                throw SourceError.malformed("Invalid Anthropic API URL")
            }
            var items = [
                URLQueryItem(name: "starting_at", value: iso.string(from: start)),
                URLQueryItem(name: "ending_at", value: iso.string(from: end)),
                URLQueryItem(name: "bucket_width", value: "1d"),
                URLQueryItem(name: "limit", value: "31"),
                URLQueryItem(name: "group_by[]", value: "description"),
            ]
            if let pageToken, !pageToken.isEmpty {
                items.append(URLQueryItem(name: "page", value: pageToken))
            }
            components.queryItems = items
            guard let url = components.url else {
                throw SourceError.malformed("Invalid Anthropic API URL")
            }
            var req = URLRequest(url: url)
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            req.timeoutInterval = 15
            let (data, resp) = try await send(req)
            try checkHTTP(resp, data: data)
            let wire = try decodeJSON(AnthropicCostWire.self, from: data)
            allBuckets.append(contentsOf: wire.data)
            if wire.hasMore == true, let next = wire.nextPage, !next.isEmpty {
                pageToken = next
            } else {
                break
            }
        }
        return buildAnthropicSnapshot(buckets: allBuckets, now: now, ledger: ledger)
    }

    /// Groups Anthropic per-token line items (such as "Claude Opus 5.5 - Input Tokens, Cache Write")
    /// under their model label ("Claude Opus 5.5") so the breakdown stays readable.
    private static func anthropicBreakdownLabel(_ item: AnthropicCostWire.Item) -> String {
        if let description = item.description?.trimmingCharacters(in: .whitespacesAndNewlines), !description.isEmpty {
            if let range = description.range(of: " - ") {
                let prefix = String(description[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                if !prefix.isEmpty { return prefix }
            }
            return description
        }
        return item.model ?? item.workspaceID ?? "API Usage"
    }

    /// Returns a human-readable error if `apiKey` is a standard Anthropic inference key (`sk-ant-api...`)
    /// rather than an Admin API key (`sk-ant-admin...`), which `/v1/organizations/cost_report` requires.
    public static func anthropicKeyProblem(_ apiKey: String) -> String? {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("sk-ant-api") {
            return "Anthropic Cost Reports require an Admin API key (sk-ant-admin...) from Anthropic Console (Organization > Admin Keys). Standard sk-ant-api keys cannot read billing or cost data."
        }
        return nil
    }

    public func decodeAnthropicCostReport(_ data: Data, now: Date, ledger: [CreditLedgerEntry] = []) throws -> CreditSnapshot {
        let wire = try decodeJSON(AnthropicCostWire.self, from: data)
        return buildAnthropicSnapshot(buckets: wire.data, now: now, ledger: ledger)
    }

    private func buildAnthropicSnapshot(buckets: [AnthropicCostWire.Bucket], now: Date, ledger: [CreditLedgerEntry]) -> CreditSnapshot {
        var daily: [CreditDaySpend] = []
        var byDesc: [String: Double] = [:]
        var spentToday = 0.0
        var total30d = 0.0
        let todayStart = Calendar.utc.startOfDay(for: now)

        for bucket in buckets {
            guard let bucketDate = parseTimestamp(bucket.startingAt) else { continue }
            var dayTotal = 0.0
            for item in bucket.results {
                // Anthropic returns USD amounts in cents as decimal string.
                let dollars = (Double(item.amount) ?? 0) / 100.0
                dayTotal += dollars
                let key = Self.anthropicBreakdownLabel(item)
                byDesc[key, default: 0] += dollars
            }
            daily.append(CreditDaySpend(start: bucketDate, dollars: dayTotal))
            total30d += dayTotal
            if bucketDate >= todayStart { spentToday += dayTotal }
        }

        daily.sort { $0.start < $1.start }
        let breakdown = byDesc
            .map { CreditBreakdownItem(category: .model, label: $0.key, dollars: $0.value) }
            .sorted { $0.dollars > $1.dollars }
        let forecast = CreditForecaster.evaluate(
            reportedRemaining: nil,
            reportedTotalPurchased: nil,
            ledger: ledger,
            dailySpend: daily,
            spentSinceLedger: total30d,
            now: now
        )
        return CreditSnapshot(
            sourceID: source.id,
            provider: .anthropic,
            name: source.displayName,
            observedAt: now,
            remainingDollars: forecast.remainingDollars,
            totalPurchasedDollars: forecast.totalPurchasedDollars,
            spentTodayDollars: spentToday,
            spent30dDollars: total30d,
            dailySpend: daily,
            breakdown: breakdown,
            dailyBurnRate: forecast.dailyBurnRate,
            runwayDays: forecast.runwayDays,
            runsOutAt: forecast.runsOutAt
        )
    }

    // MARK: OpenAI Organization Costs (/v1/organization/costs)

    private func fetchOpenAI(now: Date, ledger: [CreditLedgerEntry]) async throws -> CreditSnapshot {
        guard let apiKey, !apiKey.isEmpty else {
            return ledgerOnlySnapshot(now: now, ledger: ledger)
        }
        let base = source.url ?? URL(string: "https://api.openai.com")!
        let start = Int(now.addingTimeInterval(-30 * 86_400).timeIntervalSince1970)

        var allBuckets: [OpenAICostsWire.Bucket] = []
        var pageToken: String?
        for _ in 0 ..< 10 {
            guard var components = URLComponents(url: base.appending(path: "v1/organization/costs"), resolvingAgainstBaseURL: false) else {
                throw SourceError.malformed("Invalid OpenAI API URL")
            }
            var items = [
                URLQueryItem(name: "start_time", value: String(start)),
                URLQueryItem(name: "bucket_width", value: "1d"),
                URLQueryItem(name: "limit", value: "31"),
                URLQueryItem(name: "group_by", value: "line_item"),
            ]
            if let pageToken, !pageToken.isEmpty {
                items.append(URLQueryItem(name: "page", value: pageToken))
            }
            components.queryItems = items
            guard let url = components.url else {
                throw SourceError.malformed("Invalid OpenAI API URL")
            }
            var req = URLRequest(url: url)
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            req.timeoutInterval = 15
            let (data, resp) = try await send(req)
            try checkHTTP(resp, data: data)
            let wire = try decodeJSON(OpenAICostsWire.self, from: data)
            allBuckets.append(contentsOf: wire.data)
            if wire.hasMore == true, let next = wire.nextPage, !next.isEmpty {
                pageToken = next
            } else {
                break
            }
        }
        return buildOpenAISnapshot(buckets: allBuckets, now: now, ledger: ledger)
    }

    public func decodeOpenAICosts(_ data: Data, now: Date, ledger: [CreditLedgerEntry] = []) throws -> CreditSnapshot {
        let wire = try decodeJSON(OpenAICostsWire.self, from: data)
        return buildOpenAISnapshot(buckets: wire.data, now: now, ledger: ledger)
    }

    private func buildOpenAISnapshot(buckets: [OpenAICostsWire.Bucket], now: Date, ledger: [CreditLedgerEntry]) -> CreditSnapshot {
        var daily: [CreditDaySpend] = []
        var byLineItem: [String: Double] = [:]
        var spentToday = 0.0
        var total30d = 0.0
        let todayStart = Calendar.utc.startOfDay(for: now)

        for bucket in buckets {
            let bucketDate = Date(timeIntervalSince1970: bucket.startTime)
            var dayTotal = 0.0
            for result in bucket.results {
                let dollars = result.amount.value
                dayTotal += dollars
                let key = result.lineItem ?? result.projectID ?? "API Usage"
                byLineItem[key, default: 0] += dollars
            }
            daily.append(CreditDaySpend(start: bucketDate, dollars: dayTotal))
            total30d += dayTotal
            if bucketDate >= todayStart { spentToday += dayTotal }
        }

        daily.sort { $0.start < $1.start }
        let breakdown = byLineItem
            .map { CreditBreakdownItem(category: .model, label: $0.key, dollars: $0.value) }
            .sorted { $0.dollars > $1.dollars }
        let forecast = CreditForecaster.evaluate(
            reportedRemaining: nil,
            reportedTotalPurchased: nil,
            ledger: ledger,
            dailySpend: daily,
            spentSinceLedger: total30d,
            now: now
        )
        return CreditSnapshot(
            sourceID: source.id,
            provider: .openAI,
            name: source.displayName,
            observedAt: now,
            remainingDollars: forecast.remainingDollars,
            totalPurchasedDollars: forecast.totalPurchasedDollars,
            spentTodayDollars: spentToday,
            spent30dDollars: total30d,
            dailySpend: daily,
            breakdown: breakdown,
            dailyBurnRate: forecast.dailyBurnRate,
            runwayDays: forecast.runwayDays,
            runsOutAt: forecast.runsOutAt
        )
    }

    // MARK: OpenCode / Google / Claude / Custom Endpoint + Local Ledger

    private func fetchGenericOrLedger(now: Date, ledger: [CreditLedgerEntry]) async throws -> CreditSnapshot {
        guard let url = source.url else {
            return ledgerOnlySnapshot(now: now, ledger: ledger)
        }
        var req = URLRequest(url: url)
        if let apiKey, !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        req.timeoutInterval = 12
        let (data, resp) = try await send(req)
        try checkHTTP(resp, data: data)
        return try decodeGenericCredits(data, now: now, ledger: ledger)
    }

    /// Parses a flexible JSON credit summary (used for OpenCode Zen, Google Cloud Billing exports,
    /// Claude extra usage, or any custom credit endpoint).
    public func decodeGenericCredits(_ data: Data, now: Date, ledger: [CreditLedgerEntry] = []) throws -> CreditSnapshot {
        let wire = try decodeJSON(GenericCreditsWire.self, from: data)
        let daily: [CreditDaySpend] = (wire.daily ?? []).compactMap { entry in
            guard let d = parseTimestamp(entry.date) ?? Self.dayDate(entry.date) else { return nil }
            return CreditDaySpend(start: d, dollars: entry.dollars)
        }.sorted { $0.start < $1.start }

        let breakdown: [CreditBreakdownItem] = (wire.breakdown ?? []).map {
            CreditBreakdownItem(category: CreditBreakdownItem.Category(rawValue: $0.category ?? "task") ?? .task, label: $0.label, dollars: $0.dollars)
        }.sorted { $0.dollars > $1.dollars }

        let spent30d = wire.spent30d ?? wire.totalUsage ?? daily.reduce(0) { $0 + $1.dollars }
        let todayEntry = daily.last.flatMap { Calendar.utc.isDate($0.start, inSameDayAs: now) ? $0.dollars : nil }
        let spentToday = wire.spentToday ?? todayEntry ?? 0
        let reportedRemaining = wire.remaining ?? wire.balance ?? wire.credits
        let forecast = CreditForecaster.evaluate(
            reportedRemaining: reportedRemaining,
            reportedTotalPurchased: wire.totalPurchased ?? wire.totalCredits,
            ledger: ledger,
            dailySpend: daily,
            spentSinceLedger: spent30d,
            now: now
        )
        return CreditSnapshot(
            sourceID: source.id,
            provider: provider,
            name: source.displayName,
            observedAt: now,
            remainingDollars: forecast.remainingDollars,
            totalPurchasedDollars: forecast.totalPurchasedDollars,
            spentTodayDollars: spentToday,
            spent30dDollars: spent30d,
            dailySpend: daily,
            breakdown: breakdown,
            dailyBurnRate: forecast.dailyBurnRate,
            runwayDays: forecast.runwayDays,
            runsOutAt: forecast.runsOutAt
        )
    }

    private func ledgerOnlySnapshot(now: Date, ledger: [CreditLedgerEntry]) -> CreditSnapshot {
        let forecast = CreditForecaster.evaluate(
            reportedRemaining: nil,
            reportedTotalPurchased: nil,
            ledger: ledger,
            dailySpend: [],
            spentSinceLedger: 0,
            now: now
        )
        return CreditSnapshot(
            sourceID: source.id,
            provider: provider,
            name: source.displayName,
            observedAt: now,
            remainingDollars: forecast.remainingDollars,
            totalPurchasedDollars: forecast.totalPurchasedDollars
        )
    }

    // MARK: HTTP Helpers

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw HubError.malformed("Not an HTTP response") }
        return (data, http)
    }

    private func checkHTTP(_ response: HTTPURLResponse, data: Data = Data()) throws {
        guard !(200 ..< 300).contains(response.statusCode) else { return }
        if let message = Self.parseErrorMessage(from: data) {
            throw HubError.provider(status: response.statusCode, message: message)
        }
        if response.statusCode == 401 || response.statusCode == 403 { throw HubError.unauthorized }
        throw HubError.http(status: response.statusCode)
    }

    /// Extracts an upstream API error message from standard JSON error envelopes
    /// (`{"error":{"message":"..."}}` or `{"message":"..."}`).
    public static func parseErrorMessage(from data: Data) -> String? {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let errorObj = json["error"] as? [String: Any],
           let message = errorObj["message"] as? String,
           !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return message.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let message = json["message"] as? String,
           !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return message.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    private func decodeJSON<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw HubError.malformed(error.localizedDescription)
        }
    }

    private static func dayDate(_ yyyyMMdd: String) -> Date? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.date(from: yyyyMMdd)
    }

    // MARK: Wire Types

    private struct OpenRouterCreditsWire: Decodable {
        let data: Payload
        struct Payload: Decodable {
            let totalCredits: Double
            let totalUsage: Double
            enum CodingKeys: String, CodingKey {
                case totalCredits = "total_credits"
                case totalUsage = "total_usage"
            }
        }
    }

    private struct OpenRouterKeyWire: Decodable {
        let data: Payload
        struct Payload: Decodable {
            let label: String?
            let usage: Double?
            let usageDaily: Double?
            let usageMonthly: Double?
            enum CodingKeys: String, CodingKey {
                case label, usage
                case usageDaily = "usage_daily"
                case usageMonthly = "usage_monthly"
            }
        }
    }

    private struct AnthropicCostWire: Decodable {
        let data: [Bucket]
        let hasMore: Bool?
        let nextPage: String?
        enum CodingKeys: String, CodingKey {
            case data
            case hasMore = "has_more"
            case nextPage = "next_page"
        }
        struct Bucket: Decodable {
            let startingAt: String
            let results: [Item]
            enum CodingKeys: String, CodingKey {
                case startingAt = "starting_at"
                case results
            }
        }
        struct Item: Decodable {
            let amount: String
            let description: String?
            let workspaceID: String?
            let model: String?
            enum CodingKeys: String, CodingKey {
                case amount, description, model
                case workspaceID = "workspace_id"
            }
        }
    }

    private struct OpenAICostsWire: Decodable {
        let data: [Bucket]
        let hasMore: Bool?
        let nextPage: String?
        enum CodingKeys: String, CodingKey {
            case data
            case hasMore = "has_more"
            case nextPage = "next_page"
        }
        struct Bucket: Decodable {
            let startTime: TimeInterval
            let results: [Item]
            enum CodingKeys: String, CodingKey {
                case startTime = "start_time"
                case results
            }
        }
        struct Item: Decodable {
            let amount: Amount
            let lineItem: String?
            let projectID: String?
            enum CodingKeys: String, CodingKey {
                case amount
                case lineItem = "line_item"
                case projectID = "project_id"
            }
        }
        struct Amount: Decodable {
            let value: Double
        }
    }

    private struct GenericCreditsWire: Decodable {
        let remaining: Double?
        let balance: Double?
        let credits: Double?
        let totalPurchased: Double?
        let totalCredits: Double?
        let totalUsage: Double?
        let spentToday: Double?
        let spent30d: Double?
        let daily: [Day]?
        let breakdown: [Slice]?

        struct Day: Decodable {
            let date: String
            let dollars: Double
        }
        struct Slice: Decodable {
            let category: String?
            let label: String
            let dollars: Double
        }

        enum CodingKeys: String, CodingKey {
            case remaining, balance, credits, daily, breakdown
            case totalPurchased = "total_purchased"
            case totalCredits = "total_credits"
            case totalUsage = "total_usage"
            case spentToday = "spent_today"
            case spent30d = "spent_30d"
        }
    }
}

private extension Calendar {
    static let utc: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }()
}
