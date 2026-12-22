import Testing
@testable import HubbarCore

struct LayoutEditingTests {
    let start = Layout(
        menuBar: [Block(id: "n", .name), Block(id: "u", .used)],
        menu: [Block(id: "o", .outlook), Block(id: "d", .days), Block(id: "p", each: .budget)],
        hover: []
    )
    let bar = SurfaceTarget.menuBar(itemID: "main")
    let menu = SurfaceTarget.column(itemID: "main", columnID: "col-1")

    @Test func insertsANewBlockWhereItWasDropped() {
        var layout = start
        #expect(layout.insert(Block(id: "new", .cpu, about: .follow(.machine)), into: bar, at: 1) == "new")
        #expect(layout.menuBar.map(\.id) == ["n", "new", "u"])
        #expect(layout.insert(Block(.cpu), into: .menuBar(itemID: "gone"), at: 0) == nil)
    }

    /// Everything fits a menu bar or menu; a hover panel takes what is about its rows.
    @Test func aHoverPanelTakesOnlyWhatItsRowsAreAbout() {
        var layout = start
        let machines = SurfaceTarget.hover(panelID: layout.addHoverPanel(name: "Machine", trigger: .machine))
        layout.move("p", to: machines, at: 0)
        #expect(layout[machines].isEmpty && layout.menu.map(\.id) == ["o", "d", "p"])
        #expect(layout.takes(Block(.cpu, about: .follow(.machine)), at: machines))
        #expect(layout.takes(Block(each: .account), at: bar))
        let any = SurfaceTarget.hover(panelID: layout.addHoverPanel(name: "Any", trigger: .custom))
        #expect(layout.takes(Block(.cpu, about: .follow(.machine)), at: any) && layout.takes(Block(each: .account), at: any))
    }

    @Test func movingDownCountsPositionsBeforeTheMove() {
        var layout = start
        // Dropped in the gap after "d": position 2, which is index 1 once "o" is gone.
        layout.move("o", to: menu, at: 2)
        #expect(layout.menu.map(\.id) == ["d", "o", "p"])
        layout.move("p", to: menu, at: 0)
        #expect(layout.menu.map(\.id) == ["p", "d", "o"])
    }

    @Test func movesBetweenSurfaces() {
        var layout = start
        layout.move("o", to: bar, at: 99)
        #expect(layout.menuBar.map(\.id) == ["n", "u", "o"])
        #expect(layout.menu.map(\.id) == ["d", "p"])
    }

    @Test func updatesAndRemovesById() {
        var layout = start
        var block = layout.block("u")!
        block.width = .wide
        layout.update(block)
        #expect(layout.menuBar[1].width == .wide)
        layout.remove("u")
        #expect(layout.locateAnywhere("u") == nil)
    }
}
