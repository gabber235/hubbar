import Foundation
import Testing
@testable import HubbarCore
@testable import HubbarUI

struct StudioLayoutTests {
    @Test func supportsMultipleMenuBarItemsColumnsPagesAndHoverPanels() throws {
        var layout = Layout.standard
        let secondID = layout.addMenuBarItem(
            name: "Machines",
            menuBar: [Block(kind: .machineCPU, subject: .machine("mac-studio"), width: .compact)],
            blocks: [Block(kind: .machines, width: .wide)],
            presentation: .pages
        )
        #expect(layout.items.count == 2)
        #expect(layout.items[1].presentation == .pages)

        let col2Optional = layout.addColumn(to: secondID, title: "Processes", width: 360)
        let col2 = try #require(col2Optional)
        let colTarget = SurfaceTarget.column(itemID: secondID, columnID: col2)
        let insertedOptional = layout.insert(.machineProcesses, into: colTarget, at: 0, subject: .machine("mac-studio"))
        let inserted = try #require(insertedOptional)
        #expect(layout.locateAnywhere(inserted)?.target == colTarget)
        #expect(layout.block(inserted)?.subject == .machine("mac-studio"))

        let hoverID = layout.addHoverPanel(name: "Machine Details", trigger: .machine, blocks: [Block(kind: .machineCPU)])
        #expect(layout.hoverPanel(trigger: .machine)?.id == hoverID)

        // Round-trip through JSON
        let data = try JSONEncoder().encode(layout)
        let decoded = try JSONDecoder().decode(Layout.self, from: data)
        #expect(decoded == layout)

        // Removing column, hover panel, and second item cleans up state
        layout.removeColumn(col2, from: secondID)
        #expect(layout.items[1].columns.count == 1)
        layout.removeHoverPanel(hoverID)
        #expect(layout.hoverPanels.count == 1)
        layout.removeMenuBarItem(secondID)
        #expect(layout.items.count == 1)
        // Cannot delete the last remaining menu bar item.
        layout.removeMenuBarItem(layout.items[0].id)
        #expect(layout.items.count == 1)
    }

    @Test func movesBlocksAcrossItemsColumnsAndHoverPanels() throws {
        var layout = Layout.standard
        let item2 = layout.addMenuBarItem(name: "Second")
        let dest = SurfaceTarget.column(itemID: item2, columnID: layout.items[1].columns[0].id)

        layout.move("menu-outlook", to: dest, at: 0)
        #expect(layout.locateAnywhere("menu-outlook")?.target == dest)
        #expect(!layout.menu.contains(where: { $0.id == "menu-outlook" }))

        var updated = try #require(layout.block("menu-outlook"))
        updated.options["hoverPanel"] = "pool-default"
        layout.update(updated)
        #expect(layout.block("menu-outlook")?.options["hoverPanel"] == "pool-default")
    }

    @Test func removingAHoverPanelRepointsMenusThatOpenedIt() {
        var layout = Layout.standard
        let second = layout.addHoverPanel(name: "Second")
        layout.items[0].defaultHoverID = second
        layout.canvas.positions["hover:\(second)"] = CanvasPoint(x: 1, y: 1)
        layout.removeHoverPanel(second)
        #expect(layout.items[0].defaultHoverID == "pool-default")
        #expect(layout.canvas.positions["hover:\(second)"] == nil)
    }

    @Test func theLastColumnOfAMenuCannotBeRemoved() {
        var layout = Layout.standard
        layout.removeColumn("col-1", from: "main")
        #expect(layout.items[0].columns.map(\.id) == ["col-1"])
    }

    @Test func aColumnMovesLeftAndRightAndStopsAtTheEnds() throws {
        var layout = Layout.standard
        let secondAdded = layout.addColumn(to: "main")
        let thirdAdded = layout.addColumn(to: "main")
        let second = try #require(secondAdded)
        let third = try #require(thirdAdded)
        layout.moveColumn(third, in: "main", by: -1)
        #expect(layout.items[0].columns.map(\.id) == ["col-1", third, second])
        layout.moveColumn("col-1", in: "main", by: -1)
        #expect(layout.items[0].columns.map(\.id) == ["col-1", third, second])
        layout.moveColumn("col-1", in: "main", by: 5)
        #expect(layout.items[0].columns.map(\.id) == [third, second, "col-1"])
    }

