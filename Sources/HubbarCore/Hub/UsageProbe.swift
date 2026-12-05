import Foundation

/// What a provider reports about one account: its quota windows, and its plan when known.
public struct AccountUsage: Hashable, Sendable {
    public var windows: [QuotaWindow]
    /// The subscription as its provider names it, such as "Max 20x" or "Plus".
    public var plan: String?

    public init(windows: [QuotaWindow], plan: String? = nil) {
        self.windows = windows
        self.plan = plan
    }
}

/// How to read one provider's quota windows: the usage endpoint the hub calls on the account's
/// behalf, and how to read its answer.
public struct UsageProbe: Sendable, Equatable {
    public let provider: Provider
    let url: URL
    /// Where the plan is read when the usage answer does not say it.
    let planURL: URL?
    /// `$TOKEN$` is replaced by the hub with the account's access token.
    let header: [String: String]

    public static func `for`(_ provider: Provider) -> UsageProbe? {
        switch provider {
        case .claude:
            UsageProbe(
                provider: .claude,
                url: URL(string: "https://api.anthropic.com/api/oauth/usage")!,
                planURL: URL(string: "https://api.anthropic.com/api/oauth/profile")!,
                header: ["Authorization": "Bearer $TOKEN$", "anthropic-beta": "oauth-2025-04-20"]
            )
        case .codex:
            UsageProbe(
                provider: .codex,
                url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!,
                planURL: nil,
                header: ["Authorization": "Bearer $TOKEN$"]
            )
        case .antigravity, .other:
            nil
        }
    }

    func parse(_ body: Data) throws(HubError) -> AccountUsage {
        switch provider {
        case .claude:
            let usage: ClaudeUsageWire = try decode(body)
            return AccountUsage(windows: [
                usage.fiveHour.map { $0.window(.fiveHours) },
                usage.sevenDay.map { $0.window(.weekly) },
            ].compactMap(\.self))
        case .codex:
            let usage: CodexUsageWire = try decode(body)
            return AccountUsage(
                windows: [usage.rateLimit?.primaryWindow, usage.rateLimit?.secondaryWindow].compactMap { $0?.window },
                plan: usage.planType.map(Self.planName)
            )
        case .antigravity, .other:
            return AccountUsage(windows: [])
        }
    }

    /// Reads the plan from the answer of `planURL`.
    func parsePlan(_ body: Data) throws(HubError) -> String? {
        let profile: ClaudeProfileWire = try decode(body)
        guard let organization = profile.organization else { return nil }
        // The tier says how big a Max plan is ("default_claude_max_20x"); the type names the rest.
        if let tier = organization.rateLimitTier, let size = tier.split(separator: "_").last, size.hasSuffix("x"), size.dropLast().allSatisfy(\.isNumber) {
            return "Max \(size)"
        }
        return organization.organizationType.map { Self.planName($0.replacingOccurrences(of: "claude_", with: "")) }
    }

    /// "plus" reads "Plus", "max" reads "Max".
    static func planName(_ raw: String) -> String {
        raw.split(separator: "_").map(\.capitalized).joined(separator: " ")
    }
}

private struct ClaudeProfileWire: Decodable {
    let organization: Organization?

    struct Organization: Decodable {
        let organizationType: String?
        let rateLimitTier: String?

        enum CodingKeys: String, CodingKey {
            case organizationType = "organization_type"
            case rateLimitTier = "rate_limit_tier"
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
    let planType: String?

    enum CodingKeys: String, CodingKey {
        case rateLimit = "rate_limit"
        case planType = "plan_type"
    }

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
