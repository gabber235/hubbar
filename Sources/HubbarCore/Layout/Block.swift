import Foundation

/// One piece of a surface, as three independent choices: what it shows (`shows`, one metric or
/// several), whom that is about (`subject`), and how each metric looks (the metric's own
/// `options`). A block about each machine is a list of machines; the same metrics about one
/// machine are its details.
public struct Block: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var shows: [Shown]
    public var subject: Subject
    public var width: Width
    /// The hover panel its rows open, or nil for the menu's own.
    public var hoverPanelID: String?

    public init(id: String = UUID().uuidString, shows: [Shown], subject: Subject, width: Width = .regular, hoverPanelID: String? = nil) {
        self.id = id
        self.shows = shows
        self.subject = subject
        self.width = width
        self.hoverPanelID = hoverPanelID
    }

    /// A block of one metric.
    public init(id: String = UUID().uuidString, _ metric: Metric, about subject: Subject = .inUse, width: Width = .regular, options: [String: String] = [:]) {
        self.init(id: id, shows: [Shown(metric, options)], subject: subject, width: width)
    }

    /// A list with a row for each of `topic`, showing what such a row usually says.
    public init(id: String = UUID().uuidString, each topic: Topic, width: Width = .wide) {
        self.init(id: id, shows: topic.rowMetrics, subject: .each(topic), width: width)
    }

    /// Whether the block repeats for each of its topic, as rows in a menu.
    public var isList: Bool {
        if case .each = subject { return true }
        return false
    }

    /// One metric in a block with its settings: its look, what it counts, and what its topic adds.
    /// Settings this version does not know are kept. In the file it is the metric's name alone, or
    /// an object with its options.
    public struct Shown: Codable, Hashable, Sendable {
        public var metric: Metric
        public var options: [String: String]

        public init(_ metric: Metric, _ options: [String: String] = [:]) {
            self.metric = metric
            self.options = options
        }

        enum CodingKeys: String, CodingKey { case metric, options }

        public init(from decoder: any Decoder) throws {
            if let name = try? decoder.singleValueContainer().decode(String.self) {
                self.init(Metric(rawValue: name))
            } else {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                self.init(try container.decode(Metric.self, forKey: .metric), try container.decodeIfPresent([String: String].self, forKey: .options) ?? [:])
            }
        }

        public func encode(to encoder: any Encoder) throws {
            if options.isEmpty {
                var container = encoder.singleValueContainer()
                try container.encode(metric.rawValue)
            } else {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(metric, forKey: .metric)
                try container.encode(options, forKey: .options)
            }
        }
    }

    /// The kinds of thing a block can be about.
    public enum Topic: String, Codable, CaseIterable, Sendable {
        case budget, machine, credit, account

        /// What a row of a list says unless the block picks something else.
        public var rowMetrics: [Shown] {
            switch self {
            // One row says it all: a budget of one account is that account, and a budget of more
            // names each with its own limits. So nothing needs a second list.
            case .budget: [Shown(.provider), Shown(.plan), Shown(.savedResets), Shown(.outlook, ["look": "none"]), Shown(.used, ["look": "headed", "accounts": "on"])]
            case .machine: [Shown(.threads), Shown(.cpu, ["look": "bar"]), Shown(.memory, ["look": "bar"]), Shown(.disk, ["look": "bar"])]
            case .credit: [Shown(.balance, ["look": "none"]), Shown(.runway, ["look": "none"])]
            case .account: [Shown(.provider), Shown(.plan), Shown(.savedResets), Shown(.used)]
            }
        }
    }

    /// Whom a block is about.
    public enum Subject: Codable, Hashable, Sendable {
        /// The budget or account in use, or the first machine or credit account.
        case follow(Topic)
        case one(Topic, String)
        /// Each one on its own: a row in a menu, a reading of its own in the menu bar.
        case each(Topic)
        /// All of them added up into one.
        case all(Topic)
        /// Written by a newer hubbar; kept as it is.
        case unknown(String)

        public static let inUse = Subject.follow(.budget)
        public static func pool(_ id: String) -> Subject { .one(.budget, id) }
        public static func machine(_ id: String) -> Subject { .one(.machine, id) }
        public static func creditAccount(_ id: String) -> Subject { .one(.credit, id) }

        public var topic: Topic? {
            switch self {
            case let .follow(topic), let .one(topic, _), let .each(topic), let .all(topic): topic
            case .unknown: nil
            }
        }

        /// The subject as the file says it: "follow:budget", "one:machine:studio", "each:account".
        public var text: String {
            switch self {
            case let .follow(topic): "follow:\(topic.rawValue)"
            case let .one(topic, id): "one:\(topic.rawValue):\(id)"
            case let .each(topic): "each:\(topic.rawValue)"
            case let .all(topic): "all:\(topic.rawValue)"
            case let .unknown(text): text
            }
        }

        public init(text: String) {
            let parts = text.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            let topic = parts.count > 1 ? Topic(rawValue: parts[1]) : nil
            self = switch (parts[0], topic, parts.count) {
            case let ("follow", topic?, 2): .follow(topic)
            case let ("one", topic?, 3): .one(topic, parts[2])
            case let ("each", topic?, 2): .each(topic)
            case let ("all", topic?, 2): .all(topic)
            default: .unknown(text)
            }
        }

        public init(from decoder: any Decoder) throws {
            self.init(text: try decoder.singleValueContainer().decode(String.self))
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(text)
        }
    }

    /// How much room a block takes; each metric decides what it drops when narrower.
    public enum Width: String, Codable, Sendable, CaseIterable {
        case compact, regular, wide
    }

    enum CodingKeys: String, CodingKey {
        case id, width
        case shows = "show"
        case subject = "about"
        case hoverPanelID = "hoverPanel"
    }

    public init(from decoder: any Decoder) throws {
        if let old = try LegacyBlock(from: decoder) {
            self = old.block
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        shows = try container.decode([Shown].self, forKey: .shows)
        subject = try container.decodeIfPresent(Subject.self, forKey: .subject) ?? .inUse
        width = try container.decodeIfPresent(Width.self, forKey: .width) ?? .regular
        hoverPanelID = try container.decodeIfPresent(String.self, forKey: .hoverPanelID)
    }
}

