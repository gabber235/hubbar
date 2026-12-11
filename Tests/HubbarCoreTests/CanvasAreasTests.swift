import Foundation
@testable import HubbarCore
@testable import HubbarUI
import Testing

/// Areas, notes and saved views keep the studio canvas organized. They are layout data, saved with
/// the layout, so undo and the layout file cover them like any node position.
@MainActor
struct CanvasAreasTests {
    private let area = CanvasArea(id: "coding", title: "Coding", x: 0, y: 0, width: 400, height: 300, tint: .green)

    private var organized: CanvasLayout {
        CanvasLayout(
            positions: [
                "source:hub": CanvasPoint(x: 40, y: 40),
                "pool:claude": CanvasPoint(x: 360, y: 200),
                "item:main": CanvasPoint(x: 700, y: 40),
            ],
            areas: [area],
            notes: [
                CanvasNote(id: "inside", text: "Hub\nfeeds Claude", x: 100, y: 250),
                CanvasNote(id: "outside", text: "Later", x: 500, y: 500, width: 220),
            ],
            views: [CanvasView(id: "v1", name: "Coding", camera: CanvasCamera(x: -12, y: 30, zoom: 0.9))]
        )
    }

    /// Areas, notes and views are written into the layout file and read back unchanged.
    @Test func areasNotesAndViewsSaveAndLoad() throws {
        var layout = Layout.standard
        layout.canvas = organized
        let data = try JSONEncoder().encode(layout)
        let loaded = try JSONDecoder().decode(Layout.self, from: data)
        #expect(loaded.canvas == organized)
    }

    /// A layout file written before areas, notes and views existed still loads, with none of them.
    @Test func aCanvasWithoutThemStillLoads() throws {
        let json = #"{"positions": {"source:hub": {"x": 1, "y": 2}}}"#
        let canvas = try JSONDecoder().decode(CanvasLayout.self, from: Data(json.utf8))
        #expect(canvas.positions == ["source:hub": CanvasPoint(x: 1, y: 2)])
        #expect(canvas.areas.isEmpty && canvas.notes.isEmpty && canvas.views.isEmpty)
    }

    /// Dragging an area carries the nodes and notes whose top left corner lies inside it, and
    /// leaves everything outside where it was.
    @Test func movingAnAreaMovesWhatIsInsideItAndNothingOutside() {
        let moved = organized.movingArea("coding", by: CanvasPoint(x: 50, y: -20))
        #expect(moved.areas[0].x == 50 && moved.areas[0].y == -20)
        #expect(moved.areas[0].width == 400 && moved.areas[0].height == 300)
        #expect(moved.positions["source:hub"] == CanvasPoint(x: 90, y: 20))
        // The pool's corner (360, 200) is inside the 400 by 300 area, so it travels too.
        #expect(moved.positions["pool:claude"] == CanvasPoint(x: 410, y: 180))
        #expect(moved.positions["item:main"] == CanvasPoint(x: 700, y: 40))
        #expect(moved.notes[0].x == 150 && moved.notes[0].y == 230)
        #expect(moved.notes[1].x == 500 && moved.notes[1].y == 500)
    }

    /// Moving an area that does not exist changes nothing.
    @Test func movingAMissingAreaChangesNothing() {
        #expect(organized.movingArea("gone", by: CanvasPoint(x: 10, y: 10)) == organized)
    }

    /// An area's right and bottom edges belong to the space beside it, so two areas that touch
    /// never both claim a node.
    @Test func anAreaHoldsPointsUpToButNotOnItsFarEdges() {
        #expect(area.contains(CanvasPoint(x: 0, y: 0)))
        #expect(area.contains(CanvasPoint(x: 399, y: 299)))
        #expect(!area.contains(CanvasPoint(x: 400, y: 10)))
        #expect(!area.contains(CanvasPoint(x: 10, y: 300)))
        #expect(!area.contains(CanvasPoint(x: -1, y: 10)))
    }

    /// A note's first line is its title and the rest its text.
    @Test func aNotesFirstLineIsItsTitle() {
        let note = CanvasNote(text: "  Budgets  \nClaude first\nthen Gemini", x: 0, y: 0)
        #expect(note.title == "Budgets")
        #expect(note.body == "Claude first\nthen Gemini")
        #expect(note.width == 190)
        let single = CanvasNote(text: "Only a title", x: 0, y: 0)
        #expect(single.title == "Only a title" && single.body.isEmpty)
    }

