import Foundation

/// A point on the infinite configuration canvas.
public struct CanvasPoint: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Saved node positions on the studio canvas, and what organizes it: areas, notes and saved views
/// (`CanvasOrganizing.swift`). Wires are not saved: each one stands for a pool or layout setting
/// and is derived from it (`StudioLinks`). Older files that saved drawn wires still load; those
/// wires are dropped. Files from before areas, notes and views load with none.
public struct CanvasLayout: Codable, Equatable, Sendable {
    public var positions: [String: CanvasPoint]
    public var areas: [CanvasArea]
    public var notes: [CanvasNote]
    public var views: [CanvasView]

    public init(
        positions: [String: CanvasPoint] = [:],
        areas: [CanvasArea] = [],
        notes: [CanvasNote] = [],
        views: [CanvasView] = []
    ) {
        self.positions = positions
        self.areas = areas
        self.notes = notes
        self.views = views
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        positions = try container.decodeIfPresent([String: CanvasPoint].self, forKey: .positions) ?? [:]
        areas = try container.decodeIfPresent([CanvasArea].self, forKey: .areas) ?? []
        notes = try container.decodeIfPresent([CanvasNote].self, forKey: .notes) ?? []
        views = try container.decodeIfPresent([CanvasView].self, forKey: .views) ?? []
    }

    /// The saved position of `node`, stored under its canvas id (such as "pool:claude").
    public subscript(node: StudioNode) -> CanvasPoint? {
        get { positions[node.id] }
        set { positions[node.id] = newValue }
    }

    /// Replaces every saved position with `spots`.
    public mutating func replacePositions(with spots: [StudioNode: CanvasPoint]) {
        positions = Dictionary(uniqueKeysWithValues: spots.map { ($0.key.id, $0.value) })
    }
}

/// One column (or swipeable page) inside a menu bar item's popover pane.
public struct MenuColumn: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String?
    public var width: Double
    public var blocks: [Block]

    public init(id: String = UUID().uuidString, title: String? = nil, width: Double = 320, blocks: [Block] = []) {
        self.id = id
        self.title = title
        self.width = width
        self.blocks = blocks
    }

    /// What the column's blocks are about: one subject they all share, or a mix of several.
    public enum Topic: Equatable, Sendable {
        case one(Block.Subject)
        case mixed
    }

    /// The subject every block shares, `.mixed` when they differ, nil for an empty column.
    public var topic: Topic? {
        let subjects = Set(blocks.map(\.subject))
        guard let first = subjects.first else { return nil }
        return subjects.count == 1 ? .one(first) : .mixed
    }

    /// The title a person gave the column, or "Column 2" style for the one at `index`.
    public func shownTitle(at index: Int) -> String {
        if let title, !title.isEmpty { return title }
        return "Column \(index + 1)"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        title = try container.decodeIfPresent(String.self, forKey: .title)
        width = try container.decodeIfPresent(Double.self, forKey: .width) ?? 320
        blocks = try container.decodeIfPresent([Block].self, forKey: .blocks) ?? []
    }
}

/// One independent macOS menu bar item, with its own menu bar strip and its own multi-column or
/// swipeable popover menu.
public struct MenuBarEntry: Codable, Equatable, Sendable, Identifiable {
    public enum Presentation: String, Codable, Sendable, CaseIterable {
        /// All columns shown side-by-side in one wide dashboard pane.
        case columns
        /// Columns shown as swipeable / tabbed pages.
        case pages
    }

    public var id: String
    public var name: String
    public var menuBar: [Block]
    public var columns: [MenuColumn]
    public var presentation: Presentation
    /// Default hover panel id opened by hoverable rows inside this menu.
    public var defaultHoverID: String?

    public init(
        id: String = UUID().uuidString,
        name: String = "Main",
        menuBar: [Block] = [],
        columns: [MenuColumn] = [MenuColumn(id: "col-1", blocks: [])],
        presentation: Presentation = .columns,
        defaultHoverID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.menuBar = menuBar
        self.columns = columns.isEmpty ? [MenuColumn(id: "col-1", blocks: [])] : columns
        self.presentation = presentation
        self.defaultHoverID = defaultHoverID
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Main"
        menuBar = try container.decodeIfPresent([Block].self, forKey: .menuBar) ?? []
        let decodedColumns = try container.decodeIfPresent([MenuColumn].self, forKey: .columns) ?? []
        columns = decodedColumns.isEmpty ? [MenuColumn(id: "col-1", blocks: [])] : decodedColumns
        presentation = try container.decodeIfPresent(Presentation.self, forKey: .presentation) ?? .columns
        defaultHoverID = try container.decodeIfPresent(String.self, forKey: .defaultHoverID)
    }
}

/// A named hover submenu panel that opens beside a hovered pool, machine, credit account, or block.
public struct HoverPanelLayout: Codable, Equatable, Sendable, Identifiable {
    public enum Trigger: String, Codable, Sendable, CaseIterable {
        case pool
        case machine
        case creditAccount
        case custom
    }

