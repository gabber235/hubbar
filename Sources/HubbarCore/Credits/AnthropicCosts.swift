import Foundation

/// Anthropic's cost report, which only an Admin API key can read. It reports spend and no balance,
/// so what is left comes from the top-up ledger.
struct AnthropicCosts: CreditProviderReader {
    func read(_ api: CreditAPI, now: Date) async throws -> CreditReport {
        guard let key = api.key else { return CreditReport() }
        if let problem = Self.keyProblem(key) { throw HubError.provider(status: 401, message: problem) }
        let day: TimeInterval = 86_400
        let iso = ISO8601DateFormatter()
        let buckets: [Bucket] = try await api.buckets(
            (api.customURL ?? URL(string: "https://api.anthropic.com")!).appending(path: "v1/organizations/cost_report"),
            query: [
                URLQueryItem(name: "starting_at", value: iso.string(from: Calendar.utc.startOfDay(for: now.addingTimeInterval(-30 * day)))),
                // The end is not included, so tomorrow's midnight includes today.
                URLQueryItem(name: "ending_at", value: iso.string(from: Calendar.utc.startOfDay(for: now).addingTimeInterval(day))),
                URLQueryItem(name: "bucket_width", value: "1d"),
                URLQueryItem(name: "limit", value: "31"),
                URLQueryItem(name: "group_by[]", value: "description"),
            ],
            headers: ["x-api-key": key, "anthropic-version": "2023-06-01"]
        )
        let days = buckets.compactMap { bucket in parseTimestamp(bucket.startingAt).map { (start: $0, items: bucket.results) } }
        return CreditReport(
            days: days.map(\.start),
            // Amounts are cents, as decimal text.
            costs: days.flatMap { day in day.items.map { CreditCost(day: day.start, label: $0.label, dollars: (Double($0.amount) ?? 0) / 100) } },
            now: now
        )
    }

    /// Why `key` can never read costs, for a usual API key (`sk-ant-api...`); nil otherwise.
    static func keyProblem(_ key: String) -> String? {
        guard key.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("sk-ant-api") else { return nil }
        return "Anthropic Cost Reports require an Admin API key (sk-ant-admin...) from Anthropic Console (Organization > Admin Keys). Standard sk-ant-api keys cannot read billing or cost data."
    }

    private struct Bucket: Decodable {
        let startingAt: String
        let results: [Item]
        enum CodingKeys: String, CodingKey {
            case startingAt = "starting_at"
            case results
        }
    }

    private struct Item: Decodable {
        let amount: String
        let description: String?
        let workspaceID: String?
        let model: String?
        enum CodingKeys: String, CodingKey {
            case amount, description, model
            case workspaceID = "workspace_id"
        }

        /// The model a line is about: "Claude Opus 5.5 - Input Tokens, Cache Write" counts under
        /// "Claude Opus 5.5".
        var label: String {
            guard let text = description?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return model ?? workspaceID ?? "API Usage"
            }
            let name = text.range(of: " - ").map { text[..<$0.lowerBound].trimmingCharacters(in: .whitespaces) } ?? ""
            return name.isEmpty ? text : name
        }
    }
}
