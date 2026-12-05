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

    @Test func wiresAndAutoArrangeConnectSourcesPoolsMenusAndHovers() {
        var layout = Layout.standard
        let now = date("2026-12-05T00:00:00Z")
        let a = Account(id: AccountID(rawValue: "a"), provider: .claude, label: "a@example.com", status: .active, requestsServed: 1, recentRequests: [], sourceID: "hub")
        let b = Account(id: AccountID(rawValue: "b"), provider: .claude, label: "b@example.com", status: .active, requestsServed: 0, recentRequests: [], sourceID: "hub")
        let pools = Pool.resolve([
            Config.Pool(id: "main", name: "Main", accounts: ["a"], overflow: "spare"),
            Config.Pool(id: "spare", name: "Spare", accounts: ["b"]),
        ], accounts: [a, b])
        let content = MenuContent(
            connection: .live,
            accounts: [a, b],
            busy: a.id,
            quotas: [:],
            now: now,
            pools: pools,
            layout: layout,
            sources: [.cliProxy(id: "hub", url: URL(string: "https://hub.example.net")!)]
        )

        let wire = layout.connectWire(fromNode: "source:hub", toNode: "item:main")
        #expect(wire != nil)
        #expect(layout.connectWire(fromNode: "source:hub", toNode: "source:hub") == nil)

        layout.autoArrange(sourceIDs: ["hub"], poolIDs: ["main", "spare"])
        #expect(layout.canvas.positions["source:hub"] != nil)
        #expect(layout.canvas.positions["pool:main"] != nil)
        #expect(layout.canvas.positions["item:main"] != nil)
        #expect(layout.canvas.positions["hover:pool-default"] != nil)

        let derived = StudioGraph.wires(layout: layout, content: content)
        #expect(derived.contains { $0.fromNode == "source:hub" && $0.toNode == "pool:main" && $0.style == .data })
        #expect(derived.contains { $0.fromNode == "pool:main" && $0.toNode == "pool:spare" && $0.style == .overflow })
        #expect(derived.contains { $0.fromNode == "pool:main" && $0.toNode == "item:main" && $0.style == .data })
        #expect(derived.contains { $0.fromNode == "item:main" && $0.toNode == "hover:pool-default" && $0.style == .hover })
        #expect(derived.contains { $0.style == .custom && $0.explicitWireID == wire?.id })

        if let id = wire?.id { layout.removeWire(id) }
        #expect(layout.canvas.wires.isEmpty)
    }
}
