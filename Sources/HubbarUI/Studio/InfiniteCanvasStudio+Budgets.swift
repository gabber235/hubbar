import HubbarCore
import SwiftUI

/// Budgets on the studio canvas: one card per budget, which opens in place to edit its stack, and
/// a small card for each account in no budget.
extension InfiniteCanvasStudio {
    @ViewBuilder
    func poolCard(_ pool: Pool, _ scene: StudioScene) -> some View {
        let node = StudioNode.pool(pool.id)
        if let budget = scene.budgets.budget(pool.id) {
            BudgetCanvasCard(
                budget: budget,
                budgets: scene.budgets,
                content: scene.content,
                open: selection == .pool(pool.id),
                picked: pick.contains(.pool(pool.id)),
                portY: StudioScene.portY(node),
                onSelect: { click(.pool(pool.id)) },
                edit: editBudgets,
                wire: wirePort(for: node)
            )
        } else {
            PoolCanvasCard(
                pool: pool,
                content: scene.content,
                selected: pick.contains(.pool(pool.id)),
                portY: StudioScene.portY(node),
                onSelect: { click(.pool(pool.id)) },
                wire: wirePort(for: node)
            )
        }
    }

    /// Once undo or redo put a step back, an open budget card stays open while its budget is still
    /// there, so its edits can be undone one by one. Any other editor closes, since it may hold
    /// drafts of what was just taken back; what is picked stays picked.
    func keepAfterHistoryStep() {
        if case let .pool(id) = selection, document.budgets.budget(id) != nil { return }
        pick = .several(pick.items)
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