    public var id: String
    public var name: String
    public var trigger: Trigger
    public var width: Double
    public var blocks: [Block]

    public init(
        id: String = UUID().uuidString,
        name: String = "Budget details",
        trigger: Trigger = .pool,
        width: Double = 300,
        blocks: [Block] = []
    ) {
        self.id = id
        self.name = name
        self.trigger = trigger
        self.width = width
        self.blocks = blocks
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Details"
        trigger = try container.decodeIfPresent(Trigger.self, forKey: .trigger) ?? .pool
        width = try container.decodeIfPresent(Double.self, forKey: .width) ?? 300
        blocks = try container.decodeIfPresent([Block].self, forKey: .blocks) ?? []
    }
}

/// Everything hubbar draws across all menu bar items, their multi-column/swipeable menus, their
/// named hover submenus, and the infinite canvas studio layout.
///
/// Backwards compatible with single-item layouts: `menuBar`, `menu`, and `hover` read and write the
/// primary menu bar item's strip, its first column, and the primary hover panel.
public struct Layout: Codable, Equatable, Sendable {
    public var items: [MenuBarEntry]
    public var hoverPanels: [HoverPanelLayout]
    public var canvas: CanvasLayout

    public init(items: [MenuBarEntry], hoverPanels: [HoverPanelLayout] = [], canvas: CanvasLayout = CanvasLayout()) {
        self.items = items.isEmpty ? [MenuBarEntry(id: "main", name: "Main")] : items
        self.hoverPanels = hoverPanels
        self.canvas = canvas
    }

    public init(menuBar: [Block], menu: [Block], hover: [Block]) {
        self.items = [
            MenuBarEntry(
                id: "main",
                name: "Main",
                menuBar: menuBar,
                columns: [MenuColumn(id: "col-1", blocks: menu)],
                presentation: .columns,
                defaultHoverID: "pool-default"
            ),
        ]
        self.hoverPanels = [
            HoverPanelLayout(id: "pool-default", name: "Budget details", trigger: .pool, width: 300, blocks: hover),
        ]
        self.canvas = CanvasLayout()
    }

    /// The primary menu bar item's strip blocks.
    public var menuBar: [Block] {
        get { items.first?.menuBar ?? [] }
        set {
            ensurePrimaryItem()
            items[0].menuBar = newValue
        }
    }

    /// The primary menu bar item's first column blocks.
    public var menu: [Block] {
        get { items.first?.columns.first?.blocks ?? [] }
        set {
            ensurePrimaryItem()
            if items[0].columns.isEmpty { items[0].columns = [MenuColumn(id: "col-1", blocks: newValue)] }
            else { items[0].columns[0].blocks = newValue }
        }
    }

    /// The primary hover panel's blocks.
    public var hover: [Block] {
        get { hoverPanels.first?.blocks ?? [] }
        set {
            if hoverPanels.isEmpty {
                hoverPanels = [HoverPanelLayout(id: "pool-default", name: "Budget details", trigger: .pool, blocks: newValue)]
            } else {
                hoverPanels[0].blocks = newValue
            }
        }
    }

    private mutating func ensurePrimaryItem() {
        if items.isEmpty {
            items = [MenuBarEntry(id: "main", name: "Main")]
        }
    }

    /// Resolves the hover panel for an optional explicit panel id, menu default, or trigger kind.
    public func hoverPanel(id: String? = nil, fallbackID: String? = nil, trigger: HoverPanelLayout.Trigger = .pool) -> HoverPanelLayout? {
        if let id, let found = hoverPanels.first(where: { $0.id == id }) { return found }
        if let fallbackID, let found = hoverPanels.first(where: { $0.id == fallbackID }) { return found }
        return hoverPanels.first(where: { $0.trigger == trigger }) ?? hoverPanels.first
    }

    enum CodingKeys: String, CodingKey {
        case items, hoverPanels, canvas
        // Legacy v1 keys
        case menuBar, menu, hover
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let decodedItems = try container.decodeIfPresent([MenuBarEntry].self, forKey: .items), !decodedItems.isEmpty {
            let decodedHovers = try container.decodeIfPresent([HoverPanelLayout].self, forKey: .hoverPanels) ?? []
            let decodedCanvas = try container.decodeIfPresent(CanvasLayout.self, forKey: .canvas) ?? CanvasLayout()
            self.init(items: decodedItems, hoverPanels: decodedHovers, canvas: decodedCanvas)
        } else {
            let bar = try container.decodeIfPresent([Block].self, forKey: .menuBar) ?? []
            let menu = try container.decodeIfPresent([Block].self, forKey: .menu) ?? []
            let hover = try container.decodeIfPresent([Block].self, forKey: .hover) ?? []
            self.init(menuBar: bar, menu: menu, hover: hover)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(items, forKey: .items)
        try container.encode(hoverPanels, forKey: .hoverPanels)
        try container.encode(canvas, forKey: .canvas)
    }

