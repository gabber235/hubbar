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

/// What the studio edits through its wires: the configured budgets and the layout. Undo snapshots
/// this whole value, so a wire that changes a budget and one that changes the layout undo alike.
public struct StudioDocument: Equatable, Sendable {
    public var budgets: [Config.Budget]
    public var layout: Layout
    /// The sources as the config holds them, without their secrets.
    public var sources: [SourceConfig]

    public init(budgets: [Config.Budget], layout: Layout, sources: [SourceConfig] = []) {
        self.budgets = budgets
        self.layout = layout
        self.sources = sources
    }
}

/// The facts the wires read but never change: which sources exist and which accounts each owns.
public struct StudioWorld: Sendable {
    public var sources: [SourceConfig]
    public var accounts: [Account]
    /// The pool of the account in use, which blocks following "in use" show.
    public var inUsePoolID: String?
    /// The machine and the credit account that blocks with none picked show: the first with a
    /// reading. Nil before any has one; the first source of the kind will be it.
    public var firstMachineID: String?
    public var firstCreditID: String?

    public init(sources: [SourceConfig], accounts: [Account], inUsePoolID: String? = nil, firstMachineID: String? = nil, firstCreditID: String? = nil) {
        self.sources = sources
        self.accounts = accounts
        self.inUsePoolID = inUsePoolID
        self.firstMachineID = firstMachineID
        self.firstCreditID = firstCreditID
    }

