import AppKit
import Foundation
@testable import HubbarCore
@testable import HubbarUI
import SwiftUI
import Testing

/// First run: an empty studio offers starting points, and each one builds its boxes wired
/// together.
@MainActor
struct StartingPointTests {
    /// Each starting point makes its sources and budget, and a menu bar item that shows them, so
    /// the canvas draws a wire from what feeds it into the menu bar.
    @Test func eachStartingPointBuildsItsBoxes() {
        let expected: [StartingPoint: StudioLink] = [
            .aiSubscriptions: StudioLink(from: .pool("claude"), to: .item("main"), kind: .shows),
            .machines: StudioLink(from: .source("this-mac"), to: .item("main"), kind: .shows),
            .credits: StudioLink(from: .source("openrouter"), to: .item("main"), kind: .shows),
        ]
        for point in StartingPoint.allCases {
            let setup = point.setUp(on: .standard, thisMac: "Mac Studio")
            #expect(!setup.sources.isEmpty)
            #expect(setup.itemID == "main")
            #expect(setup.layout.items.count == 1)
            let item = setup.layout.items[0]
            #expect(!item.menuBar.isEmpty && !(item.columns.first?.blocks.isEmpty ?? true))
            let world = StudioWorld(sources: setup.sources, accounts: [])
            let wires = StudioCanvas.links(in: StudioDocument(budgets: setup.budgets, layout: setup.layout), world: world)
            #expect(wires.map(\.id).contains(expected[point]?.id ?? ""), "\(point) wires \(wires.map(\.id))")
        }
        let ai = StartingPoint.aiSubscriptions.setUp(on: .standard)
        #expect(ai.budgets.map(\.short) == ["C"])
        #expect(ai.sources.map(\.kind) == [.cliProxy])
        #expect(StartingPoint.machines.setUp(on: .standard, thisMac: "Mac Studio").layout.items[0].name == "Mac Studio")
    }

    /// A layout someone already changed keeps its items; the starting point adds one beside them.
    @Test func aChangedLayoutKeepsItsItems() {
        var layout = Layout.standard
        layout.items[0].name = "Mine"
        let setup = StartingPoint.credits.setUp(on: layout)
        #expect(setup.layout.items.count == 2)
        #expect(setup.layout.items[0] == layout.items[0])
        #expect(setup.layout.items[1].id == setup.itemID)
        #expect(setup.layout.items[1].name == "Credits")
    }

    /// An empty studio shows the starting points; setting one up saves its sources and budget,
    /// fills the menu bar item, and hides them. Starting empty hides them too.
    @Test func anEmptyStudioStartsFromAStartingPoint() {
        var empty = StudioAndBlocksViewTests().richContent()
        empty.sources = []
        let stage = StudioAddAndFindTests.Stage(.standard)
        let studio = stage.studio(content: empty)
        #expect(studio.isEmptyStudio && studio.showsStart)

        studio.start(.aiSubscriptions)
        #expect(stage.sources.map(\.id) == ["hub"])
        #expect(stage.budgets.last?.map(\.id) == ["claude"])
        #expect(stage.layout.items[0].name == "Claude")

        studio.start(.machines)
        #expect(stage.sources.map(\.id) == ["hub", "this-mac"])
        #expect(stage.budgets.count == 1)
        #expect(stage.layout.items.count == 2)

        var full = empty
        full.sources = [SourceConfig(id: "openrouter", kind: .cloudCredits)]
        #expect(!stage.studio(content: full).isEmptyStudio)
    }

    /// The starting points and the empty live menu bar draw, and every card says what it is.
    @Test func theStartingPointsDraw() {
        var empty = StudioAndBlocksViewTests().richContent()
        empty.sources = []
        let size = CGSize(width: 1200, height: 800)
        let drawn = render(InfiniteCanvasStudio(layout: .constant(.standard), content: empty, thisMac: "Mac Studio"), size: size)
        #expect(drawn.width > 0 && drawn.height > 0)
        let bar = render(StudioLiveMenuBar(items: [], content: empty, selectedItemID: nil, open: { _ in }), size: CGSize(width: 1100, height: 48))
        #expect(bar.width > 0)
        for point in StartingPoint.allCases {
            #expect(!point.title.isEmpty && !point.summary.isEmpty && !point.needs.isEmpty)
            #expect(point.chain(thisMac: "Mac Studio").contains { if case .box = $0 { true } else { false } })
        }
    }
}
