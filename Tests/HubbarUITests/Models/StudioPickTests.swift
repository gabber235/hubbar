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
}
