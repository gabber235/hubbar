import HubbarCore
import SwiftUI

/// Budgets on the studio canvas: one card per budget, which opens in place to edit its stack, and
/// a small card for each account in no budget.
extension InfiniteCanvasStudio {
    /// The pools that get a card: each budget's first step, and each lone account's pool.
    func cardPools(in preview: MenuContent) -> [Pool] {
        StudioCanvas.cardPools(preview.pools, budgets: document.budgets)
    }

    @ViewBuilder
    func poolNode(_ pool: Pool, shownLayout: HubbarCore.Layout, preview: MenuContent) -> some View {
        let node = StudioNode.pool(pool.id)
        let pos = position(for: node, in: shownLayout, preview: preview)
        let budgets = document.budgets
        Group {
            if let budget = budgets.budget(pool.id) {
                let open = selection == .pool(pool.id)
                BudgetCanvasCard(
                    budget: budget,
                    budgets: budgets,
                    content: preview,
                    open: open,
                    portY: Self.portY(for: node),
                    onSelect: {
                        editor.notice = nil
                        selection = .pool(pool.id)
                    },
                    edit: editBudgets,
                    wire: wirePort(for: node, in: shownLayout, preview: preview)
                )
            } else {
                PoolCanvasCard(
                    pool: pool,
                    content: preview,
                    selected: selection == .pool(pool.id),
                    portY: Self.portY(for: node),
                    onSelect: { selection = .pool(pool.id) },
                    wire: wirePort(for: node, in: shownLayout, preview: preview)
                )
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { nodeSizes[node] = $0 }
        .findable(node.id)
        .offset(x: pos.x, y: pos.y)
        .gesture(nodeDragGesture(node: node, startPos: pos))
        // The open card draws above every other node, so its editor is never covered.
        .zIndex(selection == .pool(pool.id) && budgets.budget(pool.id) != nil ? 10 : 0)
    }

    /// What stays selected once undo or redo put a step back: an open budget card stays open while
    /// its budget is still there, so its edits can be undone one by one; anything else closes.
    var keptAfterHistoryStep: StudioSelection? {
        if case let .pool(id) = selection, document.budgets.budget(id) != nil { return selection }
        return nil
    }

    /// Saves an edit of the budgets, made on them as they are now, as an undo step of its own.
    /// Blocks about steps the edit renumbers follow them in the same step. A budget that goes
    /// closes its card.
    func editBudgets(_ change: ([Config.Budget]) -> [Config.Budget]) {
        let current = document
        let next = change(current.budgets)
        guard editor.applyAlone(.success(current.with(budgets: next, world: world)), over: current, write: write) != nil else { return }
        if case let .pool(id) = selection, current.budgets.budget(id) != nil, next.budget(id) == nil { selection = nil }
    }
}
