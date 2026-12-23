import Foundation
@testable import HubbarCore
import Testing

/// What the studio says a step did, and so what undo says it takes back.
struct StudioChangeTests {
    private let start: StudioDocument = {
        var layout = Layout(
            items: [MenuBarEntry(id: "bar", name: "Bar", columns: [
                MenuColumn(id: "one", blocks: [Block(id: "a", .pace), Block(id: "b", .today)]), MenuColumn(id: "two", blocks: [Block(id: "c", .name)]),
            ])],
            hoverPanels: [HoverPanelLayout(id: "panel", name: "Panel", trigger: .pool, blocks: [])]
        )
        layout.canvas.positions = ["source:hub": CanvasPoint(x: 0, y: 0), "pool:main": CanvasPoint(x: 9, y: 9)]
        layout.canvas.areas = [CanvasArea(id: "area", title: "Work", x: 0, y: 0, width: 300, height: 300, tint: .green)]
        layout.canvas.notes = [CanvasNote(id: "note", text: "Plan", x: 0, y: 0)]
        return StudioDocument(
            budgets: [Config.Budget(id: "main", name: "Main", steps: [.accounts(["a"])]), Config.Budget(id: "spare", name: "Spare", steps: [.accounts([])])],
            layout: layout, sources: [.cliProxy(id: "hub", url: URL(string: "https://hub.example.net")!)]
        )
    }()

    private func words(_ edit: (inout StudioDocument) -> Void) -> String {
        var next = start
        edit(&next)
        return StudioChange(from: start, to: next).words
    }

    @Test func whatWentOrCameIsNamed() {
        #expect(words { $0.budgets.removeLast() } == "Removed Spare")
        #expect(words { $0.budgets.removeAll() } == "Removed 2 budgets")
        #expect(words { $0.sources.removeAll(); $0.budgets.removeLast() } == "Removed 2 things")
        #expect(words { $0.layout.canvas.notes.removeAll() } == "Removed a note")
        #expect(words { $0.layout.items[0].columns[0].blocks.removeLast() } == "Removed a block")
        // The blocks in a column go with it, and are not counted.
        #expect(words { $0.layout.items[0].columns.removeFirst() } == "Removed a column")
        #expect(words { $0.layout.items[0].columns[1].blocks.append(Block(id: "d", .pace)) } == "Added a block")
        #expect(words { $0.budgets.append(Config.Budget(id: "new", name: "New", steps: [])) } == "Added New")
    }

    @Test func whatMovedOrChangedIsNamed() {
        #expect(words { $0.layout.canvas.positions["pool:main"] = CanvasPoint(x: 1, y: 1) } == "Moved Main")
        #expect(words { $0.layout.canvas.positions = ["source:hub": CanvasPoint(x: 1, y: 0), "pool:main": CanvasPoint(x: 1, y: 1)] } == "Moved 2 boxes")
        // An area takes along what lies in it: it is the area that was moved.
        #expect(words { $0.layout.canvas.areas[0].x = 5; $0.layout.canvas.positions["pool:main"] = CanvasPoint(x: 1, y: 1) } == "Moved Work")
        #expect(words { $0.layout.items[0].columns[0].blocks.reverse() } == "Moved a block")
        #expect(words { $0.layout.items[0].columns.reverse() } == "Moved a column")
        #expect(words { $0.budgets[0].name = "Home" } == "Renamed Home")
        #expect(words { $0.budgets[0].note = "x" } == "Changed Main")
        #expect(words { $0.layout.items[0].columns[0].blocks[0].width = .wide } == "Changed Bar")
        #expect(words { $0.layout.canvas.areas[0].tint = .orange } == "Changed Work")
        #expect(words { $0.layout.canvas.notes[0].text = "Other" } == "Changed a note")
    }
}
