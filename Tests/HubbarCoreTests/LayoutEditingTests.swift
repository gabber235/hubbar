import Testing
@testable import HubbarCore

struct LayoutEditingTests {
    let start = Layout(
        menuBar: [Block(id: "n", kind: .name), Block(id: "u", kind: .used)],
        menu: [Block(id: "o", kind: .outlook), Block(id: "d", kind: .days), Block(id: "p", kind: .pools)],
        hover: []
    )

    @Test func insertsANewBlockWhereItWasDropped() throws {
        var layout = start
        let inserted = layout.insert(.gauge, into: .menuBar, at: 1)
        let id = try #require(inserted)
        #expect(layout.menuBar.map(\.kind) == [.name, .gauge, .used])
        #expect(layout.block(id)?.width == .compact)
    }

    @Test func aSurfaceRefusesKindsItCannotDraw() {
        var layout = start
        let refused = layout.insert(.pools, into: .menuBar, at: 0)
        #expect(refused == nil)
        layout.move("p", to: .hover, at: 0)
        #expect(layout.hover.isEmpty)
        #expect(layout.menu.map(\.id) == ["o", "d", "p"])
    }

    @Test func movingDownCountsPositionsBeforeTheMove() {
        var layout = start
        // Dropped in the gap after "d": position 2, which is index 1 once "o" is gone.
        layout.move("o", to: .menu, at: 2)
        #expect(layout.menu.map(\.id) == ["d", "o", "p"])
        layout.move("p", to: .menu, at: 0)
        #expect(layout.menu.map(\.id) == ["p", "d", "o"])
    }

    @Test func movesBetweenSurfaces() {
        var layout = start
        layout.move("o", to: .menuBar, at: 99)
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
        #expect(layout.locate("u") == nil)
    }
}