    /// What hubbar shows before anyone changes it: the pool in use, by its short name, with its
    /// outlook in the menu bar; the verdict, the pace and room per day, the days ahead, every pool,
    /// and the accounts in the menu; and over a pool, today against usual, the pace and room per
    /// day, the past week, and where the spend went.
    public static let standard = Layout(
        menuBar: [
            Block(id: "bar-name", kind: .name, subject: .inUse, width: .compact),
            Block(id: "bar-outlook", kind: .outlook, subject: .inUse, width: .regular),
        ],
        menu: [
            Block(id: "menu-outlook", kind: .outlook, subject: .inUse, width: .wide),
            Block(id: "menu-pace", kind: .pace, subject: .inUse, width: .regular),
            Block(id: "menu-per-day", kind: .perDay, subject: .inUse, width: .regular),
            Block(id: "menu-days", kind: .days, subject: .inUse, width: .wide),
            Block(id: "menu-pools", kind: .pools, width: .wide),
            Block(id: "menu-accounts", kind: .accounts, width: .wide),
        ],
        hover: [
            Block(id: "hover-name", kind: .name, subject: .inUse, width: .wide),
            Block(id: "hover-today", kind: .today, subject: .inUse, width: .wide),
            Block(id: "hover-pace", kind: .pace, subject: .inUse, width: .regular),
            Block(id: "hover-per-day", kind: .perDay, subject: .inUse, width: .regular),
            Block(id: "hover-past-days", kind: .pastDays, subject: .inUse, width: .wide),
            Block(id: "hover-spend", kind: .spend, subject: .inUse, width: .regular),
            Block(id: "hover-models", kind: .models, subject: .inUse, width: .regular),
        ]
    )
}

/// One piece of a surface: what it shows (`kind`), about which subject (`subject`), and how much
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

        // MARK: Quota & Pool blocks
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
        /// How much of the window is used against what usual days would have used by now.
        public static let pace = Kind(rawValue: "pace")
        /// How much a day can take from now and still use the room up by the reset.
        public static let perDay = Kind(rawValue: "perDay")
        /// Today's use so far against what a usual day has used by now.
        public static let today = Kind(rawValue: "today")
        /// What each of the last two weeks' days used.
        public static let pastDays = Kind(rawValue: "pastDays")
        /// What this window's use would cost at list prices.
        public static let spend = Kind(rawValue: "spend")
        /// Which models this window's use went to.
        public static let models = Kind(rawValue: "models")
        /// The chance the pool runs out before it resets.
        public static let chance = Kind(rawValue: "chance")
        /// When the pool's room comes back.
        public static let reset = Kind(rawValue: "reset")

        // MARK: Machine monitoring blocks (Phase 3)
        /// All monitored machines with live CPU & memory bars.
        public static let machines = Kind(rawValue: "machines")
        /// CPU utilization & sparkline for one machine.
        public static let machineCPU = Kind(rawValue: "machineCPU")
        /// Memory usage & pressure for one machine.
        public static let machineMemory = Kind(rawValue: "machineMemory")
        /// How full one machine's disks are, the fullest first.
        public static let machineDisk = Kind(rawValue: "machineDisk")
        /// How fast one machine receives and sends.
        public static let machineNetwork = Kind(rawValue: "machineNetwork")
        /// Top CPU/memory processes & T3 Code thread correlation for one machine.
        public static let machineProcesses = Kind(rawValue: "machineProcesses")

        // MARK: Cloud credits blocks (Phase 4)
        /// All cloud credit providers with remaining balance & runway.
        public static let credits = Kind(rawValue: "credits")
        /// Remaining credit balance & runway for one provider.
        public static let creditBalance = Kind(rawValue: "creditBalance")
        /// Daily burn & spend history for one cloud credit provider.
        public static let creditBurn = Kind(rawValue: "creditBurn")
        /// Spend breakdown by API key, model, or task/workspace.
        public static let creditBreakdown = Kind(rawValue: "creditBreakdown")
    }

    /// Which entity a block is about.
    public enum Subject: Codable, Hashable, Sendable {
        /// The pool of the account in use right now, so the block follows it.
        case inUse
        case pool(String)
        case machine(String)
        case creditAccount(String)

        public init(from decoder: any Decoder) throws {
            let text = try decoder.singleValueContainer().decode(String.self)
            if text == "inUse" {
                self = .inUse
            } else if text.hasPrefix("machine:") {
                self = .machine(String(text.dropFirst(8)))
            } else if text.hasPrefix("credit:") {
                self = .creditAccount(String(text.dropFirst(7)))
            } else if text.hasPrefix("pool:") {
                self = .pool(String(text.dropFirst(5)))
            } else {
                self = .pool(text)
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .inUse: try container.encode("inUse")
            case let .pool(id): try container.encode("pool:\(id)")
            case let .machine(id): try container.encode("machine:\(id)")
            case let .creditAccount(id): try container.encode("credit:\(id)")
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
