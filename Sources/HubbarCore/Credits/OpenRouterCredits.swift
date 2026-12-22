import Foundation

/// OpenRouter's balance (`/credits`) and the key's own use (`/key`).
struct OpenRouterCredits: CreditProviderReader {
    func read(_ api: CreditAPI, now: Date) async throws -> CreditReport {
        guard let key = api.key else { throw HubError.unauthorized }
        let base = api.customURL ?? URL(string: "https://openrouter.ai/api/v1")!
        let headers = CreditAPI.bearer(key)
        let credits: Credits = try await api.get(base.appending(path: "credits"), headers: headers)
        // The balance is the point; without the key's use only the burn is missing.
        let use: KeyUse? = try? await api.get(base.appending(path: "key"), headers: headers)

        var report = CreditReport(
            remaining: credits.data.totalCredits - credits.data.totalUsage,
            purchased: credits.data.totalCredits,
            // The total use is since the account began, so it says nothing about a day.
            burn: .reported(nil)
        )
        guard let use = use?.data else { return report }
        report.spentToday = use.usageDaily ?? 0
        report.spent30d = use.usageMonthly ?? 0
        let label = use.label.flatMap { $0.isEmpty ? nil : $0 } ?? "Active Key"
        report.breakdown = [CreditBreakdownItem(category: .apiKey, label: label, dollars: use.usage ?? report.spent30d)]
        if report.spentToday > 0 {
            report.daily = [CreditDaySpend(start: Calendar(identifier: .gregorian).startOfDay(for: now), dollars: report.spentToday)]
        }
        if report.spent30d > 0 { report.burn = .reported(report.spent30d / 30) }
        return report
    }

    private struct Credits: Decodable {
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

    private struct KeyUse: Decodable {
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
}
