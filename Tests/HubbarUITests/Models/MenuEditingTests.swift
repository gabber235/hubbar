import Foundation
@testable import HubbarCore
import HubbarSample
import HubbarStage
@testable import HubbarUI
import SwiftUI
import Testing

@MainActor
struct MenuEditingTests {
    /// The menu card's edits change the layout the studio edits: add, move and remove a column,
    /// and switch between columns and pages.
    @Test func theMenuCardsEditsChangeTheLayout() {
        let content = Sample.small
        var layout = content.layout
        let studio = InfiniteCanvasStudio(layout: Binding(get: { layout }, set: { layout = $0 }), content: content)
        let edits = studio.menuCardEdits(for: "main")
        let before = layout.items[0].columns.map(\.id)

        edits.addColumn()
        let added = layout.items[0].columns.map(\.id)
        #expect(added.count == before.count + 1 && Array(added.prefix(before.count)) == before)
        let newColumn = added[added.count - 1]

        edits.moveColumn(newColumn, -1)
        #expect(layout.items[0].columns.map(\.id).firstIndex(of: newColumn) == added.count - 2)

        edits.removeColumn(newColumn)
        #expect(layout.items[0].columns.map(\.id) == before)

        let shown = layout.items[0].presentation
        edits.togglePresentation()
        #expect(layout.items[0].presentation != shown)

        // Opening the library changes the studio's own state only, not the layout.
        let unchanged = layout
        edits.openLibrary(StudioBlockDrag.DropTarget(target: .column(itemID: "main", columnID: before[0]), index: 0), .zero)
        #expect(layout == unchanged)
    }

    @Test func menusLinkTheMachinesAndCreditProvidersTheyShow() {
        let content = Sample.small
        let colsEntry = MenuBarEntry(
            id: "dash",
            name: "Dashboard",
            menuBar: [
                Block(.name, width: .compact),
                Block(.cpu, about: .machine("mac-studio"), width: .compact),
                Block(.memory, about: .machine("mac-studio"), width: .compact),
                Block(.balance, about: .creditAccount("openrouter"), width: .compact),
            ],
            columns: [
                MenuColumn(id: "c1", title: "Quotas", width: 320, blocks: [Block(.outlook, width: .wide), Block(each: .budget)]),
                MenuColumn(id: "c2", title: "Infra", width: 320, blocks: [
                    Block(each: .machine),
                    Block(.cpu, about: .machine("mac-studio")),
                    Block(.memory, about: .machine("mac-studio")),
                    Block(shows: [.init(.threads), .init(.processes)], subject: .machine("mac-studio"), width: .wide),
                    Block(each: .credit),
                    Block(.balance, about: .creditAccount("openrouter")),
                    Block(.burn, about: .creditAccount("openrouter")),
                    Block(.breakdown, about: .creditAccount("openrouter"), width: .wide),
                ]),
            ],
            presentation: .columns,
            defaultHoverID: "pool-default"
        )

        #expect(MenuBarStrip.shows(blocks: colsEntry.menuBar, content: content))
        #expect(!MenuBarStrip.summary(blocks: colsEntry.menuBar, content: content).isEmpty)

        // The menu's machine and credit blocks show up as wires from those sources. Its Machines and
        // Credits blocks list every source, so removing the wire alone could not unlink them.
        var graphLayout = content.layout
        graphLayout.items = [colsEntry]
        let world = StudioWorld(sources: content.sources, accounts: content.accounts)
        let wires = StudioLinks.links(in: StudioDocument(budgets: [], layout: graphLayout), world: world)
        #expect(wires.contains { $0.from == .source("mac-studio") && $0.to == .item("dash") && $0.locked?.contains("Machines") == true })
        #expect(wires.contains { $0.from == .source("openrouter") && $0.to == .item("dash") && $0.locked?.contains("Credits") == true })

        // Inserting into a nonexistent target returns nil instead of silently dropping the block.
        #expect(graphLayout.insert(Block(.outlook), into: .column(itemID: "dash", columnID: "deleted"), at: 0) == nil)
    }
}