    func first(_ kind: SourceConfig.Kind) -> SourceConfig? {
        let shown = kind == .machine ? firstMachineID : firstCreditID
        return shown.flatMap(source) ?? sources.first { $0.kind == kind }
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
        /// The budget pays from the credit source once its accounts run out.
        case credits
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
public struct StudioRefusal: LocalizedError, Equatable, Sendable {
    public let message: String
    public var errorDescription: String? { message }

    public init(_ message: String) {
        self.message = message
    }
}

/// The wire rules of the studio canvas, as plain functions on a `StudioDocument`.
public enum StudioLinks {
    /// Every wire the document implies.
    public static func links(in document: StudioDocument, world: StudioWorld) -> [StudioLink] {
        let pools = Pool.resolve(budgets: document.budgets, accounts: world.accounts)
        let poolIDs = Set(pools.map(\.id))
        var links: [StudioLink] = []

        for pool in pools {
            let owners = Set(world.accounts.filter { pool.accounts.contains($0.id) }.compactMap(\.sourceID))
            for owner in owners.sorted() where world.source(owner) != nil {
                links.append(StudioLink(from: .source(owner), to: .pool(pool.id), kind: .members))
            }
            if let credits = pool.credits, world.source(credits) != nil {
                links.append(StudioLink(from: .source(credits), to: .pool(pool.id), kind: .credits))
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
            let linked = hoverIDs(of: item).filter { id in document.layout.hoverPanels.contains(where: { $0.id == id }) }
            for hoverID in linked {
                links.append(StudioLink(from: .item(item.id), to: .hover(hoverID), kind: .hover))
            }
            // With no panel picked, the item's rows still open the layout's panel for what they are
            // about, so that wire is shown but cannot be removed.
            let topics = Set((item.menuBar + item.columns.flatMap(\.blocks)).filter(\.isList).compactMap { $0.subject.topic == .account ? .budget : $0.subject.topic })
            let fallbacks = document.layout.hoverPanels.filter { panel in
                (topics.isEmpty ? [.budget] : topics).contains { document.layout.hoverPanel(about: $0)?.id == panel.id }
            }
            for fallback in linked.isEmpty ? fallbacks : [] {
                links.append(StudioLink(
                    from: .item(item.id),
                    to: .hover(fallback.id),
                    kind: .hover,
                    locked: "A menu bar item with no panel linked opens this one. Link another panel to change it."
                ))
            }
        }
        return links
    }

    /// The document with a wire drawn from `from` to `to`, or why that wire makes no sense.
    public static func connect(_ from: StudioNode, to: StudioNode, in document: StudioDocument, world: StudioWorld) -> Result<StudioDocument, StudioRefusal> {
        let pools = Pool.resolve(budgets: document.budgets, accounts: world.accounts)
        var result = document
        switch (from, to) {
        case let (.source(sourceID), .pool(poolID)):
            guard let source = world.source(sourceID) else { return .failure(StudioRefusal("That source no longer exists.")) }
            if source.kind == .cloudCredits { return payFromCredits(source, in: poolID, of: document, pools: pools) }
            let members = world.accounts(of: sourceID)
            guard !members.isEmpty else {
                if source.kind == .machine {
                    return .failure(StudioRefusal("\(source.displayName) has no accounts for a budget. Link it to a menu bar item instead."))
                }
                return .failure(StudioRefusal("\(source.displayName) has no accounts yet. Wait until it connects."))
            }
            guard let pool = pools.first(where: { $0.id == poolID }) else { return .failure(StudioRefusal("That budget no longer exists.")) }
            var budgets = document.budgets
            let target = step(of: poolID, in: budgets)
            if let target, case .credits = budgets[target.budget].steps[target.step] {
                return .failure(StudioRefusal("\(pool.name) pays from credits at this step, so it holds no accounts."))
            }
            // A pool is one provider's budget, and an account a person already put in a pool stays
            // there: the wire only gathers the source's accounts of the pool's provider that sit
            // in pools of their own.
            let owned = world.accounts.filter { $0.sourceID == sourceID }
            let providers = Set(world.accounts.filter { pool.accounts.contains($0.id) }.map(\.provider))
            let matching = owned.filter { providers.isEmpty || providers.contains($0.provider) }
            if providers.isEmpty, Set(matching.map(\.provider)).count > 1 {
                return .failure(StudioRefusal("\(source.displayName) has accounts from more than one provider. Pick the ones this budget holds in its panel."))
            }
            guard !matching.isEmpty else {
                return .failure(StudioRefusal("\(source.displayName) has no accounts of this budget's provider."))
            }
            let placed = Set(budgets.indices.flatMap { index in
                budgets[index].steps.indices.flatMap { stepIndex -> [String] in
                    guard target != StepRef(budget: index, step: stepIndex), case let .accounts(ids) = budgets[index].steps[stepIndex] else { return [] }
                    return ids
                }
            })
            let joining = matching.map(\.id.rawValue).filter { !placed.contains($0) && !pool.accounts.map(\.rawValue).contains($0) }
            if joining.isEmpty {
                if matching.allSatisfy({ pool.accounts.contains($0.id) }) { return .success(document) }
                return .failure(StudioRefusal("\(source.displayName)'s accounts are already in other budgets. Move single accounts in the budget's panel."))
            }
            let ref = target ?? own(pool, in: &budgets)
            if case let .accounts(ids) = budgets[ref.budget].steps[ref.step] {
                budgets[ref.budget].steps[ref.step] = .accounts(ids + joining)
            }
            result.budgets = budgets

        case let (.pool(fromID), .pool(toID)):
            guard fromID != toID else { return .failure(StudioRefusal("A budget cannot hand over to itself.")) }
            guard let pool = pools.first(where: { $0.id == fromID }), let target = pools.first(where: { $0.id == toID }) else {
                return .failure(StudioRefusal("That budget no longer exists."))
            }
            if Pool.chain(from: target, in: pools).contains(where: { $0.id == fromID }) {
                return .failure(StudioRefusal("\(target.name) already hands over to \(pool.name), so this would go in a circle."))
            }
            // Overflow is a budget's last step, naming the budget that takes over as a whole.
            var budgets = document.budgets
            let next: String
            if let ref = step(of: toID, in: budgets) {
                guard ref.step == 0 else {
                    return .failure(StudioRefusal("\(target.name) is a later step of its budget. Link to that budget's first step instead."))
                }
                next = budgets[ref.budget].id
            } else {
                next = budgets[own(target, in: &budgets).budget].id
            }
            let ref = step(of: fromID, in: budgets) ?? own(pool, in: &budgets)
            var steps = budgets[ref.budget].steps
            if case .budget? = steps.last { steps.removeLast() }
            steps.append(.budget(next))
            budgets[ref.budget].steps = steps
            if let problem = Config.Budget.problem(in: budgets) { return .failure(StudioRefusal(problem)) }
            guard isLastStep(ref, in: budgets) else {
                return .failure(StudioRefusal("\(pool.name) already hands over to the next step of its budget. Change the budget's steps to change that."))
            }
            result.budgets = budgets

        case let (.pool(poolID), .item(itemID)):
            guard pools.contains(where: { $0.id == poolID }) else { return .failure(StudioRefusal("That budget no longer exists.")) }
            return show(from, in: itemID, of: result, world: world)

        case let (.source(sourceID), .item(itemID)):
            guard let source = world.source(sourceID) else { return .failure(StudioRefusal("That source no longer exists.")) }
            guard source.kind == .machine || source.kind == .cloudCredits else {
                return .failure(StudioRefusal("Quotas reach a menu through a budget. Link \(source.displayName) to a budget, then the budget to the menu bar item."))
            }
            return show(from, in: itemID, of: result, world: world)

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
        let pools = Pool.resolve(budgets: document.budgets, accounts: world.accounts)
        var result = document
        switch (link.kind, link.from, link.to) {
        case let (.members, .source(sourceID), .pool(poolID)):
            let members = world.accounts(of: sourceID)
            guard let ref = step(of: poolID, in: document.budgets), case let .accounts(ids) = document.budgets[ref.budget].steps[ref.step] else {
                return .failure(StudioRefusal("Every account shows up on its own until it is in a budget. Link the source to a budget to move it."))
            }
            result.budgets[ref.budget].steps[ref.step] = .accounts(ids.filter { !members.contains($0) })

        case let (.credits, .source(sourceID), .pool(poolID)):
            guard let ref = step(of: poolID, in: document.budgets), document.budgets[ref.budget].steps[ref.step] == .credits(sourceID) else {
                return .failure(StudioRefusal("That budget no longer pays from these credits."))
            }
            result.budgets = document.budgets.removingStep(ref.step, from: document.budgets[ref.budget].id)

        case let (.overflow, .pool(poolID), _):
            guard let pool = pools.first(where: { $0.id == poolID }) else { return .failure(StudioRefusal("That budget no longer exists.")) }
            guard let ref = step(of: poolID, in: document.budgets), isLastStep(ref, in: document.budgets) else {
                return .failure(StudioRefusal("\(pool.name) hands over to the next step of its budget. Change the budget's steps to change that."))
            }
            if case .budget? = result.budgets[ref.budget].steps.last { result.budgets[ref.budget].steps.removeLast() }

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
                for i in blocks.indices where blocks[i].hoverPanelID == hoverID {
                    blocks[i].hoverPanelID = nil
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

    /// The document with the budget paying from `source` once its accounts run out: its last step.
    private static func payFromCredits(_ source: SourceConfig, in poolID: String, of document: StudioDocument, pools: [Pool]) -> Result<StudioDocument, StudioRefusal> {
        guard let pool = pools.first(where: { $0.id == poolID }) else { return .failure(StudioRefusal("That budget no longer exists.")) }
        var budgets = document.budgets
        let budget = budgets[(step(of: poolID, in: budgets) ?? own(pool, in: &budgets)).budget]
        switch budget.steps.last {
        case .credits(source.id): return .success(document)
        case .credits: return .failure(StudioRefusal("\(budget.name) already pays from other credits. Remove that step first."))
        case .budget: return .failure(StudioRefusal("\(budget.name) already hands over to another budget. Remove that step first."))
        case .accounts, nil: break
        }
        return .success(StudioDocument(budgets: budgets.addingCredits(source.id, to: budget.id), layout: document.layout))
    }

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
            switch block.subject {
            case let .one(.budget, id):
                if poolIDs.contains(id) { specific.append(.pool(id)) }
            case let .one(.machine, id), let .one(.credit, id):
                if world.source(id) != nil { specific.append(.source(id)) }
            case .each(.budget), .all(.budget), .each(.account), .all(.account):
                let name = block.subject.topic == .budget ? "Budgets" : "Accounts"
                for id in poolIDs.sorted() { lock(.pool(id), "The \(name) block in this menu shows every budget. Remove that block to unlink.") }
            case .each(.machine), .all(.machine):
                for source in world.sources where source.kind == .machine {
                    lock(.source(source.id), "The Machines block in this menu shows every machine. Remove that block to unlink.")
                }
            case .each(.credit), .all(.credit):
                for source in world.sources where source.kind == .cloudCredits {
                    lock(.source(source.id), "The Credits block in this menu shows every credit provider. Remove that block to unlink.")
                }
            case .follow(.machine):
                if let first = world.first(.machine) {
                    lock(.source(first.id), "A block in this menu shows the first machine. Pick a machine for that block to unlink this one.")
                }
            case .follow(.credit):
                if let first = world.first(.cloudCredits) {
                    lock(.source(first.id), "A block in this menu shows the first credit provider. Pick one for that block to unlink this one.")
                }
            case .follow(.budget), .follow(.account):
                if let active = world.inUsePoolID, poolIDs.contains(active) {
                    lock(.pool(active), "A block in this menu follows the budget in use. Pick a budget for that block to unlink this one.")
                }
            case .one(.account, _), .unknown: break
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
            if let id = block.hoverPanelID, !ids.contains(id) { ids.append(id) }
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

    /// The block a wire from `node` puts in a menu: the one place that decides what shows a budget,
    /// a machine or a credit account.
    static func block(showing node: StudioNode, world: StudioWorld) -> Block? {
        guard let subject = subject(for: node, world: world) else { return nil }
        let metric: Metric = switch subject.topic {
        case .machine: .cpu
        case .credit: .balance
        case .budget, .account, nil: .outlook
        }
        return Block(metric, about: subject, width: .wide)
    }

    /// The document with a block showing `node` in the menu, unless one already names it.
    private static func show(_ node: StudioNode, in itemID: String, of document: StudioDocument, world: StudioWorld) -> Result<StudioDocument, StudioRefusal> {
        var result = document
        guard let index = result.layout.items.firstIndex(where: { $0.id == itemID }), let block = block(showing: node, world: world) else {
            return .failure(StudioRefusal("That menu bar item no longer exists."))
        }
        let item = result.layout.items[index]
        if !(item.menuBar + item.columns.flatMap(\.blocks)).contains(where: { $0.subject == block.subject }) {
            result.layout.items[index].columns[0].blocks.append(block)
        }
        return .success(result)
    }

    /// A step of a budget, by index into the budgets and into that budget's steps.
    private struct StepRef: Equatable {
        let budget: Int
        let step: Int
    }

    /// The budget step a canvas pool plays out, or nil for a pool hubbar made for a lone account.
    private static func step(of poolID: String, in budgets: [Config.Budget]) -> StepRef? {
        Config.Budget.step(ofPool: poolID, in: budgets).map { StepRef(budget: $0.budget, step: $0.step) }
    }

    /// Whether `ref` is the budget's last step that plays out as a pool, the one its overflow leaves.
    private static func isLastStep(_ ref: StepRef, in budgets: [Config.Budget]) -> Bool {
        let steps = budgets[ref.budget].steps
        return steps.indices.last { index in
            if case .budget = steps[index] { return false }
            return true
        } == ref.step
    }

    /// Writes a pool hubbar made for a lone account to the budgets as a budget of its own, so it
    /// keeps its name, and returns its one step.
    private static func own(_ pool: Pool, in budgets: inout [Config.Budget]) -> StepRef {
        budgets.append(Config.Budget(lone: pool))
        return StepRef(budget: budgets.count - 1, step: 0)
    }
}

/// Undo and redo over whole studio documents. Changes that land close together (a drag, typing a
/// name) collapse into one step, unless a change is marked separate: a finished edit or a single
/// action such as saving a view always stands alone, so Command Z never takes back two at once.
public struct StudioHistory: Sendable {
    /// A document to go to, and the secrets of sources it has that the one after or before it lacks.
    private struct Step {
        var document: StudioDocument
        var secrets: RemovedSecrets
    }

    private var undoSteps: [Step] = []
    private var redoSteps: [Step] = []
    public var undoStack: [StudioDocument] { undoSteps.map(\.document) }
    public var redoStack: [StudioDocument] { redoSteps.map(\.document) }
    private var lastRecord: Date?
    private let coalesce: TimeInterval
    private let limit: Int

    public init(coalesce: TimeInterval = 0.8, limit: Int = 100) {
        self.coalesce = coalesce
        self.limit = limit
    }

    public var canUndo: Bool { !undoSteps.isEmpty }
    public var canRedo: Bool { !redoSteps.isEmpty }

    /// Notes that the document changed away from `before` at `now`. A `separate` change neither
    /// joins the step before it nor lets the next change join it. `removed` is what the sources it
    /// took away had, held for as long as the step can be undone.
    public mutating func record(_ before: StudioDocument, at now: Date, separate: Bool = false, removed: RemovedSecrets = RemovedSecrets()) {
        defer { lastRecord = separate ? nil : now }
        redoSteps.removeAll()
        if !separate, let lastRecord, now.timeIntervalSince(lastRecord) < coalesce, !undoSteps.isEmpty {
            return undoSteps[undoSteps.count - 1].secrets.add(removed)
        }
        undoSteps.append(Step(document: before, secrets: removed))
        if undoSteps.count > limit { undoSteps.removeFirst() }
    }

    /// The document to go back to from `current`, if any. Steps that match `current` (edits that
    /// returned to where they started) are skipped, so every undo changes something.
    public mutating func undo(from current: StudioDocument) -> StudioDocument? {
        undo(from: current) { _, _ in RemovedSecrets() }
    }

    /// The document to go forward to from `current`, if any.
    public mutating func redo(from current: StudioDocument) -> StudioDocument? {
        redo(from: current) { _, _ in RemovedSecrets() }
    }

    /// Goes back once `put` has put the document there, with the secrets of the sources that return.
    /// It gives those of the sources that go, for the way back, or nil when it could not: then
    /// nothing moves, and the step can be tried again.
    public mutating func undo(from current: StudioDocument, put: (StudioDocument, RemovedSecrets) -> RemovedSecrets?) -> StudioDocument? {
        Self.go(&undoSteps, &redoSteps, from: current, &lastRecord, put)
    }

    /// Goes forward, as `undo` goes back.
    public mutating func redo(from current: StudioDocument, put: (StudioDocument, RemovedSecrets) -> RemovedSecrets?) -> StudioDocument? {
        Self.go(&redoSteps, &undoSteps, from: current, &lastRecord, put)
    }

    private static func go(
        _ steps: inout [Step], _ other: inout [Step], from current: StudioDocument, _ lastRecord: inout Date?,
        _ put: (StudioDocument, RemovedSecrets) -> RemovedSecrets?
    ) -> StudioDocument? {
        while steps.last?.document == current { steps.removeLast() }
        guard let step = steps.last, let removed = put(step.document, step.secrets) else { return nil }
        steps.removeLast()
        other.append(Step(document: current, secrets: removed))
        lastRecord = nil
        return step.document
    }
}
