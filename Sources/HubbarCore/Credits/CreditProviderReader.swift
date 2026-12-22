import Foundation

/// Reads what one credit provider reports. Each provider only knows its own requests and answers;
/// `CreditClient` adds the top-up ledger and the runway.
protocol CreditProviderReader: Sendable {
    func read(_ api: CreditAPI, now: Date) async throws -> CreditReport
}

/// What a provider reports about spend and balance, before the ledger and the forecast.
struct CreditReport {
    enum Burn {
        /// Learned from `daily`, recent days counting most.
        case fromDays
        /// The provider's own figure in dollars a day; nil when it gave none.
        case reported(Double?)
    }

    var remaining: Double?
    var purchased: Double?
    var spentToday = 0.0
    var spent30d = 0.0
    /// Oldest first.
    var daily: [CreditDaySpend] = []
    /// Largest first.
    var breakdown: [CreditBreakdownItem] = []
    var burn = Burn.fromDays
}

/// One line of a provider's cost report: dollars on one UTC day, for one model or item.
struct CreditCost {
    var day: Date
    var label: String
    var dollars: Double
}

extension CreditReport {
    /// Adds up a cost report. `days` are all days the report covers, also those without cost.
    init(days: [Date], costs: [CreditCost], now: Date) {
        let perDay = Dictionary(costs.map { ($0.day, $0.dollars) }, uniquingKeysWith: +)
        let perLabel = Dictionary(costs.map { ($0.label, $0.dollars) }, uniquingKeysWith: +)
        let today = Calendar.utc.startOfDay(for: now)
        daily = Set(days).sorted().map { CreditDaySpend(start: $0, dollars: perDay[$0] ?? 0) }
        spent30d = daily.reduce(0) { $0 + $1.dollars }
        spentToday = daily.filter { $0.start >= today }.reduce(0) { $0 + $1.dollars }
        breakdown = perLabel
            .map { CreditBreakdownItem(category: .model, label: $0.key, dollars: $0.value) }
            .sorted { ($1.dollars, $0.label) < ($0.dollars, $1.label) }
    }
}

/// The requests credit providers share: signed GETs, their error answers, and paged reports.
struct CreditAPI: Sendable {
    /// The address a person set instead of the provider's own, if any.
    let customURL: URL?
    /// Nil when no key is set; never empty.
    let key: String?
    let transport: Transport

    /// The most pages one report is followed for.
    private static let maxPages = 10

    /// Gets `url` and decodes the answer. A refusal throws the provider's own words when it gave any.
    func get<Answer: Decodable>(_ url: URL, headers: [String: String], timeout: TimeInterval = 12) async throws -> Answer {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await transport(request)
        guard (200 ..< 300).contains(response.statusCode) else { throw Self.refusal(response.statusCode, data) }
        do {
            return try JSONDecoder().decode(Answer.self, from: data)
        } catch {
            throw HubError.malformed(error.localizedDescription)
        }
    }

    /// Every bucket of a paged report, following `next_page` until the last page.
    func buckets<Bucket: Decodable>(_ url: URL, query: [URLQueryItem], headers: [String: String]) async throws -> [Bucket] {
        var buckets: [Bucket] = []
        var next: String?
        for _ in 0 ..< Self.maxPages {
            let page = next.map { [URLQueryItem(name: "page", value: $0)] } ?? []
            let answer: Page<Bucket> = try await get(url.appending(queryItems: query + page), headers: headers, timeout: 15)
            buckets += answer.data
            guard answer.hasMore == true, let following = answer.nextPage, !following.isEmpty else { break }
            next = following
        }
        return buckets
    }

    static func bearer(_ key: String) -> [String: String] {
        ["Authorization": "Bearer \(key)"]
    }

    private static func refusal(_ status: Int, _ data: Data) -> HubError {
        if let message = message(in: data) { return .provider(status: status, message: message) }
        return status == 401 || status == 403 ? .unauthorized : .http(status: status)
    }

    /// The message of a usual JSON error answer: `{"error":{"message":"..."}}` or `{"message":"..."}`.
    private static func message(in data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return [(json["error"] as? [String: Any])?["message"], json["message"]]
            .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    private struct Page<Bucket: Decodable>: Decodable {
        let data: [Bucket]
        let hasMore: Bool?
        let nextPage: String?

        enum CodingKeys: String, CodingKey {
            case data
            case hasMore = "has_more"
            case nextPage = "next_page"
        }
    }
}

extension Calendar {
    /// Providers report costs per UTC day.
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()
}
