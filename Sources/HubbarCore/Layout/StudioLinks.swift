import Foundation

/// One box on the studio canvas.
public enum StudioNode: Hashable, Sendable {
    case source(String)
    case pool(String)
    case item(String)
    case hover(String)

    /// Reads a canvas id such as "pool:claude".
    public init?(id: String) {
        let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, !parts[1].isEmpty else { return nil }
        switch parts[0] {
        case "source": self = .source(parts[1])
        case "pool": self = .pool(parts[1])
        case "item": self = .item(parts[1])
        case "hover": self = .hover(parts[1])
        default: return nil
        }
    }

    /// The canvas id, also the key of the node's saved position.
    public var id: String {
        switch self {
        case let .source(id): "source:\(id)"
        case let .pool(id): "pool:\(id)"
        case let .item(id): "item:\(id)"
        case let .hover(id): "hover:\(id)"
        }
    }
}

/// What the studio edits through its wires: the configured pools and the layout. Undo snapshots
/// this whole value, so a wire that changes a pool and one that changes the layout undo alike.
public struct StudioDocument: Equatable, Sendable {
    public var pools: [Config.Pool]
    public var layout: Layout

    public init(pools: [Config.Pool], layout: Layout) {
        self.pools = pools
        self.layout = layout
    }
}

/// The facts the wires read but never change: which sources exist and which accounts each owns.
public struct StudioWorld: Sendable {
    public var sources: [SourceConfig]
    public var accounts: [Account]
    /// The pool of the account in use, which blocks following "in use" show.
    public var inUsePoolID: String?

    public init(sources: [SourceConfig], accounts: [Account], inUsePoolID: String? = nil) {
        self.sources = sources
        self.accounts = accounts
        self.inUsePoolID = inUsePoolID
    }

    func accounts(of sourceID: String) -> [String] {
        accounts.filter { $0.sourceID == sourceID }.map(\.id.rawValue)
    }

    func source(_ id: String) -> SourceConfig? {
        sources.first { $0.id == id }
    }
}

/// A wire on the canvas. Every wire stands for a setting, so drawing one changes that setting and
/// removing one changes it back.
public struct StudioLink: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        /// The source's accounts are members of the pool.
        case members
        /// The pool overflows into the other pool.
        case overflow
        /// The menu bar item shows the pool or source.
        case shows
        /// The menu bar item opens the hover panel.
        case hover
    }

    public let from: StudioNode
    public let to: StudioNode
    public let kind: Kind
    /// Why removing this wire cannot change the setting behind it, when it cannot.
    public let locked: String?

    public init(from: StudioNode, to: StudioNode, kind: Kind, locked: String? = nil) {
        self.from = from
        self.to = to
        self.kind = kind
        self.locked = locked
    }

    public var id: String { "\(from.id)->\(to.id)" }
}

/// Why a wire cannot be drawn or removed, in words for the person dragging it.
public struct StudioRefusal: Error, Equatable, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }
}

/// The wire rules of the studio canvas, as plain functions on a `StudioDocument`.
public enum StudioLinks {
    /// Every wire the document implies.
    public static func links(in document: StudioDocument, world: StudioWorld) -> [StudioLink] {
        let pools = Pool.resolve(document.pools, accounts: world.accounts)
        let poolIDs = Set(pools.map(\.id))
        var links: [StudioLink] = []

        for pool in pools {
            let owners = Set(world.accounts.filter { pool.accounts.contains($0.id) }.compactMap(\.sourceID))
            for owner in owners.sorted() where world.source(owner) != nil {
                links.append(StudioLink(from: .source(owner), to: .pool(pool.id), kind: .members))
            }
        }
        for pool in pools {
            if let overflow = pool.overflow {
                links.append(StudioLink(from: .pool(pool.id), to: .pool(overflow), kind: .overflow))
            }
        }
        for item in document.layout.items {
            for shown in shownNodes(in: item, world: world, poolIDs: poolIDs) {
                links.append(StudioLink(from: shown.node, to: .item(item.id), kind: .shows, locked: shown.locked))
            }
            for hoverID in hoverIDs(of: item) where document.layout.hoverPanels.contains(where: { $0.id == hoverID }) {
                links.append(StudioLink(from: .item(item.id), to: .hover(hoverID), kind: .hover))
            }
        }
        return links
    }

