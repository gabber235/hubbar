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

    @Test func layoutsThatSavedDrawnWiresStillLoad() throws {
        let json = #"{"items":[{"id":"main","name":"Main"}],"canvas":{"positions":{"pool:a":{"x":1,"y":2}},"wires":[{"id":"w","fromNode":"pool:a","fromPort":"out","toNode":"item:main","toPort":"in"}]}}"#
        let layout = try JSONDecoder().decode(Layout.self, from: Data(json.utf8))
        #expect(layout.canvas.positions["pool:a"] == CanvasPoint(x: 1, y: 2))
        let saved = String(decoding: try JSONEncoder().encode(layout), as: UTF8.self)
        #expect(!saved.contains("wires"))
    }
}
