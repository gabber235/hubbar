import Foundation

/// The wires as the canvas draws them: one card per budget, so every pool a budget plays out as
/// (`claude`, `claude/2`, ...) is that budget's card. `StudioLinks` keeps the rules; this only maps
/// step pools to their budget's card on the way in and out.
public enum StudioCanvas {
    /// The pool id of the card that draws `poolID`: its budget's id, or its own for a lone account.
    public static func cardID(ofPool poolID: String, in budgets: [Config.Budget]) -> String {
        Config.Budget.step(ofPool: poolID, in: budgets).map { budgets[$0.budget].id } ?? poolID
    }

    /// The pools that get a card: each budget's first step, and each lone account's pool.
    public static func cardPools(_ pools: [Pool], budgets: [Config.Budget]) -> [Pool] {
        pools.filter { cardID(ofPool: $0.id, in: budgets) == $0.id }
    }

    /// Every wire the document implies, between cards. Wires that land on several steps of one
    /// budget become one; the steps' own hand overs inside a budget are no wire. A wire is locked
    /// when any setting behind it cannot be removed.
    public static func links(in document: StudioDocument, world: StudioWorld) -> [StudioLink] {
        var order: [String] = []
        var merged: [String: StudioLink] = [:]
        for link in StudioLinks.links(in: document, world: world) {
            guard let mapped = card(link, in: document.budgets) else { continue }
            if let earlier = merged[mapped.id] {
                if earlier.locked == nil, mapped.locked != nil { merged[mapped.id] = mapped }
            } else {
                order.append(mapped.id)
                merged[mapped.id] = mapped
            }
        }
        return order.compactMap { merged[$0] }
    }

    /// The document with a wire drawn between two cards. A wire from a budget's card to another
    /// budget leaves from its last step, where the budget runs out.
    public static func connect(_ from: StudioNode, to: StudioNode, in document: StudioDocument, world: StudioWorld) -> Result<StudioDocument, StudioRefusal> {
        var start = from
        if case let .pool(id) = from, case .pool = to, let budget = document.budgets.budget(id),
           let last = budget.steps.indices.last(where: { if case .budget = budget.steps[$0] { false } else { true } }) {
            start = .pool(Pool.stepID(budget: id, index: last))
        }
        return StudioLinks.connect(start, to: to, in: document, world: world)
    }

    /// The document with a card's wire removed: every setting behind it, one after the other.
    /// Members wires that empty an accounts step take the step with them.
    public static func disconnect(_ link: StudioLink, in document: StudioDocument, world: StudioWorld) -> Result<StudioDocument, StudioRefusal> {
        if let locked = link.locked { return .failure(StudioRefusal(locked)) }
        let behind = StudioLinks.links(in: document, world: world).filter { card($0, in: document.budgets)?.id == link.id }
        guard !behind.isEmpty else { return .failure(StudioRefusal("This wire cannot be removed.")) }
        var result = document
        for setting in behind {
            switch StudioLinks.disconnect(setting, in: result, world: world) {
            case let .success(next): result = next
            case let .failure(refusal): return .failure(refusal)
            }
        }
        // Accounts steps the wire emptied go, and blocks about steps that moved follow them.
        let cleaned = result.budgets.droppingStepsEmptied(since: document.budgets)
        return .success(StudioDocument(budgets: result.budgets, layout: result.layout).with(budgets: cleaned, world: world))
    }

    /// `link` between cards, or nil when it joins two steps of one budget.
    private static func card(_ link: StudioLink, in budgets: [Config.Budget]) -> StudioLink? {
        let from = card(link.from, in: budgets)
        let to = card(link.to, in: budgets)
        if link.kind == .overflow, from == to { return nil }
        return StudioLink(from: from, to: to, kind: link.kind, locked: link.locked)
    }

    private static func card(_ node: StudioNode, in budgets: [Config.Budget]) -> StudioNode {
        if case let .pool(id) = node { return .pool(cardID(ofPool: id, in: budgets)) }
        return node
    }
}