    /// The document with a wire drawn from `from` to `to`, or why that wire makes no sense.
    public static func connect(_ from: StudioNode, to: StudioNode, in document: StudioDocument, world: StudioWorld) -> Result<StudioDocument, StudioRefusal> {
        let pools = Pool.resolve(document.pools, accounts: world.accounts)
        var result = document
        switch (from, to) {
        case let (.source(sourceID), .pool(poolID)):
            guard let source = world.source(sourceID) else { return .failure(StudioRefusal("That source no longer exists.")) }
            let members = world.accounts(of: sourceID)
            guard !members.isEmpty else {
                if source.kind == .machine || source.kind == .cloudCredits {
                    return .failure(StudioRefusal("\(source.displayName) has no quota accounts. Link it to a menu bar item instead."))
                }
                return .failure(StudioRefusal("\(source.displayName) has no accounts yet. Wait until it connects."))
            }
            guard let pool = pools.first(where: { $0.id == poolID }) else { return .failure(StudioRefusal("That pool no longer exists.")) }
            for index in result.pools.indices {
                result.pools[index].accounts.removeAll { members.contains($0) }
            }
            result.pools = upserting(pool, in: result.pools) { $0.accounts += members.filter { !$0.isEmpty } }
            result.pools = dedupe(result.pools)

        case let (.pool(fromID), .pool(toID)):
            guard fromID != toID else { return .failure(StudioRefusal("A pool cannot overflow into itself.")) }
            guard let pool = pools.first(where: { $0.id == fromID }), let target = pools.first(where: { $0.id == toID }) else {
                return .failure(StudioRefusal("That pool no longer exists."))
            }
            if Pool.chain(from: target, in: pools).contains(where: { $0.id == fromID }) {
                return .failure(StudioRefusal("\(target.name) already overflows into \(pool.name), so this would go in a circle."))
            }
            result.pools = upserting(pool, in: result.pools) { $0.overflow = toID }

        case let (.pool(poolID), .item(itemID)):
            guard pools.contains(where: { $0.id == poolID }) else { return .failure(StudioRefusal("That pool no longer exists.")) }
            return add(Block(kind: .outlook, subject: .pool(poolID), width: .wide), showing: .pool(poolID), to: itemID, in: result)

        case let (.source(sourceID), .item(itemID)):
            guard let source = world.source(sourceID) else { return .failure(StudioRefusal("That source no longer exists.")) }
            switch source.kind {
            case .machine:
                return add(Block(kind: .machineCPU, subject: .machine(sourceID), width: .wide), showing: .machine(sourceID), to: itemID, in: result)
            case .cloudCredits:
                return add(Block(kind: .creditBalance, subject: .creditAccount(sourceID), width: .wide), showing: .creditAccount(sourceID), to: itemID, in: result)
            default:
                return .failure(StudioRefusal("Quotas reach a menu through a pool. Link \(source.displayName) to a pool, then the pool to the menu bar item."))
            }

        case let (.item(itemID), .hover(hoverID)):
            guard let index = result.layout.items.firstIndex(where: { $0.id == itemID }) else { return .failure(StudioRefusal("That menu bar item no longer exists.")) }
            result.layout.items[index].defaultHoverID = hoverID

        case (.hover, _):
            return .failure(StudioRefusal("A hover panel only opens from a menu bar item. Drag from the item to the panel."))
        case (_, .source):
            return .failure(StudioRefusal("Sources only send data out. Drag from the source instead."))
        case (.source, .hover), (.pool, .hover):
            return .failure(StudioRefusal("A hover panel opens from a menu bar item. Drag from the item to the panel."))
        case (.item, _):
            return .failure(StudioRefusal("A menu bar item only links on to hover panels."))
        }
        return .success(result)
    }