    @Test func aColumnSaysWhatItsBlocksAreAboutAndHasATitle() {
        var column = MenuColumn(id: "c")
        #expect(column.topic == nil)
        #expect(column.shownTitle(at: 1) == "Column 2")
        column.blocks = [Block(kind: .outlook, subject: .pool("claude")), Block(kind: .pace, subject: .pool("claude"))]
        #expect(column.topic == .one(.pool("claude")))
        column.blocks.append(Block(kind: .machineCPU, subject: .machine("mac-studio")))
        #expect(column.topic == .mixed)
        column.title = "Claude"
        #expect(column.shownTitle(at: 1) == "Claude")
    }

    @Test func aBlockDroppedOnTheGhostColumnLandsInANewColumn() throws {
        let layout = Layout.standard
        let moved = try #require(layout.items[0].columns[0].blocks.first)
        let drag = try #require(StudioBlockDrag(existingBlockID: moved.id, in: layout, start: .zero, frame: CGRect(x: 0, y: 0, width: 200, height: 60)))
        let placed = try #require(drag.applyAsNewColumn(in: "main", to: layout))
        #expect(placed.layout.items[0].columns.count == 2)
        #expect(placed.layout.items[0].columns.last?.id == placed.columnID)
        #expect(placed.layout.items[0].columns.last?.blocks == [moved])
        #expect(!placed.layout.items[0].columns[0].blocks.contains { $0.id == moved.id })

        let fresh = StudioBlockDrag(paletteKind: .pace, start: .zero, frame: .zero)
        let added = try #require(fresh.applyAsNewColumn(in: "main", to: layout))
        #expect(added.layout.items[0].columns.last?.blocks.map(\.kind) == [.pace])
        #expect(added.layout.items[0].columns[0] == layout.items[0].columns[0])

        // A kind that does not fit a menu makes no column.
        let unknown = StudioBlockDrag(paletteKind: Block.Kind(rawValue: "nope"), start: .zero, frame: .zero)
        #expect(unknown.applyAsNewColumn(in: "main", to: layout) == nil)
        #expect(fresh.applyAsNewColumn(in: "gone", to: layout) == nil)
    }

    /// SwiftUI ends a drag without a release when the dragged view goes away, so while a block is
    /// dragged the drawn layout keeps it where it was and shows a copy at the drop spot.
    @Test func aDraggedBlockStaysWhereItWasWhileACopyShowsTheDropSpot() throws {
        var layout = Layout.standard
        let added = layout.addColumn(to: "main")
        let second = try #require(added)
        let blocks = layout.items[0].columns[0].blocks
        let moved = try #require(blocks.first)
        var drag = try #require(StudioBlockDrag(existingBlockID: moved.id, in: layout, start: .zero, frame: CGRect(x: 0, y: 0, width: 200, height: 60)))
        let other = SurfaceTarget.column(itemID: "main", columnID: second)

        drag.dropTarget = StudioBlockDrag.DropTarget(target: other, index: 0)
        let across = drag.preview(of: layout)
        #expect(across.items[0].columns[0].blocks == blocks)
        #expect(across.items[0].columns[1].blocks.map(\.id) == [drag.previewID])
        #expect(drag.previewID != moved.id && drag.heldID == moved.id)

        // Within its own column, the copy goes before the block it lands before.
        drag.dropTarget = StudioBlockDrag.DropTarget(target: .column(itemID: "main", columnID: "col-1"), index: 1)
        let within = drag.preview(of: layout).items[0].columns[0].blocks.map(\.id)
        #expect(within == [moved.id, blocks[1].id, drag.previewID] + blocks.dropFirst(2).map(\.id))

        // Over nothing, nothing moves; the drop still takes the block out.
        drag.dropTarget = nil
        #expect(drag.preview(of: layout) == layout)
        #expect(drag.apply(to: layout).block(moved.id) == nil)

        // A new block from the Block panel has no view to keep, so it is drawn where it lands.
        var fresh = StudioBlockDrag(paletteKind: .pace, start: .zero, frame: .zero)
        fresh.dropTarget = StudioBlockDrag.DropTarget(target: other, index: 0)
        #expect(fresh.heldID == nil && fresh.preview(of: layout) == fresh.apply(to: layout))
    }

    @Test func layoutsThatSavedDrawnWiresStillLoad() throws {
        let json = #"{"items":[{"id":"main","name":"Main"}],"canvas":{"positions":{"pool:a":{"x":1,"y":2}},"wires":[{"id":"w","fromNode":"pool:a","fromPort":"out","toNode":"item:main","toPort":"in"}]}}"#
        let layout = try JSONDecoder().decode(Layout.self, from: Data(json.utf8))
        #expect(layout.canvas.positions["pool:a"] == CanvasPoint(x: 1, y: 2))
        let saved = String(decoding: try JSONEncoder().encode(layout), as: UTF8.self)
        #expect(!saved.contains("wires"))
    }
}
