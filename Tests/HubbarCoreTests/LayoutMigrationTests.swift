import Foundation
import Testing
@testable import HubbarCore

/// Layout files from before version 3 mean what they meant, and are kept beside the new file.
struct LayoutMigrationTests {
    func saved(_ name: String) throws -> Layout {
        try JSONDecoder().decode(Layout.self, from: fixture(name))
    }

    @Test(arguments: ["layout-v1", "layout-v2-standard"])
    func theStandardLayoutIsStillTheStandardLayout(_ name: String) throws {
        let layout = try saved(name)
        #expect(layout.menuBar == Layout.standard.menuBar)
        #expect(layout.menu == Layout.standard.menu)
        #expect(layout.hoverPanels.map(\.blocks) == Layout.standard.hoverPanels.map(\.blocks))
        #expect(layout.items.map(\.defaultHoverID) == Layout.standard.items.map(\.defaultHoverID))
    }

    @Test func aLayoutWithAMachinesItemKeepsItsMeaning() throws {
        let layout = try saved("layout-v2-machines")
        #expect(layout.items.map(\.name) == ["Budgets", "Machines"])
        #expect(layout.items[1].menuBar.isEmpty)
        #expect(layout.items[1].columns[0].blocks == [
            Block(id: "m1", .cpu, about: .machine("build-one")),
            Block(id: "m2", .cpu, about: .machine("build-two")),
            Block(id: "m3", shows: [.init(.threads), .init(.processes)], subject: .follow(.machine), width: .wide),
            Block(id: "b", .balance, about: .creditAccount("router"), width: .compact),
            Block(id: "ms", each: .machine),
        ])
        let budgets = layout.items[0].columns[0].blocks
        #expect(budgets[0] == Block(id: "p", shows: [.init(.outlook, ["look": "cells", "number": "off"]), .init(.used, ["count": "down", "look": "none"])], subject: .each(.budget), width: .wide, hoverPanelID: "pool-default"))
        #expect(budgets[1].shows == [.init(.used, ["count": "up", "look": "bar", "window": "all"])])
        #expect(budgets[2].shows == [.init(.provider), .init(.used, ["look": "none", "number": "on", "window": "all"])])
        #expect(budgets[3] == Block(id: "c", each: .credit))
        #expect(budgets[4] == Block(id: "s", .spend, about: .pool("claude/2"), options: ["look": "total"]))
        #expect(layout.canvas[.item("main")] == CanvasPoint(x: 10, y: 20))
        #expect(try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(layout)) == layout)
    }

    @Test(arguments: [
        ("used", .inUse, [.used]), ("outlook", .inUse, [.outlook]), ("pace", .inUse, [.pace]), ("perDay", .inUse, [.perDay]),
        ("today", .inUse, [.today]), ("days", .inUse, [.days]), ("pastDays", .inUse, [.pastDays]), ("spend", .inUse, [.spend]),
        ("models", .inUse, [.models]), ("chance", .inUse, [.chance]), ("reset", .inUse, [.reset]), ("name", .inUse, [.name]),
        ("gauge", .inUse, [.outlook]), ("pools", .each(.budget), [.outlook]), ("accounts", .each(.account), [.provider, .plan, .used]),
        ("machines", .each(.machine), [.threads, .cpu, .memory, .disk]), ("machineCPU", .follow(.machine), [.cpu]),
        ("machineMemory", .follow(.machine), [.memory]), ("machineDisk", .follow(.machine), [.disk]), ("machineNetwork", .follow(.machine), [.network]),
        ("machineProcesses", .follow(.machine), [.threads, .processes]), ("credits", .each(.credit), [.balance, .runway]),
        ("creditBalance", .follow(.credit), [.balance]), ("creditBurn", .follow(.credit), [.burn]), ("creditBreakdown", .follow(.credit), [.breakdown]),
    ] as [(String, Block.Subject, [Metric])])
    func everyOldKindHasItsMetrics(kind: String, subject: Block.Subject, metrics: [Metric]) throws {
        let block = try JSONDecoder().decode(Block.self, from: Data(#"{"kind":"\#(kind)"}"#.utf8))
        #expect(block.subject == subject && block.shows.map(\.metric) == metrics)
    }

    @Test func theOldFileIsKeptOnceBeforeTheFirstWrite() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "hubbar-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "layout.json"), store = LayoutStore(file: file)
        func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

        let old = try fixture("layout-v2-machines")
        try old.write(to: file)
        let layout = try store.load()
        #expect(try files() == ["layout.json"])
        try store.save(layout)
        try store.save(layout)
        #expect(try files() == ["layout.json", "layout.v2.json"])
        #expect(try Data(contentsOf: folder.appending(path: "layout.v2.json")) == old)
        #expect(try store.load() == layout)

        // An older version ran again: its file is kept too, beside the first copy.
        let first = try fixture("layout-v1")
        try first.write(to: file)
        try store.save(layout)
        try old.write(to: file)
        try store.save(layout)
        #expect(try files() == ["layout.json", "layout.v1.json", "layout.v2-2.json", "layout.v2.json"])
    }
}