    /// The document with `link` removed, or why removing it cannot change anything.
    public static func disconnect(_ link: StudioLink, in document: StudioDocument, world: StudioWorld) -> Result<StudioDocument, StudioRefusal> {
        if let locked = link.locked { return .failure(StudioRefusal(locked)) }
        let pools = Pool.resolve(document.pools, accounts: world.accounts)
        var result = document
        switch (link.kind, link.from, link.to) {
        case let (.members, .source(sourceID), .pool(poolID)):
            let members = world.accounts(of: sourceID)
            guard document.pools.contains(where: { $0.id == poolID }) else {
                return .failure(StudioRefusal("Every account needs a pool, so this one keeps its own. Link the source to another pool to move it."))
            }
            for index in result.pools.indices where result.pools[index].id == poolID {
                result.pools[index].accounts.removeAll { members.contains($0) }
            }

        case let (.overflow, .pool(poolID), _):
            guard let pool = pools.first(where: { $0.id == poolID }) else { return .failure(StudioRefusal("That pool no longer exists.")) }
            result.pools = upserting(pool, in: result.pools) { $0.overflow = nil }

        case let (.shows, node, .item(itemID)):
            guard let subject = subject(for: node, world: world),
                  let index = result.layout.items.firstIndex(where: { $0.id == itemID }) else {
                return .failure(StudioRefusal("That menu bar item no longer exists."))
            }
            result.layout.items[index].menuBar.removeAll { $0.subject == subject }
            for column in result.layout.items[index].columns.indices {
                result.layout.items[index].columns[column].blocks.removeAll { $0.subject == subject }
            }

        case let (.hover, .item(itemID), .hover(hoverID)):
            guard let index = result.layout.items.firstIndex(where: { $0.id == itemID }) else {
                return .failure(StudioRefusal("That menu bar item no longer exists."))
            }
            if result.layout.items[index].defaultHoverID == hoverID {
                result.layout.items[index].defaultHoverID = nil
            }
            func unhook(_ blocks: inout [Block]) {
                for i in blocks.indices where blocks[i].options["hoverPanel"] == hoverID {
                    blocks[i].options.removeValue(forKey: "hoverPanel")
                }
            }
            unhook(&result.layout.items[index].menuBar)
            for column in result.layout.items[index].columns.indices {
                unhook(&result.layout.items[index].columns[column].blocks)
            }

        default:
            return .failure(StudioRefusal("This wire cannot be removed."))
        }
        return .success(result)
    }

    // MARK: Helpers

    private struct Shown {
        let node: StudioNode
        let locked: String?
    }

    /// The pools and sources a menu bar item shows, and whether a block that shows them all (or
    /// follows the pool in use) is what links them, which removing the wire cannot undo.
    private static func shownNodes(in item: MenuBarEntry, world: StudioWorld, poolIDs: Set<String>) -> [Shown] {
        let blocks = item.menuBar + item.columns.flatMap(\.blocks)
        var specific: [StudioNode] = []
        var lockedBy: [StudioNode: String] = [:]

        func lock(_ node: StudioNode, _ reason: String) {
            if lockedBy[node] == nil { lockedBy[node] = reason }
        }

        for block in blocks {
            let title = blockTitle(block.kind)
            switch block.subject {
            case let .pool(id) where poolIDs.contains(id):
                specific.append(.pool(id))
            case let .machine(id), let .creditAccount(id):
                if world.source(id) != nil { specific.append(.source(id)) }
            case .inUse:
                switch block.kind {
                case .pools, .accounts:
                    for id in poolIDs.sorted() { lock(.pool(id), "The \(title) block in this menu shows every pool. Remove that block to unlink.") }
                case .machines:
                    for source in world.sources where source.kind == .machine {
                        lock(.source(source.id), "The \(title) block in this menu shows every machine. Remove that block to unlink.")
                    }
                case .credits:
                    for source in world.sources where source.kind == .cloudCredits {
                        lock(.source(source.id), "The \(title) block in this menu shows every credit provider. Remove that block to unlink.")
                    }
                default:
                    if let active = world.inUsePoolID, poolIDs.contains(active) {
                        lock(.pool(active), "The \(title) block follows the pool in use. Pick a pool for that block to unlink this one.")
                    }
                }
            default:
                break
            }
        }

        var seen: Set<StudioNode> = []
        var result: [Shown] = []
        for node in specific + lockedBy.keys.sorted(by: { $0.id < $1.id }) where seen.insert(node).inserted {
            result.append(Shown(node: node, locked: lockedBy[node]))
        }
        return result
    }

