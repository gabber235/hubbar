import Foundation

/// What a provider reports about one account: every limit it has, and its plan and saved resets
/// when known.
public struct AccountUsage: Hashable, Sendable {
    public var windows: [QuotaWindow]
    /// The subscription as its provider names it, such as "Max 20x" or "Plus".
    public var plan: String?
    /// Nil when the provider does not say.
    public var savedResets: SavedResets?
    /// Nil when the account has none.
    public var credits: SpareCredits?

    public init(windows: [QuotaWindow], plan: String? = nil, savedResets: SavedResets? = nil, credits: SpareCredits? = nil) {
        self.windows = windows
        self.plan = plan
        self.savedResets = savedResets
        self.credits = credits
    }
}

/// How to read one provider's quota windows: the usage endpoint the hub calls on the account's
/// behalf, and how to read its answer.
public struct UsageProbe: Sendable, Equatable {
    public let provider: Provider
    let url: URL
    /// Where the plan is read when the usage answer does not say it.
    let planURL: URL?
    /// Where the saved resets are listed with when they expire, for a provider that has them.
    let savedResetsURL: URL?
    /// `$TOKEN$` is replaced by the hub with the account's access token.
    let header: [String: String]

    public static func `for`(_ provider: Provider) -> UsageProbe? {
        switch provider {
        case .claude:
            UsageProbe(
                provider: .claude,
                url: URL(string: "https://api.anthropic.com/api/oauth/usage")!,
                planURL: URL(string: "https://api.anthropic.com/api/oauth/profile")!,
                savedResetsURL: nil,
                header: ["Authorization": "Bearer $TOKEN$", "anthropic-beta": "oauth-2025-04-20"]
            )
        case .codex:
            UsageProbe(
                provider: .codex,
                url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!,
                planURL: nil,
                savedResetsURL: URL(string: "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits")!,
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
            return AccountUsage(windows: Self.oneOfEach(usage.windows))
        case .codex:
            let usage: CodexUsageWire = try decode(body)
            let extra = (usage.additional?.values ?? []).flatMap { limit in
                (limit.name ?? limit.feature).map { limit.rateLimit?.windows(.only($0)) ?? [] } ?? []
            }
            return AccountUsage(
                windows: Self.oneOfEach((usage.rateLimit?.windows(.everything) ?? []) + extra),
                plan: usage.planType.map(Self.planName),
                savedResets: usage.savedResets?.count.map { SavedResets(count: $0) },
                credits: usage.credits?.spare
            )
        case .antigravity, .other:
            return AccountUsage(windows: [])
        }
    }

    /// The limits in order, the first of each kind.
    private static func oneOfEach(_ windows: [QuotaWindow]) -> [QuotaWindow] {
        let kinds = Dictionary(windows.map { ($0.kind, $0) }) { first, _ in first }
        return WindowSelection.all.resolve(from: Array(kinds.values))
    }

    /// Reads when the first saved reset that can still be spent expires from the answer of
    /// `savedResetsURL`.
    func parseSoonestExpiry(_ body: Data, now: Date) throws(HubError) -> Date? {
        let wire: CodexSavedResetsWire = try decode(body)
        return wire.credits?.values.filter { $0.status == "available" }.compactMap(\.expiresAt).filter { $0 > now }.min()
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

/// Claude's limits as fields of their own (`five_hour`, `seven_day`, `seven_day_opus`), and in
/// newer answers also as a list that names the model a limit is about.
private struct ClaudeUsageWire: Decodable {
    let windows: [QuotaWindow]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        let lengths: [(field: String, length: WindowLength)] = [("five_hour", .fiveHours), ("seven_day", .weekly)]
        let fields = container.allKeys.sorted { $0.stringValue < $1.stringValue }.compactMap { key -> QuotaWindow? in
            guard let (field, length) = lengths.first(where: { key.stringValue == $0.field || key.stringValue.hasPrefix($0.field + "_") }),
                  let limit = try? container.decode(Limit.self, forKey: key), let used = limit.utilization else { return nil }
            let rest = key.stringValue.dropFirst(field.count + 1)
            return QuotaWindow(length: length, scope: rest.isEmpty ? .everything : .only(UsageProbe.planName(String(rest))), usedPercent: used, resetsAt: limit.resetsAt)
        }
        let listed = ((try? container.decode(Tolerant<Limit>.self, forKey: AnyKey(stringValue: "limits")))?.values ?? []).compactMap(\.listed)
        // The list says "Claude Opus 4" where the field says "Opus".
        windows = fields + listed.filter { limit in
            !fields.contains { field in
                guard let known = field.scope.name, let name = limit.scope.name else { return false }
                return field.length == limit.length && name.localizedCaseInsensitiveContains(known)
            }
        }
    }

    struct Limit: Decodable {
        let utilization: Double?
        let resetsAt: Date?
        /// The limit as an entry of the list; nil when it does not say what it is.
        let listed: QuotaWindow?

        enum CodingKeys: String, CodingKey {
            case utilization, kind, group, percent, scope
            case resetsAt = "resets_at"
        }

        struct Scope: Decodable {
            let model: Model?
        }

        struct Model: Decodable {
            let name: String?
            enum CodingKeys: String, CodingKey { case name = "display_name" }
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            utilization = container.tolerant(.utilization)
            resetsAt = container.tolerant(.resetsAt)
            let kind: String? = container.tolerant(.kind)
            let group: String? = container.tolerant(.group)
            let scope: Scope? = container.tolerant(.scope)
            let percent: Double? = container.tolerant(.percent)
            let length: WindowLength? = switch group {
            case "session": .fiveHours
            case "weekly": .weekly
            default: nil
            }
            // Only these two cover everything; any other must name its model.
            let covers: LimitScope? = kind == "session" || kind == "weekly_all"
                ? .everything
                : scope?.model?.name.flatMap { $0.lowercased() == "all models" ? nil : .only($0) }
            listed = if let length, let covers, let percent {
                QuotaWindow(length: length, scope: covers, usedPercent: percent, resetsAt: resetsAt)
            } else {
                nil
            }
        }
    }
}

private struct CodexUsageWire: Decodable {
    let rateLimit: RateLimit?
    let planType: String?
    let additional: Tolerant<Additional>?
    let savedResets: Saved?
    let credits: Credits?

    enum CodingKeys: String, CodingKey {
        case rateLimit = "rate_limit"
        case planType = "plan_type"
        case additional = "additional_rate_limits"
        case savedResets = "rate_limit_reset_credits"
        case credits
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rateLimit = container.tolerant(.rateLimit)
        planType = container.tolerant(.planType)
        additional = container.tolerant(.additional)
        savedResets = container.tolerant(.savedResets)
        credits = container.tolerant(.credits)
    }

    struct Credits: Decodable {
        let has: Bool?
        let unlimited: Bool?
        /// Written as a text, such as "120.5".
        let balance: String?

        enum CodingKeys: String, CodingKey {
            case has = "has_credits"
            case unlimited, balance
        }

        var spare: SpareCredits? {
            if unlimited == true { return SpareCredits(balance: nil) }
            guard has == true, let balance = balance.flatMap(Double.init) else { return nil }
            return SpareCredits(balance: balance)
        }
    }

    struct Saved: Decodable {
        let count: Int?
        enum CodingKeys: String, CodingKey { case count = "available_count" }
    }

    /// A limit on one model or feature, next to the ones on everything.
    struct Additional: Decodable {
        let name: String?
        let feature: String?
        let rateLimit: RateLimit?

        enum CodingKeys: String, CodingKey {
            case name = "limit_name"
            case feature = "metered_feature"
            case rateLimit = "rate_limit"
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = container.tolerant(.name)
            feature = container.tolerant(.feature)
            rateLimit = container.tolerant(.rateLimit)
        }
    }

    struct RateLimit: Decodable {
        let limitReached: Bool?
        let primaryWindow: Limit?
        let secondaryWindow: Limit?

        enum CodingKeys: String, CodingKey {
            case limitReached = "limit_reached"
            case primaryWindow = "primary_window"
            case secondaryWindow = "secondary_window"
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            limitReached = container.tolerant(.limitReached)
            primaryWindow = container.tolerant(.primaryWindow)
            secondaryWindow = container.tolerant(.secondaryWindow)
        }

        /// Codex may say a limit is reached while its rounded percent is still under 100; the
        /// fullest one is then the one it means.
        func windows(_ scope: LimitScope) -> [QuotaWindow] {
            let limits = [primaryWindow, secondaryWindow].compactMap(\.self)
            let reached = limitReached == true ? limits.map(\.usedPercent).max() : nil
            return limits.map { limit in
                QuotaWindow(
                    length: .seconds(limit.limitWindowSeconds),
                    scope: scope,
                    usedPercent: limit.usedPercent == reached ? max(100, limit.usedPercent) : limit.usedPercent,
                    resetsAt: limit.resetAt.map(Date.init(timeIntervalSince1970:))
                )
            }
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

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            usedPercent = try container.decode(Double.self, forKey: .usedPercent)
            limitWindowSeconds = try container.decode(Int.self, forKey: .limitWindowSeconds)
            resetAt = container.tolerant(.resetAt)
        }
    }
}

private struct CodexSavedResetsWire: Decodable {
    let credits: Tolerant<Credit>?

    struct Credit: Decodable {
        let status: String
        let expiresAt: Date?

        enum CodingKeys: String, CodingKey {
            case status
            case expiresAt = "expires_at"
        }
    }
}

// MARK: Tolerant decoding

private struct AnyKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue _: Int) { nil }
}

/// A list without the entries that do not read as `Value`.
private struct Tolerant<Value: Decodable>: Decodable {
    let values: [Value]

    private struct Entry: Decodable {
        let value: Value?
        init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
    }

    init(from decoder: any Decoder) throws {
        values = try decoder.singleValueContainer().decode([Entry].self).compactMap(\.value)
    }
}

private extension KeyedDecodingContainer {
    /// The value, or nil when it is missing or not what hubbar expects: providers change their
    /// answers, and one field must not take the others with it.
    func tolerant<Value: Decodable>(_ key: Key) -> Value? { try? decode(Value.self, forKey: key) }
}
