import Foundation
@testable import HubbarCore
@testable import HubbarUI
import Testing

@MainActor
struct CanvasInputRouterTests {
    @Test func canvasInputRouterRoutesMiddleMousePanAndModifierScrollZoom() {
        var router = CanvasInputRouter()
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)

        // Non-middle buttons and clicks outside bounds pass through.
        #expect(router.handleMiddleMouseDown(buttonNumber: 0, at: CGPoint(x: 100, y: 100), in: bounds) == .passthrough)
        #expect(router.handleMiddleMouseDown(buttonNumber: 2, at: CGPoint(x: 900, y: 100), in: bounds) == .passthrough)
        #expect(router.handleMiddleMouseDragged(to: CGPoint(x: 120, y: 130)) == .passthrough)
        #expect(router.handleMiddleMouseUp() == .passthrough)

        // Middle mouse drag pans regardless of what is underneath and tracks deltas cleanly.
        #expect(router.handleMiddleMouseDown(buttonNumber: 2, at: CGPoint(x: 100, y: 100), in: bounds) == .consume)
        #expect(router.isMiddleDragging)
        #expect(router.handleMiddleMouseDragged(to: CGPoint(x: 145, y: 80)) == .pan(CGSize(width: 45, height: -20)))
        #expect(router.handleMiddleMouseUp() == .consume)
        #expect(!router.isMiddleDragging)

        // Cancel stops an in-flight drag.
        _ = router.handleMiddleMouseDown(buttonNumber: 2, at: CGPoint(x: 10, y: 10), in: bounds)
        router.cancel()
        #expect(!router.isMiddleDragging)

        // Scroll outside canvas passes through (so right inspector still scrolls).
        #expect(router.handleScroll(deltaX: 0, deltaY: -10, precise: true, zoomModifierHeld: false, at: CGPoint(x: 850, y: 200), in: bounds) == .passthrough)

        // Ctrl/Cmd + scroll zooms anchored at the pointer.
        let pointer = CGPoint(x: 320, y: 240)
        let zoomAction = router.handleScroll(deltaX: 0, deltaY: 20, precise: true, zoomModifierHeld: true, at: pointer, in: bounds)
        if case let .zoom(factor, anchor) = zoomAction {
            #expect(factor > 1.0)
            #expect(anchor == pointer)
        } else {
            Issue.record("Expected zoom action, got \(zoomAction)")
        }
        #expect(router.handleScroll(deltaX: 0, deltaY: 0, precise: true, zoomModifierHeld: true, at: pointer, in: bounds) == .consume)

        // Plain scroll pans (precise 1x, discrete 12x).
        #expect(router.handleScroll(deltaX: 10, deltaY: -5, precise: true, zoomModifierHeld: false, at: pointer, in: bounds) == .pan(CGSize(width: 10, height: -5)))
        #expect(router.handleScroll(deltaX: 1, deltaY: -2, precise: false, zoomModifierHeld: false, at: pointer, in: bounds) == .pan(CGSize(width: 12, height: -24)))
        #expect(router.handleScroll(deltaX: 0, deltaY: 0, precise: true, zoomModifierHeld: false, at: pointer, in: bounds) == .consume)
    }
}
