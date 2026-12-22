import Foundation

/// A plain JSON summary of a balance and spend, from any address a person sets: OpenCode Zen,
/// Google billing exports, Claude extra usage, or their own. Without an address only the top-up
/// ledger counts.
struct CreditSummary: CreditProviderReader {
    func read(_ api: CreditAPI, now: Date) async throws -> CreditReport {
        guard let url = api.customURL else { return CreditReport() }
        let answer: Answer = try await api.get(url, headers: api.key.map(CreditAPI.bearer) ?? [:])
        let daily = (answer.daily ?? [])
            .compactMap { day in Self.date(day.date).map { CreditDaySpend(start: $0, dollars: day.dollars) } }
            .sorted { $0.start < $1.start }
        let today = daily.last.flatMap { Calendar.utc.isDate($0.start, inSameDayAs: now) ? $0.dollars : nil }
        return CreditReport(
            remaining: answer.remaining ?? answer.balance ?? answer.credits,
            purchased: answer.totalPurchased ?? answer.totalCredits,
            spentToday: answer.spentToday ?? today ?? 0,
            spent30d: answer.spent30d ?? answer.totalUsage ?? daily.reduce(0) { $0 + $1.dollars },
            daily: daily,
            breakdown: (answer.breakdown ?? [])
                .map { CreditBreakdownItem(category: $0.category.flatMap(CreditBreakdownItem.Category.init) ?? .task, label: $0.label, dollars: $0.dollars) }
                .sorted { $0.dollars > $1.dollars }
        )
    }

    /// A full timestamp, or a bare day like "2026-12-04" in UTC.
    private static func date(_ text: String) -> Date? {
        parseTimestamp(text) ?? parseTimestamp("\(text)T00:00:00Z")
    }

    private struct Answer: Decodable {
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
