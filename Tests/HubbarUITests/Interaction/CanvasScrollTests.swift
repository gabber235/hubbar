import AppKit
@testable import HubbarUI
import Testing

@MainActor
struct CanvasScrollTests {
    /// A scroll over a scroll area that can move belongs to that area: the canvas must not pan under
    /// it. Over an area whose content fits, one already at its end, or the bare canvas, it pans.
    @Test func aScrollOverAScrollAreaLeavesTheCanvasStill() throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        let root = NSView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        window.contentView = root
        let host = NSView(frame: root.bounds), camera = StudioCamera()
        let surface = CanvasSurfaceView(camera: camera, host: host)
        surface.frame = root.bounds
        camera.size = root.bounds.size
        camera.attach(surface)
        root.addSubview(surface)
        defer { surface.teardown() }
        func scrollArea(x: CGFloat, contentHeight: CGFloat) -> NSScrollView {
            let area = NSScrollView(frame: CGRect(x: x, y: 100, width: 200, height: 300))
            area.documentView = FlippedView(frame: CGRect(x: 0, y: 0, width: 200, height: contentHeight))
            host.addSubview(area)
            return area
        }
        let editor = scrollArea(x: 500, contentHeight: 900) // an open editor taller than its frame
        _ = scrollArea(x: 100, contentHeight: 120) // a list that fits
        editor.contentView.scroll(to: .zero)

        func scrollEvent(at point: CGPoint, phase: NSEvent.Phase, dy: Int64) throws -> NSEvent {
            let event = try #require(NSEvent.mouseEvent(
                with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
            )?.cgEvent)
            event.type = .scrollWheel
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: dy)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            return try #require(NSEvent(cgEvent: event))
        }
        /// Whether the canvas moved.
        func pans(at point: CGPoint, phase: NSEvent.Phase = .began, dy: Int64 = -12) throws -> Bool {
            // Through the event system a window point can come back shifted (168 points lower on
            // CI's runner, off the editor), so aim again by the shift and check it landed.
            let aim = try scrollEvent(at: point, phase: phase, dy: dy).locationInWindow
            let event = try scrollEvent(at: CGPoint(x: 2 * point.x - aim.x, y: 2 * point.y - aim.y), phase: phase, dy: dy)
            #expect(event.locationInWindow == point)
            let before = camera.viewport
            let passed = surface.handle(event) != nil
            #expect(passed == (camera.viewport == before))
            // Back again, so every scroll meets the areas where they were put.
            let moved = camera.viewport != before
            camera.fly(to: before)
            return moved
        }
        let over = CGPoint(x: 600, y: 300), list = CGPoint(x: 200, y: 300), bare = CGPoint(x: 400, y: 550)
        #expect(try !pans(at: over), "the canvas stays still under an overflowing scroll area")
        #expect(try pans(at: list), "a scroll area that fits pans the canvas")
        #expect(try pans(at: bare))
        // A swipe that begins on the bare canvas keeps panning when an editor slides under the pointer.
        #expect(try pans(at: bare) && pans(at: over, phase: .changed))
        // And one that begins over the editor stays with it, wherever the pointer drifts.
        #expect(try !pans(at: over) && !pans(at: bare, phase: .changed))
        // At its top already, a new swipe toward the top has nothing to move there but the canvas.
        #expect(try pans(at: over, dy: 12))
    }
}