    /// New areas and notes land centered on the point asked for, with fresh ids.
    @Test func newAreasAndNotesAreCenteredWhereAsked() {
        var canvas = CanvasLayout()
        let areaID = canvas.addArea(centeredOn: CanvasPoint(x: 500, y: 400))
        let noteID = canvas.addNote(centeredOn: CanvasPoint(x: 500, y: 400))
        #expect(areaID != noteID)
        #expect(canvas.areas == [CanvasArea(id: areaID, title: "New area", x: 260, y: 240, width: 480, height: 320, tint: .indigo)])
        #expect(canvas.notes.count == 1 && canvas.notes[0].id == noteID && canvas.notes[0].text.isEmpty)
        #expect(canvas.notes[0].x == 405)
        // The next area takes the next tint, so neighbors tell apart.
        canvas.addArea(centeredOn: .init(x: 0, y: 0))
        #expect(canvas.areas[1].tint == .green)
    }

    /// Deleting an area leaves what was inside it on the canvas; deleting a note removes only it.
    @Test func removingAnAreaKeepsItsContents() {
        var canvas = organized
        canvas.removeArea("coding")
        canvas.removeNote("outside")
        #expect(canvas.areas.isEmpty)
        #expect(canvas.positions == organized.positions)
        #expect(canvas.notes.map(\.id) == ["inside"])
    }

    /// Saved views are numbered after the highest number in use, and can be renamed and deleted.
    @Test func savedViewsAreNamedInOrderAndCanBeRenamedOrDeleted() {
        var canvas = CanvasLayout()
        let first = canvas.saveView(CanvasCamera(x: 1, y: 2, zoom: 0.5))
        let second = canvas.saveView(CanvasCamera(x: 3, y: 4, zoom: 1))
        #expect(canvas.views.map(\.name) == ["View 1", "View 2"])
        canvas.renameView(first, to: "View 3")
        let third = canvas.saveView(CanvasCamera(x: 0, y: 0, zoom: 1))
        #expect(canvas.views.first { $0.id == third }?.name == "View 4")
        // A blank name keeps the old one.
        canvas.renameView(second, to: "   ")
        #expect(canvas.views.first { $0.id == second }?.name == "View 2")
        canvas.removeView(first)
        #expect(canvas.views.map(\.id) == [second, third])
    }

    /// A saved view puts the canvas back exactly where it was.
    @Test func aSavedViewRestoresTheSameCamera() {
        let viewport = CanvasViewport(pan: CGSize(width: -140.5, height: 62), zoom: 1.3)
        #expect(CanvasViewport(camera: viewport.camera) == viewport)
        #expect(viewport.camera == CanvasCamera(x: -140.5, y: 62, zoom: 1.3))
        // A hand edited zoom outside what the canvas allows is held to its limits.
        #expect(CanvasViewport(camera: CanvasCamera(x: 0, y: 0, zoom: 9)).zoom == CanvasViewport.maxZoom)
    }