    private static func hoverIDs(of item: MenuBarEntry) -> [String] {
        var ids: [String] = []
        if let id = item.defaultHoverID { ids.append(id) }
        for block in item.menuBar + item.columns.flatMap(\.blocks) {
            if let id = block.options["hoverPanel"], !id.isEmpty, !ids.contains(id) { ids.append(id) }
        }
        return ids
    }

    private static func subject(for node: StudioNode, world: StudioWorld) -> Block.Subject? {
        switch node {
        case let .pool(id): return .pool(id)
        case let .source(id):
            switch world.source(id)?.kind {
            case .machine?: return .machine(id)
            case .cloudCredits?: return .creditAccount(id)
            default: return nil
            }
        default: return nil
        }
    }

    private static func add(_ block: Block, showing subject: Block.Subject, to itemID: String, in document: StudioDocument) -> Result<StudioDocument, StudioRefusal> {
        var result = document
        guard let index = result.layout.items.firstIndex(where: { $0.id == itemID }) else {
            return .failure(StudioRefusal("That menu bar item no longer exists."))
        }
        let item = result.layout.items[index]
        let alreadyShown = (item.menuBar + item.columns.flatMap(\.blocks)).contains { $0.subject == subject }
        if !alreadyShown {
            result.layout.items[index].columns[0].blocks.append(block)
        }
        return .success(result)
    }

    /// Applies `change` to the configured pool behind `pool`, writing a pool hubbar made for a lone
    /// account to the config first so it keeps its name.
    private static func upserting(_ pool: Pool, in configured: [Config.Pool], _ change: (inout Config.Pool) -> Void) -> [Config.Pool] {
        var list = configured
        if let index = list.firstIndex(where: { $0.id == pool.id }) {
            change(&list[index])
        } else {
            var entry = Config.Pool(id: pool.id, name: pool.name, accounts: pool.accounts.map(\.rawValue), overflow: pool.overflow)
            change(&entry)
            list.append(entry)
        }
        return list
    }

    private static func dedupe(_ pools: [Config.Pool]) -> [Config.Pool] {
        pools.map { pool in
            var pool = pool
            var seen: Set<String> = []
            pool.accounts = pool.accounts.filter { seen.insert($0).inserted }
            return pool
        }
    }

    private static func blockTitle(_ kind: Block.Kind) -> String {
        switch kind {
        case .pools: "All pools"
        case .accounts: "All accounts"
        case .machines: "Machines"
        case .credits: "Credits"
        default: kind.rawValue
        }
    }
}

/// Undo and redo over whole studio documents. Changes that land close together (typing a name)
/// collapse into one step.
public struct StudioHistory: Sendable {
    public private(set) var undoStack: [StudioDocument] = []
    public private(set) var redoStack: [StudioDocument] = []
    private var lastRecord: Date?
    private let coalesce: TimeInterval
    private let limit: Int

    public init(coalesce: TimeInterval = 0.8, limit: Int = 100) {
        self.coalesce = coalesce
        self.limit = limit
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Notes that the document changed away from `before` at `now`.
    public mutating func record(_ before: StudioDocument, at now: Date) {
        defer { lastRecord = now }
        redoStack.removeAll()
        if let lastRecord, now.timeIntervalSince(lastRecord) < coalesce, !undoStack.isEmpty { return }
        undoStack.append(before)
        if undoStack.count > limit { undoStack.removeFirst() }
    }

    /// The document to go back to from `current`, if any.
    public mutating func undo(from current: StudioDocument) -> StudioDocument? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        lastRecord = nil
        return previous
    }

    /// The document to go forward to from `current`, if any.
    public mutating func redo(from current: StudioDocument) -> StudioDocument? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        lastRecord = nil
        return next
    }
}
