import AppKit
import Foundation
@testable import HubbarCore
import HubbarSample
import HubbarStage
@testable import HubbarUI
import SwiftUI
import Testing

/// A right click on empty canvas: where the Add menu opens and where what it adds goes.
@MainActor
struct StudioAddSpotTests {
    @Test func theClickGoesThroughTheCamera() {
        let viewport = CanvasViewport(pan: CGSize(width: 100, height: -40), zoom: 0.5)
        let spot = StudioAddSpot(click: CGPoint(x: 300, y: 160), viewport: viewport)
        #expect(spot.screen == CGPoint(x: 300, y: 160))
        #expect(spot.world == CanvasPoint(x: 400, y: 400))
    }

    @Test func theMenuOpensAtThePointerAndStaysInside() {
        let viewport = CanvasViewport()
        let menu = CGSize(width: 360, height: 340)
        let canvas = CGSize(width: 1200, height: 752)
        func origin(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            StudioAddSpot(click: CGPoint(x: x, y: y), viewport: viewport).menuOrigin(in: canvas, menu: menu)
        }
        #expect(origin(100, 200) == CGPoint(x: 100, y: 200))
        // Near the right and bottom edges it moves in just enough to stay whole.
        #expect(origin(1100, 700) == CGPoint(x: 828, y: 400))
        // Never past the top left margin, even in a canvas too small for it.
        #expect(StudioAddSpot(click: .zero, viewport: viewport).menuOrigin(in: CGSize(width: 200, height: 200), menu: menu) == CGPoint(x: 12, y: 12))
    }

    @Test func aRightClickOrControlClickOpensIt() {
        #expect(StudioAddSpot.opensMenu(.rightMouseDown, flags: []))
        #expect(StudioAddSpot.opensMenu(.leftMouseDown, flags: [.control]))
        #expect(StudioAddSpot.opensMenu(.leftMouseDown, flags: [.control, .capsLock]))
        #expect(!StudioAddSpot.opensMenu(.leftMouseDown, flags: []))
        #expect(!StudioAddSpot.opensMenu(.leftMouseDown, flags: [.command]))
        #expect(!StudioAddSpot.opensMenu(.otherMouseDown, flags: [.control]))
        #expect(!StudioAddSpot.opensMenu(.rightMouseUp, flags: []))
    }

    /// Every kind added for a clicked spot lands there: a box with its top left on it, an area
    /// or a note with its middle on it.
    @Test func eachKindLandsOnTheClickedSpot() {
        let content = Sample.small
        let stage = StudioAddAndFindTests.Stage(content.layout)
        let studio = stage.studio(content: content)
        let spot = CanvasPoint(x: 1234, y: 567)

        studio.add(.menuBarItem, at: spot)
        studio.add(.hoverPanel, at: spot)
        studio.add(.budget, at: spot)
        studio.add(.source, at: spot)
        studio.addSource(.machine, at: spot)
        studio.add(.area, at: spot)
        studio.add(.note, at: spot)

        let canvas = stage.layout.canvas
        #expect(canvas[.item(stage.layout.items.last!.id)] == spot)
        #expect(canvas[.hover(stage.layout.hoverPanels.last!.id)] == spot)
        #expect(canvas[.pool(stage.budgets.last!.last!.id)] == spot)
        for source in stage.sources {
            #expect(canvas[.source(source.id)] == spot)
        }
        let area = stage.layout.canvas.areas[0]
        #expect(area.x + area.width / 2 == spot.x && area.y + area.height / 2 == spot.y)
        let note = stage.layout.canvas.notes[0]
        #expect(note.x + note.width / 2 == spot.x && note.y + 50 == spot.y)
    }

