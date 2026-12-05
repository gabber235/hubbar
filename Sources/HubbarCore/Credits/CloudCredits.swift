import Foundation

/// A cloud API / prepaid credit provider metered by hubbar.
public enum CreditProvider: Hashable, Codable, Sendable {
    case anthropic
    case openAI
    case google
    case openCode
    case openRouter
    case claude
    case other(String)

    public init(rawValue: String) {
        switch rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "anthropic": self = .anthropic
        case "openai": self = .openAI
        case "google", "gemini", "vertex": self = .google
        case "opencode", "opencode-zen", "zen": self = .openCode
        case "openrouter": self = .openRouter
        case "claude": self = .claude
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .anthropic: "anthropic"
        case .openAI: "openai"
        case .google: "google"
        case .openCode: "opencode"
        case .openRouter: "openrouter"
        case .claude: "claude"
        case let .other(name): name
        }
    }

    public var displayName: String {
        switch self {
        case .anthropic: "Anthropic"
        case .openAI: "OpenAI"
        case .google: "Google"
        case .openCode: "OpenCode"
        case .openRouter: "OpenRouter"
        case .claude: "Claude"
        case let .other(name): name.capitalized
        }
    }

    public init(from decoder: any Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// One spend breakdown slice by API key, model, workspace, or task category.
public struct CreditBreakdownItem: Codable, Hashable, Sendable, Identifiable {
    public enum Category: String, Codable, Hashable, Sendable {
        case apiKey
        case model
        case workspace
        case task
    }

    public var id: String { "\(category.rawValue):\(label)" }
    public var category: Category
    public var label: String
    public var dollars: Double

    public init(category: Category, label: String, dollars: Double) {
        self.category = category
        self.label = label
        self.dollars = dollars
    }
}

/// One calendar day's spend on a cloud credit provider.
public struct CreditDaySpend: Codable, Hashable, Sendable {
    public var start: Date
    public var dollars: Double

    public init(start: Date, dollars: Double) {
        self.start = start
        self.dollars = dollars
    }
}

/// One manual credit purchase/top-up or adjustment stored in Hubbar's local SQLite ledger.
public struct CreditLedgerEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var sourceID: String
    public var timestamp: Date
    /// Positive for purchased credits/top-ups, negative for adjustments.
    public var amountDollars: Double
    public var note: String?

    public init(id: String = UUID().uuidString, sourceID: String, timestamp: Date, amountDollars: Double, note: String? = nil) {
        self.id = id
        self.sourceID = sourceID
        self.timestamp = timestamp
        self.amountDollars = amountDollars
        self.note = note
    }
}

/// Combined live credit balance, historical burn, breakdown, and runway forecast for one provider.
public struct CreditSnapshot: Equatable, Sendable, Identifiable {
    public var sourceID: String
    public var provider: CreditProvider
    public var name: String
    public var observedAt: Date
    /// Remaining prepaid balance in USD (reported directly by API or computed from ledger minus spend).
    public var remainingDollars: Double?
    /// Total purchased / credited dollars (from API or local top-up ledger).
    public var totalPurchasedDollars: Double?
    /// Spend today (UTC or local day depending on provider).
    public var spentTodayDollars: Double
    /// Spend over the last 30 days (or reporting window).
    public var spent30dDollars: Double
    /// Daily spend series, oldest first.
    public var dailySpend: [CreditDaySpend]
    /// Detailed spend breakdown by API key, model, workspace, or task, largest first.
    public var breakdown: [CreditBreakdownItem]
    /// Weighted average daily burn in USD/day.
    public var dailyBurnRate: Double?
    /// Forecast days remaining before balance hits $0.
    public var runwayDays: Double?
    /// Forecast moment when balance hits $0.
    public var runsOutAt: Date?

    public var id: String { sourceID }

    public init(
        sourceID: String,
        provider: CreditProvider,
        name: String,
        observedAt: Date,
        remainingDollars: Double? = nil,
        totalPurchasedDollars: Double? = nil,
        spentTodayDollars: Double = 0,
        spent30dDollars: Double = 0,
        dailySpend: [CreditDaySpend] = [],
        breakdown: [CreditBreakdownItem] = [],
        dailyBurnRate: Double? = nil,
        runwayDays: Double? = nil,
        runsOutAt: Date? = nil
    ) {
        self.sourceID = sourceID
        self.provider = provider
        self.name = name
        self.observedAt = observedAt
        self.remainingDollars = remainingDollars
        self.totalPurchasedDollars = totalPurchasedDollars
        self.spentTodayDollars = spentTodayDollars
        self.spent30dDollars = spent30dDollars
        self.dailySpend = dailySpend
        self.breakdown = breakdown
        self.dailyBurnRate = dailyBurnRate
        self.runwayDays = runwayDays
        self.runsOutAt = runsOutAt
    }
}