    /// With nothing selected every wire draws at full strength; a selected node keeps only its own
    /// wires strong; a selected wire keeps itself strong.
    @Test func quietWiresKeepOnlyTheSelectionsWiresStrong() {
        let content = StudioAndBlocksViewTests().richContent()
        let budgets = [
            Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["a"]), .budget("agy")]),
            Config.Budget(id: "agy", name: "Gemini", steps: [.accounts(["antigravity:gemini-models"])]),
        ]
        let world = StudioWorld(sources: content.sources, accounts: content.accounts, inUsePoolID: "claude")
        let links = StudioLinks.links(in: StudioDocument(budgets: budgets, layout: content.layout), world: world)
        #expect(links.count > 2)

        #expect(StudioSelection.emphasizedLinks(for: nil, in: links) == nil)
        #expect(StudioSelection.emphasizedLinks(for: .area("coding"), in: links) == nil)

        let ofPool = StudioSelection.emphasizedLinks(for: .pool("claude"), in: links)
        let touching = Set(links.filter { $0.from == .pool("claude") || $0.to == .pool("claude") }.map(\.id))
        #expect(ofPool == touching)
        #expect(!touching.isEmpty && touching.count < links.count)

        for (selection, node) in [(StudioSelection.source("hub"), StudioNode.source("hub")), (.menuItem("main"), .item("main")), (.hoverPanel("pool-default"), .hover("pool-default"))] {
            let expected = Set(links.filter { $0.from == node || $0.to == node }.map(\.id))
            #expect(StudioSelection.emphasizedLinks(for: selection, in: links) == expected)
        }

        let link = links[0]
        #expect(StudioSelection.emphasizedLinks(for: .link(link.id), in: links) == [link.id])
    }

    /// Undo puts a dragged area, and the nodes it carried, back where they were.
    @Test func undoPutsAMovedAreaBack() {
        var layout = Layout.standard
        layout.canvas = organized
        let start = StudioDocument(budgets: [], layout: layout)
        var moved = start
        moved.layout.canvas = organized.movingArea("coding", by: CanvasPoint(x: 80, y: 0))

        var current = start
        let write = StudioWrite(budgets: { _ in nil }, layout: { current.layout = $0 })
        let editor = StudioEditor()
        editor.apply(.success(moved), over: start, write: write)
        editor.changed(from: start, to: current, at: Date(timeIntervalSince1970: 0))
        #expect(current == moved)

        #expect(editor.undo(from: editor.document(shown: current), write: write))
        #expect(current == start)
        #expect(current.layout.canvas.positions["source:hub"] == CanvasPoint(x: 40, y: 40))
    }

    /// Typing in a note lands as one undo step, like typing a name.
    @Test func typingInANoteUndoesAsOneStep() {
        var history = StudioHistory()
        var layout = Layout.standard
        layout.canvas = organized
        var document = StudioDocument(budgets: [], layout: layout)
        let start = document
        for (index, text) in ["H", "He", "Hel", "Hell", "Hello"].enumerated() {
            let before = document
            document.layout.canvas.notes[1].text = text
            history.record(before, at: Date(timeIntervalSince1970: Double(index) * 0.2))
        }
        #expect(history.undo(from: document) == start)
        #expect(!history.canUndo)
    }

    /// While an area or note is dragged the canvas shows it where the pointer has it: an area's
    /// corner resizes it, never below a usable size, and a note moves alone.
    @Test func draggingResizesAreasAndMovesNotes() {
        let grow = CanvasOrganizerDrag(kind: .resizeArea("coding"), delta: CanvasPoint(x: 60, y: -500)).apply(to: organized)
        #expect(grow.areas[0].width == 460 && grow.areas[0].height == CanvasOrganizerDrag.minimumAreaSize.height)
        #expect(grow.positions == organized.positions)

        let note = CanvasOrganizerDrag(kind: .moveNote("outside"), delta: CanvasPoint(x: -10, y: 5)).apply(to: organized)
        #expect(note.notes[1].x == 490 && note.notes[1].y == 505)
        #expect(note.areas == organized.areas)

        let area = CanvasOrganizerDrag(kind: .moveArea("coding"), delta: CanvasPoint(x: 5, y: 5)).apply(to: organized)
        #expect(area == organized.movingArea("coding", by: CanvasPoint(x: 5, y: 5)))

        #expect(CanvasOrganizerDrag(kind: .resizeArea("gone"), delta: CanvasPoint(x: 1, y: 1)).apply(to: organized) == organized)
        #expect(CanvasOrganizerDrag(kind: .moveNote("gone"), delta: CanvasPoint(x: 1, y: 1)).apply(to: organized) == organized)
    }

    /// A saved view's segment lights up when the canvas looks where it saved, give or take a
    /// fraction of a point.
    @Test func aViewSegmentLightsUpOnlyForItsOwnCamera() {
        let camera = CanvasCamera(x: 10, y: 20, zoom: 0.8)
        #expect(CanvasViewsStrip.same(camera, CanvasCamera(x: 10.2, y: 19.9, zoom: 0.8)))
        #expect(!CanvasViewsStrip.same(camera, CanvasCamera(x: 12, y: 20, zoom: 0.8)))
        #expect(!CanvasViewsStrip.same(camera, CanvasCamera(x: 10, y: 20, zoom: 0.9)))
    }
}
