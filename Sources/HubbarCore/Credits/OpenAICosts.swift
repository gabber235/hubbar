import Foundation

/// OpenAI's organization costs. They report spend and no balance, so what is left comes from the
/// top-up ledger.
struct OpenAICosts: CreditProviderReader {
    func read(_ api: CreditAPI, now: Date) async throws -> CreditReport {
        guard let key = api.key else { return CreditReport() }
        let buckets: [Bucket] = try await api.buckets(
            (api.customURL ?? URL(string: "https://api.openai.com")!).appending(path: "v1/organization/costs"),
            query: [
                URLQueryItem(name: "start_time", value: String(Int(now.addingTimeInterval(-30 * 86_400).timeIntervalSince1970))),
                URLQueryItem(name: "bucket_width", value: "1d"),
                URLQueryItem(name: "limit", value: "31"),
                URLQueryItem(name: "group_by", value: "line_item"),
            ],
            headers: CreditAPI.bearer(key)
        )
        return CreditReport(
            days: buckets.map(\.start),
            costs: buckets.flatMap { bucket in
                bucket.results.map { CreditCost(day: bucket.start, label: $0.lineItem ?? $0.projectID ?? "API Usage", dollars: $0.amount.value) }
            },
            now: now
        )
    }

    private struct Bucket: Decodable {
        let startTime: TimeInterval
        let results: [Item]
        var start: Date { Date(timeIntervalSince1970: startTime) }
        enum CodingKeys: String, CodingKey {
            case startTime = "start_time"
            case results
        }
    }

    private struct Item: Decodable {
        let amount: Amount
        let lineItem: String?
        let projectID: String?
        struct Amount: Decodable { let value: Double }
        enum CodingKeys: String, CodingKey {
            case amount
            case lineItem = "line_item"
            case projectID = "project_id"
        }
    }
}