/// The name of one thing a block can say about its subject. What it reads and how it draws is
/// declared once, in the UI's metric registry; a name this version does not know is kept.
public struct Metric: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    /// Any subject's name.
    public static let name = Metric(rawValue: "name")
    /// How much of a quota window is used now, of a budget or an account.
    public static let used = Metric(rawValue: "used")
    /// Resets saved up to spend, of a budget or an account.
    public static let savedResets = Metric(rawValue: "savedResets")
    /// What was spent: a budget's window at list prices, or a credit account's last 30 days.
    public static let spend = Metric(rawValue: "spend")

    // Budgets
    public static let outlook = Metric(rawValue: "outlook")
    public static let pace = Metric(rawValue: "pace")
    public static let perDay = Metric(rawValue: "perDay")
    public static let today = Metric(rawValue: "today")
    public static let days = Metric(rawValue: "days")
    public static let pastDays = Metric(rawValue: "pastDays")
    public static let models = Metric(rawValue: "models")
    public static let chance = Metric(rawValue: "chance")
    public static let reset = Metric(rawValue: "reset")

    // Machines
    public static let cpu = Metric(rawValue: "cpu")
    public static let memory = Metric(rawValue: "memory")
    public static let disk = Metric(rawValue: "disk")
    public static let network = Metric(rawValue: "network")
    public static let threads = Metric(rawValue: "threads")
    public static let processes = Metric(rawValue: "processes")

    // Credit accounts
    public static let balance = Metric(rawValue: "balance")
    public static let runway = Metric(rawValue: "runway")
    public static let burn = Metric(rawValue: "burn")
    public static let breakdown = Metric(rawValue: "breakdown")

    // Accounts, and budgets whose accounts agree
    public static let provider = Metric(rawValue: "provider")
    public static let plan = Metric(rawValue: "plan")
}
