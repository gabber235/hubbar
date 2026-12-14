import Foundation
@testable import HubbarCore
@testable import HubbarUI
import SwiftUI
import Testing

/// A budget or source that goes takes its card's saved position with it, so the layout keeps no
/// spots for boxes that are not there.
@MainActor
struct StudioPositionCleanupTests {
    private func account(_ id: String) -> Account {
        Account(id: AccountID(rawValue: id), provider: .claude, label: "\(id)@example.com", status: .active, requestsServed: 0, recentRequests: [])
    }

    /// Deleting a budget drops its card's position in the same step; other cards keep theirs.
    @Test func aDeletedBudgetTakesItsPosition() {
        var layout = Layout.standard
        layout.canvas[.pool("spare")] = CanvasPoint(x: 1, y: 2)
        layout.canvas[.pool("main")] = CanvasPoint(x: 3, y: 4)
        layout.canvas[.source("hub")] = CanvasPoint(x: 5, y: 6)
        let budgets = [
            Config.Budget(id: "main", name: "Main", steps: [.accounts(["a"])]),
            Config.Budget(id: "spare", name: "Spare", steps: [.accounts(["b"])]),
        ]
        let world = StudioWorld(sources: [], accounts: [account("a"), account("b")])

        let next = StudioDocument(budgets: budgets, layout: layout).with(budgets: budgets.deletingBudget("spare"), world: world)

        #expect(next.layout.canvas[.pool("spare")] == nil)
        #expect(next.layout.canvas[.pool("main")] == CanvasPoint(x: 3, y: 4))
        #expect(next.layout.canvas[.source("hub")] == CanvasPoint(x: 5, y: 6))
    }

    /// A budget named after an account (a lone account's pool that was given a name) keeps the
    /// position, since that account's own card comes back under the same id.
    @Test func aBudgetNamedAfterAnAccountKeepsItsPosition() {
        var layout = Layout.standard
        layout.canvas[.pool("a")] = CanvasPoint(x: 1, y: 2)
        let budgets = [Config.Budget(id: "a", name: "Named", steps: [.accounts(["a"])])]
        let world = StudioWorld(sources: [], accounts: [account("a")])

        let next = StudioDocument(budgets: budgets, layout: layout).with(budgets: [], world: world)

        #expect(next.layout.canvas[.pool("a")] == CanvasPoint(x: 1, y: 2))
    }

    /// Deleting a budget in the studio drops its position, and undo puts both back.
    @Test func undoPutsTheBudgetAndItsPositionBack() {
        let budgets = [
            Config.Budget(id: "main", name: "Main", steps: [.accounts(["a"])]),
            Config.Budget(id: "spare", name: "Spare", steps: [.accounts(["b"])]),
        ]
        var layout = Layout.standard
        layout.canvas[.pool("spare")] = CanvasPoint(x: 1, y: 2)
        let start = StudioDocument(budgets: budgets, layout: layout)
        let target = StudioEditorTests.Target(start)
        let editor = StudioEditor()
        let world = StudioWorld(sources: [], accounts: [account("a"), account("b")])

        editor.applyAlone(.success(start.with(budgets: budgets.deletingBudget("spare"), world: world)), over: start, write: target.write)
        editor.changed(from: start, to: target.document)
        #expect(target.document.layout.canvas[.pool("spare")] == nil)

        #expect(editor.undo(from: target.document, write: target.write))
        #expect(target.document == start)
    }

    /// Removing a source drops its position, without an undo step of its own: the source itself
    /// is not on the undo history, so that step would undo nothing anyone can see.
    @Test func aRemovedSourceTakesItsPositionWithoutAnUndoStep() {
        let content = StudioAndBlocksViewTests().richContent()
        var layout = content.layout
        let source = content.sources[0].id
        layout.canvas[.source(source)] = CanvasPoint(x: 1, y: 2)
        var removed: [String] = []
        let studio = InfiniteCanvasStudio(
            layout: Binding(get: { layout }, set: { layout = $0 }),
            content: content,
            actions: StudioActions(deleteSource: { id in
                removed.append(id)
                return nil
            })
        )

        #expect(studio.removeSource(source))
        #expect(removed == [source])
        #expect(layout.canvas[.source(source)] == nil)
    }

    /// The tidy write after a source goes is no undo step.
    @Test func aTidyIsNoUndoStep() {
        var layout = Layout.standard
        layout.canvas[.source("gone")] = CanvasPoint(x: 1, y: 2)
        let start = StudioDocument(budgets: [], layout: layout)
        let target = StudioEditorTests.Target(start)
        let editor = StudioEditor()
        var tidied = layout
        tidied.canvas[.source("gone")] = nil

        editor.tidy(tidied, over: start, write: target.write)
        editor.changed(from: start, to: target.document)

        #expect(target.document.layout == tidied)
        #expect(!editor.history.canUndo)
    }

    /// A source the app refused to remove, or a studio with no way to remove one, keeps its
    /// position.
    @Test func aSourceThatStaysKeepsItsPosition() {
        let content = StudioAndBlocksViewTests().richContent()
        var layout = content.layout
        let source = content.sources[0].id
        layout.canvas[.source(source)] = CanvasPoint(x: 1, y: 2)
        let binding = Binding(get: { layout }, set: { layout = $0 })

        let refusing = InfiniteCanvasStudio(layout: binding, content: content, actions: StudioActions(deleteSource: { _ in "No" }))
        #expect(!refusing.removeSource(source))
        let without = InfiniteCanvasStudio(layout: binding, content: content)
        #expect(!without.removeSource(source))

        #expect(layout.canvas[.source(source)] == CanvasPoint(x: 1, y: 2))
    }
}
