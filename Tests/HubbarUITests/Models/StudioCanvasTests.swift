import AppKit
@testable import HubbarCore
import HubbarSample
import HubbarStage
@testable import HubbarUI
import SwiftUI
import Testing

/// The parts between a hand and the layout: the camera, drags in world units and where things
/// sit.
@MainActor
struct StudioCanvasTests {
    /// Shows nothing and counts what it is asked, with someone watching.
    private final class Screen: CanvasScreen {
        var isWatched = true
        var shown: [CanvasViewport] = [], rested: [CanvasViewport] = [], clock = false
        func show(_ viewport: CanvasViewport) { shown.append(viewport) }
        func rest(at viewport: CanvasViewport) { rested.append(viewport) }
        func runClock(_ on: Bool) { clock = on }
    }

    // MARK: Camera

    @Test func theCameraTellsViewsOnlyWhereItRests() async throws {
        let camera = StudioCamera(), screen = Screen()
        camera.attach(screen)
        for _ in 0 ..< 5 { camera.move { $0.pan(by: CGSize(width: -10, height: 0)) } }
        #expect(screen.shown.count == 5 && camera.viewport.pan.width == -50)
        #expect(camera.resting == CanvasViewport() && screen.rested.count == 1, "nothing is drawn again while it moves")
        for _ in 0 ..< 100 where screen.rested.count < 2 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(screen.rested.last == camera.viewport && camera.resting == camera.viewport)
    }

    @Test func aFlightRunsTheClockAndAPressLandsOnWhatIsShown() {
        let camera = StudioCamera(), screen = Screen()
        camera.attach(screen)
        camera.zoom(to: 1)
        #expect(screen.clock && camera.viewport.zoom == CanvasViewport.defaultZoom)
        camera.tick(0.05)
        let partway = camera.viewport
        #expect(partway.zoom > CanvasViewport.defaultZoom && partway.zoom < 1)
        camera.settle()
        #expect(!screen.clock && camera.resting == partway)
        camera.zoom(by: 1.2)
        camera.zoom(by: 1.2)
        #expect(abs(camera.destination.zoom - partway.zoom * 1.44) < 0.0001, "presses in a row add up")
        camera.tick(1)
        #expect(camera.percent == Int((camera.viewport.zoom * 100).rounded()))
    }

    @Test func revealingMovesNoFurtherThanItTakes() {
        let camera = StudioCamera()
        camera.size = CGSize(width: 1000, height: 800)
        camera.zoom(to: 1)
        let start = camera.viewport
        let origin = start.worldPoint(for: CGPoint(x: 300, y: 300))
        camera.reveal(CGRect(x: origin.x, y: origin.y, width: 200, height: 200), margin: 24)
        #expect(camera.viewport == start)
        camera.reveal(CGRect(x: origin.x + 600, y: origin.y + 300, width: 200, height: 200), margin: 24)
        #expect(abs(camera.viewport.pan.width - start.pan.width + 124) < 0.01)
        #expect(abs(camera.viewport.pan.height - start.pan.height + 24 + StudioCamera.dockRoom) < 0.01, "clear of the dock")
    }

    // MARK: Drags

    /// What is dragged stays under the pointer at every zoom, also when the canvas pans under it.
    @Test func aDragFollowsThePointerThroughAMovingCamera() {
        for zoom in [0.35, 0.68, 1, 1.5] as [CGFloat] {
            let drags = StudioDrags(), screen = Screen()
            drags.camera.attach(screen)
            drags.camera.move { $0.fly(to: CanvasViewport(pan: CGSize(width: 45, height: -20), zoom: zoom)); $0.finish() }
            var latest = CGSize.zero
            func drag(to point: CGPoint) {
                drags.drag(from: CGPoint(x: 400, y: 300), to: point) { latest = CGSize(width: $1.x - $0.x, height: $1.y - $0.y) }
            }
            drag(to: CGPoint(x: 484, y: 248))
            #expect(abs(latest.width * zoom - 84) < 0.001 && abs(latest.height * zoom + 52) < 0.001)
            #expect(!screen.clock)
            // Held at the right edge, the canvas slides left and the drag gains just as much.
            drag(to: CGPoint(x: drags.camera.size.width - 2, y: 300))
            #expect(screen.clock)
            let before = latest.width, pan = drags.camera.viewport.pan.width
            drags.camera.tick(0.1)
            let slid = pan - drags.camera.viewport.pan.width
            #expect(slid > 50 && abs((latest.width - before) * zoom - slid) < 0.001)
            drags.end()
            #expect(!screen.clock)
        }
    }

