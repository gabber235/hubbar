import Foundation
import HubbarCore
import HubbarSample
@testable import HubbarUI
import Testing

/// Where the arrows go, what is picked together, and what a copy is.
@MainActor
struct StudioPickTests {
    @Test func theArrowsGoToTheNearestStraightAhead() {
        func box(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(x: x, y: y, width: 100, height: 50) }
        let frames: [(id: String, frame: CGRect)] = [("here", box(0, 0)), ("ahead", box(400, 0)), ("aside", box(150, 200)), ("under", box(10, 90)), ("behind", box(-300, 0))]
        #expect(StudioDirection.right.next(from: box(0, 0), in: frames) == "ahead")
        #expect(StudioDirection.down.next(from: box(0, 0), in: frames) == "under")
        #expect(StudioDirection.left.next(from: box(0, 0), in: frames) == "behind")
        #expect(StudioDirection.up.next(from: box(0, 0), in: frames) == nil)
    }

    /// Boxes go together; a block does not go with a box, since they are moved in different ways.
    @Test func onlyBoxesArePickedTogether() {
        let two = StudioPick.one(.pool("a")).toggling(.source("b"))
        #expect(two.items == [.pool("a"), .source("b")] && !two.isOpen)
        #expect(two.toggling(.pool("a")).items == [.source("b")])
        #expect(two.toggling(.block("c")).items == [.block("c")])
        #expect(StudioPick.one(.block("c")).toggling(.pool("a")).items == [.pool("a")])
        #expect(StudioPick.open(.pool("a")).keeping { _ in false } == .nothing)
    }

    /// A panel is copied with blocks of its own, or an edit to one would change both. An area keeps
    /// its size and its color.
    @Test func panelsAndAreasAreCopiedWhole() throws {
        var document = StudioDocument(budgets: Sample.budgets, layout: Sample.studioLayout)
        let area = document.layout.canvas.addArea(around: 40, 680, width: 240, height: 100)
        document.layout.canvas.setTint(.green, ofArea: area)
        let old = document.layout.hoverPanels[0], first = try #require(document.layout.canvas.areas.last)
        let copies = StudioCopies(parts: [
            .init(piece: .panel(old), spot: CanvasPoint(x: 300, y: 100)),
            .init(piece: .area(first), spot: CanvasPoint(x: first.x, y: first.y)),
        ])
        let (next, made) = copies.put(into: document, movedBy: CanvasPoint(x: 24, y: 24), blocksAt: nil)
        let panel = try #require(next.layout.hoverPanels.last), second = try #require(next.layout.canvas.areas.last)
        #expect(made == [.hoverPanel(panel.id), .area(second.id)])
        #expect(panel.name == "\(old.name) copy" && next.layout.canvas[.hover(panel.id)] == CanvasPoint(x: 324, y: 124))
        #expect(!old.blocks.isEmpty && panel.blocks.map(\.shows) == old.blocks.map(\.shows))
        #expect(Set(panel.blocks.map(\.id)).isDisjoint(with: old.blocks.map(\.id)))
        #expect(second.id != first.id && second.tint == .green)
        #expect(CGRect(x: second.x, y: second.y, width: second.width, height: second.height)
            == CGRect(x: first.x + 24, y: first.y + 24, width: first.width, height: first.height))
        #expect(next.layout.hoverPanels.dropLast() == document.layout.hoverPanels[...] && next.layout.canvas.areas.dropLast() == document.layout.canvas.areas[...])
    }

    /// Several copies keep their places among each other.
    @Test func copiesKeepTheirPlacesAndGetTheirOwnNames() throws {
        var document = StudioDocument(budgets: Sample.budgets, layout: Sample.studioLayout)
        document.layout.canvas.notes = [CanvasNote(id: "n", text: "Plan", x: 10, y: 20)]
        let copies = StudioCopies(parts: [
            .init(piece: .budget(document.budgets[0]), spot: CanvasPoint(x: 100, y: 50)),
            .init(piece: .note(document.layout.canvas.notes[0]), spot: CanvasPoint(x: 10, y: 20)),
        ])
        let (next, made) = copies.put(into: document, movedBy: CanvasPoint(x: 5, y: 5), blocksAt: nil)
        #expect(made.count == 2)
        let budget = try #require(next.budgets.last), note = try #require(next.layout.canvas.notes.last)
        #expect(budget.name == "Claude copy" && budget.accountIDs.isEmpty)
        #expect(next.layout.canvas.positions["pool:\(budget.id)"] == CanvasPoint(x: 105, y: 55))
        #expect(note.text == "Plan" && note.id != "n" && note.x == 15 && note.y == 25)
        #expect(StudioCopies.copyName("Claude", among: next.budgets.map(\.name)) == "Claude copy 2")
    }

    /// "now" stands under its dot, and moves over only to stay whole and clear of the end's label.
    @Test func theTimelinesNowStandsUnderItsDot() {
        func start(_ share: Double) -> CGFloat { Timeline.UnderMark.start(share: share, label: 20, end: 60, width: 300) }
        #expect(start(0.5) == 140)
        #expect(start(0) == 0)
        #expect(start(1) == 300 - 60 - Timeline.UnderMark.gap - 20)
    }

    /// A card is drawn again only for what it shows. Picking or moving another one, which happens at
    /// every arrow key, must leave it alone.
    @Test @MainActor func onlyWhatACardShowsDrawsItAgain() throws {
        func look(_ node: StudioNode, _ pick: StudioPick = .nothing, layout: HubbarCore.Layout = Sample.studioLayout, content: MenuContent = Sample.live, at target: SurfaceTarget? = nil) -> CardLook {
            CardLook(node, in: StudioScene(layout: layout, content: content, budgets: Sample.budgets), pick: pick, activeTarget: target)
        }
        let menu = StudioNode.item("main"), block = try #require(Sample.studioLayout.items.first?.columns.first?.blocks.first?.id)
        #expect(look(menu) == look(menu, .one(.source("hub"))))
        #expect(look(menu) == look(menu, .open(.pool("claude")), at: .hover(panelID: "pool-default")))
        #expect(look(menu) != look(menu, .one(.menuItem("main"))))
        #expect(look(menu) != look(menu, .one(.block(block))))
        #expect(look(menu, .one(.menuItem("main"))) != look(menu, .open(.menuItem("main"))))
        #expect(look(menu) != look(menu, at: .menuBar(itemID: "main")))

        var moved = Sample.studioLayout
        moved.canvas[.source("hub")] = CanvasPoint(x: 900, y: 900)
        #expect(look(menu) == look(menu, layout: moved))
        var later = Sample.live
        later.now += 60
        #expect(look(menu) != look(menu, content: later))
    }
}
