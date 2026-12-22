import Foundation
@testable import HubbarCore
@testable import HubbarUI
import Testing

@MainActor
struct CanvasViewportTests {
    @Test func nodeDragDeltaTracksMouseOneToOneAtEveryZoomLevel() {
        for zoom in [0.35, 0.68, 1.0, 1.5] as [CGFloat] {
            let viewport = CanvasViewport(pan: CGSize(width: 45, height: -20), zoom: zoom)
            let startWorld = CanvasPoint(x: 200, y: 120)
            let screenDelta = CGSize(width: 84, height: -52)

            let startScreen = viewport.screenPoint(for: startWorld)
            let worldDelta = viewport.worldDelta(forScreenDelta: screenDelta)
            let endWorld = CanvasPoint(x: startWorld.x + worldDelta.x, y: startWorld.y + worldDelta.y)
            let endScreen = viewport.screenPoint(for: endWorld)

            #expect(abs((endScreen.x - startScreen.x) - screenDelta.width) < 1e-6)
            #expect(abs((endScreen.y - startScreen.y) - screenDelta.height) < 1e-6)
        }
    }

    @Test func zoomingAroundViewportCenterOrPointerKeepsAnchorFixed() {
        let initial = CanvasViewport(pan: CGSize(width: 120, height: 80), zoom: 0.8)
        let center = CGPoint(x: 450, y: 380)
        let worldAtCenterBefore = initial.worldPoint(for: center)

        let zoomedOut = initial.zoomed(to: 0.5, around: center)
        let screenAfterOut = zoomedOut.screenPoint(for: worldAtCenterBefore)
        #expect(abs(screenAfterOut.x - center.x) < 1e-5)
        #expect(abs(screenAfterOut.y - center.y) < 1e-5)

        let pointer = CGPoint(x: 610, y: 210)
        let worldAtPointerBefore = zoomedOut.worldPoint(for: pointer)
        let zoomedIn = zoomedOut.zoomed(by: CanvasViewport.scrollZoomFactor(deltaY: 3, precise: false), around: pointer)
        let screenAfterIn = zoomedIn.screenPoint(for: worldAtPointerBefore)
        #expect(abs(screenAfterIn.x - pointer.x) < 1e-5)
        #expect(abs(screenAfterIn.y - pointer.y) < 1e-5)
        #expect(zoomedIn.zoom > zoomedOut.zoom)
    }

    @Test func fitCentersBoundsInsideViewport() {
        let bounds = CGRect(x: 60, y: 60, width: 1200, height: 600)
        let viewportSize = CGSize(width: 900, height: 700)
        let fitted = CanvasViewport.fit(bounds: bounds, in: viewportSize)
        let topLeft = fitted.screenPoint(for: CanvasPoint(x: bounds.minX, y: bounds.minY))
        let bottomRight = fitted.screenPoint(for: CanvasPoint(x: bounds.maxX, y: bounds.maxY))
        let midX = (topLeft.x + bottomRight.x) / 2
        let midY = (topLeft.y + bottomRight.y) / 2
        #expect(abs(midX - viewportSize.width / 2) < 1)
        #expect(abs(midY - viewportSize.height / 2) < 1)
    }
}