    @Test func escapeDropsADragUntilTheButtonIsUp() {
        let drags = StudioDrags()
        var moves = 0
        func drag() { drags.drag(from: .zero, to: CGPoint(x: 50, y: 50)) { _, _ in moves += 1 } }
        drag()
        drags.move(CanvasOrganizerDrag(kind: .moveNote("n"), delta: CanvasPoint(x: 1, y: 1)), on: CanvasLayout())
        drags.drop()
        #expect(drags.canvas == nil)
        let before = moves
        drag()
        #expect(moves == before)
        drags.released()
        drag()
        #expect(moves > before)
    }

    @Test func movingABoxNeverPlacedStartsFromWhereItIsDrawn() {
        let drag = CanvasOrganizerDrag(kind: .moveNode(.pool("p")), delta: CanvasPoint(x: 5, y: -5), unsavedSpots: ["pool:p": CanvasPoint(x: 100, y: 100)])
        #expect(drag.apply(to: CanvasLayout())[.pool("p")] == CanvasPoint(x: 105, y: 95))
        var placed = CanvasLayout()
        placed[.pool("p")] = CanvasPoint(x: 1, y: 2)
        #expect(drag.apply(to: placed)[.pool("p")] == CanvasPoint(x: 6, y: -3))
    }

    /// Moving a box through the studio's own handler shows it at once and saves it once.
    @Test func aMovedBoxIsSavedOnceWhenLetGo() {
        let content = Sample.small
        var layout = content.layout, writes = 0
        let studio = InfiniteCanvasStudio(layout: Binding(get: { layout }, set: { layout = $0; writes += 1 }), content: content)
        let node = StudioNode.source(content.sources[0].id), start = studio.scene.position(node)
        let handler = studio.boxDrag(.moveNode(node))
        handler.changed(.zero, CGPoint(x: 10, y: 5))
        handler.changed(.zero, CGPoint(x: 30, y: 20))
        #expect(writes == 0 && studio.drags.canvas?[node] == CanvasPoint(x: start.x + 30, y: start.y + 20))
        handler.ended()
        #expect(writes == 1 && layout.canvas[node] == CanvasPoint(x: start.x + 30, y: start.y + 20))
    }

    /// A machine's wire pulled onto a menu is judged on the way and adds its block when dropped.
    @Test func aWirePulledFromAMachineToAMenuAddsItsBlock() throws {
        let content = Sample.small
        var layout = content.layout
        layout.items = [MenuBarEntry(id: "bar", name: "Bar", columns: [MenuColumn(id: "c")])]
        let studio = InfiniteCanvasStudio(layout: Binding(get: { layout }, set: { layout = $0 }), content: content.with(layout))
        let machine = StudioNode.source("mac-studio")
        let menu = studio.scene.frame(.item("bar"))
        let port = studio.wirePort(for: machine)
        port.drag.changed(.zero, CGPoint(x: menu.midX, y: menu.midY))
        #expect(studio.drags.wireTarget == StudioDrags.WireTarget(node: .item("bar"), refusal: nil))
        port.drag.ended()
        #expect(studio.drags.wire == nil)
        #expect(layout.items[0].columns[0].blocks.map(\.subject) == [.machine("mac-studio")])
    }
}
