import Foundation
@testable import HubbarCore
@testable import HubbarUI
import Testing

@MainActor
struct BlockDragTests {
    @Test func studioBlockDragMovesAcrossColumnsIntoEmptyColumnAndReordersWithinColumn() throws {
        var layout = Layout.standard
        layout.menu.append(Block(id: "menu-accounts", each: .account))
        let col1ID = try #require(layout.items.first?.columns.first?.id)
        let col2Optional = layout.addColumn(to: "main", title: "Providers", width: 320)
        let col2ID = try #require(col2Optional)
        let col1 = SurfaceTarget.column(itemID: "main", columnID: col1ID)
        let col2 = SurfaceTarget.column(itemID: "main", columnID: col2ID)

        // Move "menu-pools" from column 1 into empty column 2 via drag hit-testing.
        var drag = try #require(StudioBlockDrag(existingBlockID: "menu-pools", in: layout, start: CGPoint(x: 100, y: 300), frame: CGRect(x: 20, y: 260, width: 280, height: 80)))
        let targetFrames: [SurfaceTarget: CGRect] = [
            col1: CGRect(x: 20, y: 40, width: 300, height: 420),
            col2: CGRect(x: 340, y: 40, width: 300, height: 120),
        ]
        let blockFrames: [String: CGRect] = [
            "menu-outlook": CGRect(x: 30, y: 50, width: 280, height: 80),
            "menu-pace": CGRect(x: 30, y: 140, width: 135, height: 70),
            "menu-per-day": CGRect(x: 175, y: 140, width: 135, height: 70),
            "menu-days": CGRect(x: 30, y: 220, width: 280, height: 70),
            "menu-accounts": CGRect(x: 30, y: 360, width: 280, height: 80),
        ]

        let dropInCol2 = StudioBlockDrag.resolveDropTarget(
            for: drag,
            at: CGPoint(x: 420, y: 90),
            in: layout,
            targetFrames: targetFrames,
            blockFrames: blockFrames
        )
        #expect(dropInCol2 == StudioBlockDrag.DropTarget(target: col2, index: 0))
        drag.dropTarget = dropInCol2
        layout = drag.apply(to: layout)
        #expect(layout[col2].map(\.id) == ["menu-pools"])
        #expect(!layout[col1].contains(where: { $0.id == "menu-pools" }))

        // Reorder "menu-accounts" to the top of column 1.
        var reorderDrag = try #require(StudioBlockDrag(existingBlockID: "menu-accounts", in: layout, start: CGPoint(x: 100, y: 380), frame: CGRect(x: 30, y: 360, width: 280, height: 80)))
        let topDrop = StudioBlockDrag.resolveDropTarget(
            for: reorderDrag,
            at: CGPoint(x: 100, y: 60),
            in: layout,
            targetFrames: targetFrames,
            blockFrames: blockFrames
        )
        #expect(topDrop == StudioBlockDrag.DropTarget(target: col1, index: 0))
        reorderDrag.dropTarget = topDrop
        layout = reorderDrag.apply(to: layout)
        #expect(layout[col1].first?.id == "menu-accounts")

        // Drag a new block from the palette into column 2.
        var paletteDrag = StudioBlockDrag(palette: Block(.used), start: CGPoint(x: 900, y: 200), frame: CGRect(x: 840, y: 180, width: 140, height: 64))
        paletteDrag.dropTarget = StudioBlockDrag.DropTarget(target: col2, index: 1)
        layout = paletteDrag.apply(to: layout)
        #expect(layout[col2].count == 2)
        #expect(layout[col2].last?.shows == [.init(.used)])
    }
}
