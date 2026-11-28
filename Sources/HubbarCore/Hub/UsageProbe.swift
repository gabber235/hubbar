import Foundation

/// How to read one provider's quota windows: the usage endpoint the hub calls on the account's
/// behalf, and how to read its answer.
public struct UsageProbe: Sendable, Equatable {
    public let provider: Provider
    let url: URL
    /// `$TOKEN$` is replaced by the hub with the account's access token.
    let header: [String: String]

    public static func `for`(_ provider: Provider) -> UsageProbe? {
        switch provider {
        case .claude:
            UsageProbe(
                provider: .claude,
                url: URL(string: "https://api.anthropic.com/api/oauth/usage")!,
                header: ["Authorization": "Bearer $TOKEN$", "anthropic-beta": "oauth-2025-04-20"]
            )
        case .codex:
            UsageProbe(
                provider: .codex,
                url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!,
                header: ["Authorization": "Bearer $TOKEN$"]
            )
        case .other:
            nil
        }
    }

    func parse(_ body: Data) throws(HubError) -> [QuotaWindow] {
        switch provider {
        case .claude:
            let usage: ClaudeUsageWire = try decode(body)
            return [
                usage.fiveHour.map { $0.window(.fiveHours) },
                usage.sevenDay.map { $0.window(.weekly) },
            ].compactMap(\.self)
        case .codex:
            let usage: CodexUsageWire = try decode(body)
            return [usage.rateLimit?.primaryWindow, usage.rateLimit?.secondaryWindow]
                .compactMap { $0?.window }
        case .other:
            return []
        }
    }
}

private struct ClaudeUsageWire: Decodable {
    let fiveHour: Limit?
    let sevenDay: Limit?

    enum CodingKeys: String, CodingKey {
        case fiveHour = "five_hour"
        case sevenDay = "seven_day"
    }

    struct Limit: Decodable {
        let utilization: Double
        let resetsAt: Date?

        enum CodingKeys: String, CodingKey {
            case utilization
            case resetsAt = "resets_at"
        }

        func window(_ length: WindowLength) -> QuotaWindow {
            QuotaWindow(length: length, usedPercent: utilization, resetsAt: resetsAt)
        }
    }
}

private struct CodexUsageWire: Decodable {
    let rateLimit: RateLimit?

    enum CodingKeys: String, CodingKey { case rateLimit = "rate_limit" }

    struct RateLimit: Decodable {
        let primaryWindow: Limit?
        let secondaryWindow: Limit?

        enum CodingKeys: String, CodingKey {
            case primaryWindow = "primary_window"
            case secondaryWindow = "secondary_window"
        }
    }

    struct Limit: Decodable {
        let usedPercent: Double
        let limitWindowSeconds: Int
        let resetAt: TimeInterval?

        enum CodingKeys: String, CodingKey {
            case usedPercent = "used_percent"
            case limitWindowSeconds = "limit_window_seconds"
            case resetAt = "reset_at"
        }

        var window: QuotaWindow {
            QuotaWindow(
                length: .seconds(limitWindowSeconds),
                usedPercent: usedPercent,
                resetsAt: resetAt.map(Date.init(timeIntervalSince1970:))
            )
        }
    }
}
