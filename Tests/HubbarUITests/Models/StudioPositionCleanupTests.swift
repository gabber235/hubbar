import Foundation
@testable import HubbarCore
import HubbarSample
import HubbarStage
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

    /// A studio over a config held here, with one thing picked.
    private final class Rig {
        var layout: HubbarCore.Layout
        var sources: [SourceConfig]
        var refusal: String?
        let content = Sample.small

        init() {
            layout = content.layout
            sources = content.sources
            layout.canvas[.source(content.sources[0].id)] = CanvasPoint(x: 1, y: 2)
        }

        @MainActor func studio(picked: [StudioSelection]) -> InfiniteCanvasStudio {
            InfiniteCanvasStudio(
                layout: Binding(get: { self.layout }, set: { self.layout = $0 }),
                content: content,
                actions: StudioActions(replaceSources: { [self] next, _ in
                    if let refusal { return .failure(StudioRefusal(refusal)) }
                    sources = next
                    return .success(RemovedSecrets())
                }),
                picked: picked
            )
        }
    }

    /// Removing a source drops its position in the same step.
    @Test func aRemovedSourceTakesItsPosition() {
        let rig = Rig(), source = rig.sources[0].id
        rig.studio(picked: [.source(source)]).removePicked()
        #expect(!rig.sources.contains { $0.id == source })
        #expect(rig.layout.canvas[.source(source)] == nil)
    }

    /// Undo puts a removed source and its position back as one step.
    @Test func undoPutsTheSourceAndItsPositionBack() {
        let content = Sample.small, source = content.sources[0].id
        var layout = content.layout
        layout.canvas[.source(source)] = CanvasPoint(x: 1, y: 2)
        let start = StudioDocument(budgets: [], layout: layout, sources: content.sources)
        let target = StudioEditorTests.Target(start), editor = StudioEditor()
        var next = start
        next.sources.removeAll { $0.id == source }
        next.layout.canvas[.source(source)] = nil

        editor.applyAlone(.success(next), over: start, write: target.write)
        editor.changed(from: start, to: target.document)
        #expect(target.document == next)
        #expect(editor.undo(from: target.document, write: target.write))
        #expect(target.document == start)
    }

    /// A source the app refused to remove keeps its position.
    @Test func aSourceThatStaysKeepsItsPosition() {
        let rig = Rig(), source = rig.sources[0].id
        rig.refusal = "No"
        rig.studio(picked: [.source(source)]).removePicked()
        #expect(rig.sources.contains { $0.id == source })
        #expect(rig.layout.canvas[.source(source)] == CanvasPoint(x: 1, y: 2))
    }
}
