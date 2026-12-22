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

    /// The subject every block shares, `.mixed` when they differ, nil for an empty column. Blocks
    /// that follow one, list each or add up all of a kind go together, accounts with their budgets.
    public var topic: Topic? {
        let subjects = Set(blocks.map { block -> Block.Subject in
            switch block.subject {
            case let .follow(topic), let .each(topic), let .all(topic): .follow(topic == .account ? .budget : topic)
            case .one, .unknown: block.subject
            }
        })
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

/// A named hover panel that opens beside a hovered budget, machine or credit account, with its
/// blocks about the hovered one.
public struct HoverPanelLayout: Codable, Equatable, Sendable, Identifiable {
    public enum Trigger: String, Codable, Sendable, CaseIterable {
        case pool
        case machine
        case creditAccount
        /// Any row, and only where the panel is picked by name.
        case custom

        /// The rows it opens over; nil for any.
        public var topic: Block.Topic? {
            switch self {
            case .pool: .budget
            case .machine: .machine
            case .creditAccount: .credit
            case .custom: nil
            }
        }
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
/// named hover panels, and the studio canvas. There is always at least one menu bar item, with at
/// least one column.
public struct Layout: Codable, Equatable, Sendable {
    /// The version of the file format. 1 had a single item, 2 had several items of blocks with a
    /// fixed kind, 3 has blocks that say what they show, about whom, and how, 4 shows every limit in
    /// lists and budget panels, 5 says each limit once, in the list of budgets.
    public static let version = 5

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

    /// The first menu bar item's strip.
    public var menuBar: [Block] {
        get { items.first?.menuBar ?? [] }
        set { items[0].menuBar = newValue }
    }

    /// The first menu bar item's first column.
    public var menu: [Block] {
        get { items.first?.columns.first?.blocks ?? [] }
        set { items[0].columns[0].blocks = newValue }
    }

    /// The panel that opens over a row about `topic`: the first of the picked ones that has
    /// something to say about it, else the first made for such rows, else the built in one. A
    /// panel about something else never opens.
    public func hoverPanel(about topic: Block.Topic, picked: [String?] = []) -> HoverPanelLayout? {
        let picks = picked.compactMap { id in hoverPanels.first { $0.id == id } }
        return picks.first { $0.trigger.topic == nil || $0.trigger.topic == topic || $0.blocks.contains { $0.subject.topic == topic } }
            ?? hoverPanels.first { $0.trigger.topic == topic }
            ?? HoverPanelLayout.builtIn(about: topic)
    }

    enum CodingKeys: String, CodingKey {
        case version, items, hoverPanels, canvas
        // Version 1 had one menu bar item and one hover panel, at the top.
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
        let version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        if version < 4 { showEveryLimit() }
        if version < 5 { sayEachLimitOnce() }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.version, forKey: .version)
        try container.encode(items, forKey: .items)
        try container.encode(hoverPanels, forKey: .hoverPanels)
        try container.encode(canvas, forKey: .canvas)
    }

    /// What hubbar shows before anyone changes it: the pool in use, by its short name, with its
    /// outlook in the menu bar; the verdict, the pace and room per day, the days ahead, and every
    /// budget with its accounts and their limits in the menu; and over a pool, today against usual, the pace and room per
    /// day, the past week, and where the spend went.
    public static let standard = Layout(
        menuBar: [
            Block(id: "bar-name", .name, width: .compact),
            Block(id: "bar-outlook", .outlook),
        ],
        menu: [
            Block(id: "menu-outlook", .outlook, width: .wide),
            Block(id: "menu-pace", .pace),
            Block(id: "menu-per-day", .perDay),
            Block(id: "menu-days", .days, width: .wide),
            Block(id: "menu-pools", each: .budget),
        ],
        hover: [
            // Each limit says its own reset.
            Block(id: "hover-name", .name, width: .wide, options: ["reset": "off"]),
        ] + Block.limits(in: "pool-default") + [
            Block(id: "hover-today", .today, width: .wide),
            Block(id: "hover-pace", .pace),
            Block(id: "hover-per-day", .perDay),
            Block(id: "hover-past-days", .pastDays, width: .wide),
            Block(id: "hover-spend", .spend),
            Block(id: "hover-models", .models),
        ]
    )
}

extension HoverPanelLayout {
    /// What opens over a machine or credit account while the layout has no panel for them. Budgets
    /// have none: the standard layout comes with theirs, so a layout without one had it removed.
    static func builtIn(about topic: Block.Topic) -> HoverPanelLayout? {
        switch topic {
        case .machine: HoverPanelLayout(id: "machine-built-in", name: "Machine details", trigger: .machine, blocks: startingBlocks(about: topic))
        case .credit: HoverPanelLayout(id: "credit-built-in", name: "Credit details", trigger: .creditAccount, blocks: startingBlocks(about: topic))
        case .budget, .account: nil
        }
    }

    /// What a panel over rows about `topic` starts with.
    static func startingBlocks(about topic: Block.Topic) -> [Block] {
        switch topic {
        case .budget, .account: [
            Block(id: "budget-name", .name, width: .wide, options: ["reset": "off"]),
        ] + Block.limits(in: "budget") + [
            Block(id: "budget-today", .today, width: .wide),
        ]
        case .machine: [
            Block(id: "machine-cpu", .cpu, about: .follow(.machine)),
            Block(id: "machine-memory", .memory, about: .follow(.machine)),
            Block(id: "machine-disk", .disk, about: .follow(.machine), width: .wide),
            Block(id: "machine-network", .network, about: .follow(.machine), width: .wide),
            Block(id: "machine-work", shows: [Block.Shown(.threads), Block.Shown(.processes)], subject: .follow(.machine), width: .wide),
        ]
        case .credit: [
            Block(id: "credit-balance", .balance, about: .follow(.credit)),
            Block(id: "credit-burn", .burn, about: .follow(.credit)),
            Block(id: "credit-breakdown", .breakdown, about: .follow(.credit), width: .wide),
        ]
        }
    }
}

/// Reads and writes `~/.config/hubbar/layout.json`. A missing file means the standard layout; the
/// file may be edited by hand or linked from a dotfiles repo, so writes replace it atomically,
/// through a symlink, with sorted keys. The first write over a file of an older version leaves a
/// copy of that file beside it.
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
        try keepOlderFile()
        try encoder.encode(layout).write(to: file.resolvingSymlinksInPath(), options: .atomic)
    }

    /// Copies a file of an older version to `layout.v2.json` (or its own version) before it is
    /// replaced, never over a copy made before. Throws when it cannot, so nothing is lost.
    private func keepOlderFile() throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let data = try Data(contentsOf: file)
        let keys = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let version = keys?["version"] as? Int ?? (keys?["items"] == nil ? 1 : 2)
        guard version < Layout.version else { return }
        let base = "\(file.deletingPathExtension().lastPathComponent).v\(version)"
        let names = [base] + (2 ... 1000).map { "\(base)-\($0)" }
        let copies = names.lazy.map { file.deletingLastPathComponent().appending(path: "\($0).json") }
        guard let copy = copies.first(where: { !FileManager.default.fileExists(atPath: $0.path) }) else { throw CocoaError(.fileWriteFileExists) }
        try data.write(to: copy, options: .withoutOverwriting)
    }
}
