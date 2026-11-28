import Foundation

/// What the menu bar item, the menu, and the pop-up over a pool show, as lists of blocks. Every
/// surface draws from this one value, and the settings editor changes only it.
public struct Layout: Codable, Equatable, Sendable {
    public var menuBar: [Block]
    public var menu: [Block]
    /// Shown when hovering a pool in the menu; its subject is that pool.
    public var hover: [Block]

    public init(menuBar: [Block], menu: [Block], hover: [Block]) {
        self.menuBar = menuBar
        self.menu = menu
        self.hover = hover
    }

    /// What hubbar shows before anyone changes it: the pool in use with its use and outlook in the
    /// menu bar; the verdict, the days ahead, every pool, and the accounts in the menu.
    public static let standard = Layout(
        menuBar: [
            Block(id: "bar-name", kind: .name, subject: .inUse, width: .regular),
            Block(id: "bar-used", kind: .used, subject: .inUse, width: .compact),
            Block(id: "bar-outlook", kind: .outlook, subject: .inUse, width: .compact),
        ],
        menu: [
            Block(id: "menu-outlook", kind: .outlook, subject: .inUse, width: .wide),
            Block(id: "menu-days", kind: .days, subject: .inUse),
            Block(id: "menu-pools", kind: .pools),
            Block(id: "menu-accounts", kind: .accounts),
        ],
        hover: [
            Block(id: "hover-outlook", kind: .outlook, subject: .inUse, width: .regular),
            Block(id: "hover-days", kind: .days, subject: .inUse),
        ]
    )
}

/// One piece of a surface: what it shows (`kind`), about which pool (`subject`), and how much
/// room it takes (`width`). Kinds this version does not know are kept as they are, so a layout
/// written by a newer hubbar survives a round trip.
public struct Block: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var kind: Kind
    public var subject: Subject
    public var width: Width
    /// Settings a kind may read; unknown keys are kept.
    public var options: [String: String]

    public init(id: String = UUID().uuidString, kind: Kind, subject: Subject = .inUse, width: Width = .regular, options: [String: String] = [:]) {
        self.id = id
        self.kind = kind
        self.subject = subject
        self.width = width
        self.options = options
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        kind = try container.decode(Kind.self, forKey: .kind)
        subject = try container.decodeIfPresent(Subject.self, forKey: .subject) ?? .inUse
        width = try container.decodeIfPresent(Width.self, forKey: .width) ?? .regular
        options = try container.decodeIfPresent([String: String].self, forKey: .options) ?? [:]
    }

    public struct Kind: RawRepresentable, Codable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(from decoder: any Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }

        /// The pool's name.
        public static let name = Kind(rawValue: "name")
        /// How much of the pool's window is used now.
        public static let used = Kind(rawValue: "used")
        /// If the rest goes like usual days: when it runs out, or how much is left unused.
        public static let outlook = Kind(rawValue: "outlook")
        /// The days left in the window: what each usually takes, and today so far.
        public static let days = Kind(rawValue: "days")
        /// Every pool as a bar: used now, and where it is headed.
        public static let pools = Kind(rawValue: "pools")
        /// Every account with its quota windows.
        public static let accounts = Kind(rawValue: "accounts")
        /// A gauge whose color says how the outlook looks.
        public static let gauge = Kind(rawValue: "gauge")
    }

    /// Which pool a block is about.
    public enum Subject: Codable, Equatable, Sendable {
        /// The pool of the account the hub is using right now, so the block follows it.
        case inUse
        case pool(String)

        public init(from decoder: any Decoder) throws {
            let text = try decoder.singleValueContainer().decode(String.self)
            self = text == "inUse" ? .inUse : .pool(text.hasPrefix("pool:") ? String(text.dropFirst(5)) : text)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .inUse: try container.encode("inUse")
            case let .pool(id): try container.encode("pool:\(id)")
            }
        }
    }

    /// How much room a block takes; each kind decides what it drops when narrower.
    public enum Width: String, Codable, Sendable, CaseIterable {
        case compact, regular, wide
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, subject, width, options
    }
}

/// Reads and writes `~/.config/hubbar/layout.json`. A missing file means the standard layout; the
/// file may be edited by hand or linked from a dotfiles repo, so writes replace it atomically,
/// through a symlink, with sorted keys.
public struct LayoutStore: Sendable {
    public let file: URL

    public init(file: URL = LayoutStore.defaultFile()) {
        self.file = file
    }

    public static func defaultFile(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appending(path: ".config/hubbar/layout.json")
    }

    public func load() throws -> Layout {
        guard FileManager.default.fileExists(atPath: file.path) else { return .standard }
        do {
            return try JSONDecoder().decode(Layout.self, from: Data(contentsOf: file))
        } catch {
            throw ConfigError.unreadable(path: file.path, underlying: error)
        }
    }

    public func save(_ layout: Layout) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(layout).write(to: file.resolvingSymlinksInPath(), options: .atomic)
    }
}