    /// Without a clicked spot, as from the toolbar, Command N or Find, each kind goes to the middle
    /// of what the canvas shows, by the same rules as a clicked spot.
    @Test func withoutASpotEachKindGoesToTheMiddleOfTheView() {
        let content = Sample.small
        let stage = StudioAddAndFindTests.Stage(content.layout)
        let studio = stage.studio(content: content)
        let middle = studio.visibleCenter

        studio.add(.menuBarItem)
        studio.add(.hoverPanel)
        studio.add(.budget)
        studio.add(.source)
        studio.addSource(.machine)
        studio.add(.area)
        studio.add(.note)

        let canvas = stage.layout.canvas
        #expect(canvas[.item(stage.layout.items.last!.id)] == middle)
        #expect(canvas[.hover(stage.layout.hoverPanels.last!.id)] == middle)
        #expect(canvas[.pool(stage.budgets.last!.last!.id)] == middle)
        for source in stage.sources {
            #expect(canvas[.source(source.id)] == middle)
        }
        let area = canvas.areas[0]
        #expect(area.x + area.width / 2 == middle.x && area.y + area.height / 2 == middle.y)
        let note = canvas.notes[0]
        #expect(note.x + note.width / 2 == middle.x && note.y + 50 == middle.y)
    }

    /// A budget or source the app refused to save leaves no spot behind for a box that is not there.
    @Test func aRefusedSaveLeavesNoSpot() {
        let content = Sample.small
        var layout = content.layout
        let studio = InfiniteCanvasStudio(
            layout: Binding(get: { layout }, set: { layout = $0 }),
            content: content,
            actions: StudioActions(upsertSource: { _, _ in "No room" }, replaceBudgets: { _ in "No room" })
        )
        let before = layout.canvas.positions

        studio.add(.budget, at: CanvasPoint(x: 10, y: 20))
        studio.add(.source, at: CanvasPoint(x: 10, y: 20))

        #expect(layout.canvas.positions == before)
    }

    /// The Block panel under a plus line keeps the place its own clamp gave it before it shared
    /// the Add menu's stay inside rule.
    @Test func theBlockPanelStaysWhereItWas() {
        let panel = CGSize(width: StudioBlockPalette.width, height: StudioBlockPalette.maxHeight)
        let viewport = CGSize(width: 1100, height: 712)
        let bar = InfiniteCanvasStudio.liveBarHeight
        for anchor in [CGPoint(x: 0, y: 0), CGPoint(x: 300, y: 200), CGPoint(x: 1000, y: 700), CGPoint(x: -50, y: 900)] {
            let before = CGPoint(
                x: max(16, min(anchor.x, viewport.width - panel.width - 16)),
                y: max(16, min(anchor.y + 4, viewport.height + bar - panel.height - 16))
            )
            let now = StayInside.origin(of: panel, at: CGPoint(x: anchor.x, y: anchor.y + 4), in: CGSize(width: viewport.width, height: viewport.height + bar), margin: 16)
            #expect(now == before)
        }
        let spot = StudioBlockDrag.DropTarget(target: .menuBar(itemID: "main"), index: 0)
        #expect(StudioBlockPalettePlace.plusLine(spot, anchor: .zero).insertAt == spot)
        #expect(StudioBlockPalettePlace.toolbar.insertAt == nil)
    }

    /// The catcher over the canvas takes only presses that open the menu, and hands the click on.
    @Test func theCatcherOpensOnARightOrControlClick() {
        var opened: [CGPoint] = []
        let view = CanvasMenuClick.ClickView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        view.open = { opened.append($0) }
        // With no press in progress it lets everything through to the canvas.
        #expect(view.hitTest(CGPoint(x: 10, y: 10)) == nil)

        func press(_ type: NSEvent.EventType, flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: CGPoint(x: 40, y: 260), modifierFlags: flags, timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )!
        }
        view.rightMouseDown(with: press(.rightMouseDown))
        view.mouseDown(with: press(.leftMouseDown, flags: .control))
        #expect(opened.count == 2)
        #expect(opened[0] == opened[1])
    }

    /// The Add menu opened at a clicked spot draws over the canvas, near an edge too.
    @Test func theMenuAtTheSpotStaysInTheWindow() async throws {
        let content = Sample.small
        for click in [CGPoint(x: 120, y: 200), CGPoint(x: 1080, y: 740)] {
            let spot = StudioAddSpot(click: click, viewport: CanvasViewport())
            let screen = try await draw(InfiniteCanvasStudio(layout: .constant(content.layout), content: content, addMenuPlace: .spot(spot)), 1100, 760, says: ["Menu bar item"])
            try await screen.settle()
            let menu = try #require(screen.find("add-menu"))
            #expect(CGRect(origin: .zero, size: screen.size).contains(menu.frame), "the menu stays inside the window")
        }
    }
}
