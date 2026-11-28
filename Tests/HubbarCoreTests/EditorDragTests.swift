import Foundation
import Testing
@testable import HubbarCore
@testable import HubbarUI

/// Where a dragged block lands, and how the layout looks while it is lifted.
@MainActor
struct EditorDragTests {
    let layout = Layout(
        menuBar: [Block(id: "n", kind: .name), Block(id: "u", kind: .used)],
        menu: [Block(id: "o", kind: .outlook, width: .wide), Block(id: "a", kind: .pace), Block(id: "b", kind: .perDay), Block(id: "p", kind: .pools)],
        hover: []
    )

    /// The menu drawn as rows: the outlook alone, pace and per day side by side, then the pools.
    let menu: [(id: String, frame: CGRect)] = [
        ("o", CGRect(x: 0, y: 0, width: 300, height: 60)),
        ("a", CGRect(x: 0, y: 70, width: 150, height: 80)),
        ("b", CGRect(x: 150, y: 70, width: 150, height: 80)),
        ("p", CGRect(x: 0, y: 160, width: 300, height: 100)),
    ]

    @Test func aBlockThatFillsItsRowSplitsAtItsMiddle() {
        #expect(LayoutEditor.insertionIndex(at: CGPoint(x: 250, y: 20), among: menu, horizontal: false) == 0)
        #expect(LayoutEditor.insertionIndex(at: CGPoint(x: 250, y: 50), among: menu, horizontal: false) == 1)
    }

    @Test func blocksSideBySideSplitAtTheirMiddles() {
        #expect(LayoutEditor.insertionIndex(at: CGPoint(x: 40, y: 100), among: menu, horizontal: false) == 1)
        #expect(LayoutEditor.insertionIndex(at: CGPoint(x: 120, y: 100), among: menu, horizontal: false) == 2)
        #expect(LayoutEditor.insertionIndex(at: CGPoint(x: 260, y: 100), among: menu, horizontal: false) == 3)
        #expect(LayoutEditor.insertionIndex(at: CGPoint(x: 10, y: 400), among: menu, horizontal: false) == 4)
    }

    @Test func theMenuBarSplitsAcross() {
        let bar: [(id: String, frame: CGRect)] = [("n", CGRect(x: 0, y: 0, width: 40, height: 20)), ("u", CGRect(x: 40, y: 0, width: 60, height: 20))]
        #expect(LayoutEditor.insertionIndex(at: CGPoint(x: 10, y: 50), among: bar, horizontal: true) == 0)
        #expect(LayoutEditor.insertionIndex(at: CGPoint(x: 30, y: 10), among: bar, horizontal: true) == 1)
        #expect(LayoutEditor.insertionIndex(at: CGPoint(x: 90, y: 10), among: bar, horizontal: true) == 2)
    }

    @Test func aLiftedBlockLeavesItsPlaceAndShowsWhereItLands() throws {
        var drag = try #require(EditorDrag(item: .block("a"), layout: layout, start: .zero, frame: .zero))
        #expect(drag.apply(to: layout).menu.map(\.id) == ["o", "b", "p"])
        drag.target = .init(surface: .menu, index: 2)
        #expect(drag.apply(to: layout).menu.map(\.id) == ["o", "b", "a", "p"])
        drag.target = .init(surface: .menuBar, index: 0)
        #expect(drag.apply(to: layout).menuBar.map(\.id) == ["a", "n", "u"])
    }

    @Test func aNewBlockTakesTheWidthItsSurfaceStartsAt() throws {
        var drag = try #require(EditorDrag(item: .kind(.gauge), layout: layout, start: .zero, frame: .zero))
        #expect(drag.apply(to: layout) == layout)
        drag.target = .init(surface: .menuBar, index: 2)
        let placed = drag.apply(to: layout).menuBar
        #expect(placed.map(\.kind) == [.name, .used, .gauge])
        #expect(placed.last?.width == .compact)
    }
}
