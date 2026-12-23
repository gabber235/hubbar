import CoreGraphics
import Foundation
import HubbarCore
@testable import HubbarUI
import Testing

/// How the canvas answers a hand: what moves it, how far, and where it stops.
struct CanvasMotionTests {
    private let size = CGSize(width: 800, height: 600)
    private let pointer = CGPoint(x: 320, y: 240)
    private let frame = 1.0 / 120

    private func world(_ motion: CanvasMotion, _ point: CGPoint) -> CanvasPoint { motion.viewport.worldPoint(for: point) }

    private func isNear(_ lhs: CanvasPoint, _ rhs: CanvasPoint) -> Bool { abs(lhs.x - rhs.x) < 0.01 && abs(lhs.y - rhs.y) < 0.01 }

    /// Plays frames until the canvas rests; how many it took.
    private func settle(_ motion: inout CanvasMotion) -> Int {
        for count in 0 ..< 2000 {
            if !motion.isMoving { return count }
            motion.step(frame)
        }
        Issue.record("the canvas never came to rest")
        return 2000
    }

    private func scroll(_ x: CGFloat, _ y: CGFloat, precise: Bool = true, zooms: Bool = false, _ stage: CanvasInputEvent.Stage = .moved, at point: CGPoint? = nil, time: TimeInterval = 0) -> CanvasInputEvent {
        .scroll(CGSize(width: x, height: y), precise: precise, zooms: zooms, stage: stage, at: point ?? pointer, time: time)
    }

    // MARK: Panning

    @Test func aTrackpadPanFollowsTheFingersPointForPoint() {
        var input = CanvasInput(), motion = CanvasMotion()
        for (stage, delta) in [(CanvasInputEvent.Stage.began, 3.0), (.moved, 10), (.momentum, 6), (.momentum, 1)] {
            #expect(input.handle(scroll(delta, -delta, stage), in: size, motion: &motion) == .take)
        }
        #expect(motion.viewport.pan == CGSize(width: 20, height: -20))
        #expect(!motion.isMoving, "the system's own momentum is all the momentum there is")
    }

    @Test func aWheelClickGlidesTheWholeWayAndClicksAddUp() {
        var input = CanvasInput(), motion = CanvasMotion()
        _ = input.handle(scroll(0, -2, precise: false, .loose, time: 1), in: size, motion: &motion)
        motion.step(frame)
        let first = motion.viewport.pan.height
        #expect(first < 0 && first > -24, "it eases after the wheel instead of jumping")
        _ = input.handle(scroll(0, -1, precise: false, .loose, time: 1.05), in: size, motion: &motion)
        _ = settle(&motion)
        #expect(abs(motion.viewport.pan.height + 36) < 0.001)
    }

    @Test func aDraggedPanCoastsOnlyWhenLetGoMoving() {
        func drag(pause: TimeInterval) -> (CanvasMotion, atRelease: CGFloat) {
            var input = CanvasInput(), motion = CanvasMotion()
            #expect(input.handle(.press(.middle, at: pointer), in: size, motion: &motion) == .take)
            for step in 1 ... 10 {
                let point = CGPoint(x: pointer.x + CGFloat(step) * 8, y: pointer.y)
                #expect(input.handle(.drag(to: point, time: Double(step) * frame), in: size, motion: &motion) == .take)
            }
            #expect(motion.viewport.pan.width == 80)
            #expect(input.handle(.release(.middle, time: 10 * frame + pause), in: size, motion: &motion) == .take)
            return (motion, motion.viewport.pan.width)
        }
        var (moving, start) = drag(pause: 0)
        #expect(settle(&moving) > 10)
        #expect(moving.viewport.pan.width > start + 50)
        #expect(!drag(pause: 0.3).0.isMoving, "a pointer that stopped first leaves the canvas where it is")
    }

    @Test func aPressStopsACoastingCanvas() {
        var input = CanvasInput(), motion = CanvasMotion()
        motion.wheel(by: CGSize(width: 0, height: 400))
        motion.step(frame)
        #expect(input.handle(.press(.left, at: pointer), in: size, motion: &motion) == .pass, "a plain press still reaches what is under it")
        #expect(!motion.isMoving)
    }

    @Test func theSpaceBarMakesTheLeftButtonPan() {
        var input = CanvasInput(), motion = CanvasMotion()
        #expect(input.handle(.space(down: true, at: CGPoint(x: -5, y: 0)), in: size, motion: &motion) == .pass, "away from the canvas it presses buttons")
        #expect(input.handle(.space(down: true, at: pointer), in: size, motion: &motion) == .take)
        #expect(input.handle(.press(.left, at: pointer), in: size, motion: &motion) == .take)
        #expect(input.handle(.space(down: false, at: pointer), in: size, motion: &motion) == .take)
        _ = input.handle(.drag(to: CGPoint(x: 350, y: 250), time: 0), in: size, motion: &motion)
        #expect(motion.viewport.pan == CGSize(width: 30, height: 10), "a pan under way outlasts the key")
        _ = input.handle(.release(.left, time: 1), in: size, motion: &motion)
        #expect(input.panning == nil)
        #expect(input.handle(.drag(to: pointer, time: 2), in: size, motion: &motion) == .pass)
    }

    /// The view that found the bare canvas under a press goes on seeing the drag it started.
    @Test func aDragOfTheBareCanvasPansAndPassesOn() {
        var input = CanvasInput(), motion = CanvasMotion()
        _ = input.handle(.press(.left, at: pointer), in: size, motion: &motion)
        #expect(input.handle(.drag(to: CGPoint(x: 330, y: 240), time: 0), in: size, motion: &motion) == .pass)
        #expect(motion.viewport.pan == .zero)
        input.panFromPress()
        #expect(input.handle(.drag(to: CGPoint(x: 340, y: 240), time: 0.01), in: size, motion: &motion) == .pass)
        #expect(motion.viewport.pan.width == 20, "from where the button went down")
        #expect(input.handle(.release(.left, time: 1), in: size, motion: &motion) == .pass)
        #expect(input.panning == nil)
    }

    // MARK: Zooming

    @Test func everyZoomKeepsThePointUnderThePointer() {
        var input = CanvasInput(), motion = CanvasMotion()
        motion.pan(by: CGSize(width: 45, height: -20))
        let before = world(motion, pointer)
        _ = input.handle(.pinch(0.3, stage: .began, at: pointer), in: size, motion: &motion)
        _ = input.handle(.pinch(0, stage: .ended, at: pointer), in: size, motion: &motion)
        #expect(motion.viewport.zoom > 0.8 && isNear(world(motion, pointer), before))
        let pinched = motion.viewport.zoom
        _ = input.handle(scroll(0, 20, zooms: true, .began), in: size, motion: &motion)
        #expect(motion.viewport.zoom > pinched && isNear(world(motion, pointer), before))
        _ = input.handle(scroll(0, -1, precise: false, zooms: true, .loose, time: 9), in: size, motion: &motion)
        let scrolled = motion.viewport.zoom
        _ = settle(&motion)
        #expect(motion.viewport.zoom < scrolled && isNear(world(motion, pointer), before))
    }

    @Test func aPinchPastTheLimitGivesALittleAndSpringsBack() {
        var input = CanvasInput(), motion = CanvasMotion()
        for _ in 0 ..< 30 { _ = input.handle(.pinch(0.2, stage: .moved, at: pointer), in: size, motion: &motion) }
        #expect(motion.viewport.zoom > CanvasViewport.maxZoom && motion.viewport.zoom < CanvasViewport.maxZoom * 1.3)
        let held = world(motion, pointer)
        _ = input.handle(.pinch(0, stage: .ended, at: pointer), in: size, motion: &motion)
        #expect(motion.isMoving)
        _ = settle(&motion)
        #expect(motion.viewport.zoom == CanvasViewport.maxZoom && isNear(world(motion, pointer), held))
    }

    @Test func aFlightLandsExactlyWithoutOvershooting() {
        var motion = CanvasMotion()
        let target = CanvasViewport(pan: CGSize(width: -900, height: 300), zoom: 1.5)
        motion.fly(to: target)
        #expect(motion.destination == target && motion.viewport == CanvasViewport())
        var last = motion.viewport.zoom
        for _ in 0 ..< 2000 where motion.isMoving {
            motion.step(frame)
            #expect(motion.viewport.zoom >= last && motion.viewport.zoom <= target.zoom)
            last = motion.viewport.zoom
        }
        #expect(motion.viewport == target)
    }

    @Test func reduceMotionLandsEverythingAtOnce() {
        var input = CanvasInput(), motion = CanvasMotion()
        motion.calm = true
        _ = input.handle(scroll(0, -2, precise: false, .loose), in: size, motion: &motion)
        #expect(motion.viewport.pan.height == -24)
        _ = input.handle(scroll(0, 3, precise: false, zooms: true, .loose, time: 5), in: size, motion: &motion)
        #expect(motion.viewport.zoom > CanvasViewport.defaultZoom)
        for _ in 0 ..< 30 { _ = input.handle(.pinch(0.2, stage: .moved, at: pointer), in: size, motion: &motion) }
        #expect(motion.viewport.zoom == CanvasViewport.maxZoom, "no give past the limits")
        motion.drag(by: CGSize(width: 40, height: 0), at: 0)
        motion.drag(by: CGSize(width: 40, height: 0), at: frame)
        motion.release(at: frame)
        motion.fly(to: CanvasViewport())
        #expect(!motion.isMoving && motion.viewport == CanvasViewport())
    }

    // MARK: Who a scroll belongs to

    @Test func aSwipeStaysWithWhatItBeganOver() {
        var input = CanvasInput(), motion = CanvasMotion()
        func swipe(_ stage: CanvasInputEvent.Stage, overArea: Bool) -> CanvasInput.Answer {
            input.handle(scroll(0, -10, stage), in: size, motion: &motion) { _ in overArea }
        }
        #expect(swipe(.began, overArea: true) == .pass)
        #expect(swipe(.moved, overArea: false) == .pass && swipe(.momentum, overArea: false) == .pass, "a list that reached its end keeps the swipe")
        #expect(motion.viewport.pan == .zero)
        #expect(swipe(.began, overArea: false) == .take, "the next swipe moves the canvas from there")
        #expect(swipe(.moved, overArea: true) == .take && swipe(.momentum, overArea: true) == .take)
        #expect(motion.viewport.pan.height == -30)
    }

    @Test func aTurnOfTheWheelStaysWithWhatItBeganOverUntilItPauses() {
        var input = CanvasInput(), motion = CanvasMotion()
        func click(_ time: TimeInterval, overArea: Bool) -> CanvasInput.Answer {
            input.handle(scroll(0, -1, precise: false, .loose, time: time), in: size, motion: &motion) { _ in overArea }
        }
        #expect(click(1, overArea: true) == .pass)
        #expect(click(1.1, overArea: false) == .pass)
        #expect(click(2, overArea: false) == .take)
    }

    @Test func eventsOutsideTheCanvasPassOn() {
        var input = CanvasInput(), motion = CanvasMotion()
        let outside = CGPoint(x: 900, y: 100)
        for event in [scroll(5, 5, .began, at: outside), .pinch(0.2, stage: .began, at: outside), .smartZoom(at: outside), .press(.middle, at: outside)] {
            #expect(input.handle(event, in: size, motion: &motion) == .pass)
        }
        #expect(motion == CanvasMotion())
        #expect(input.handle(.smartZoom(at: pointer), in: size, motion: &motion) == .smartZoom(pointer))
    }

    // MARK: Edges

    @Test func aDragHeldAtAnEdgePansTowardIt() {
        let middle = CGPoint(x: 400, y: 300)
        func velocity(_ x: CGFloat, _ y: CGFloat, from start: CGPoint? = nil) -> CGSize {
            CanvasMotion.edgeVelocity(at: CGPoint(x: x, y: y), from: start ?? middle, in: size)
        }
        #expect(velocity(400, 300) == .zero)
        #expect(velocity(5, 300).width > 0 && velocity(795, 300).width < 0)
        #expect(velocity(400, 5).height > 0 && velocity(400, 595).height < 0)
        #expect(velocity(5, 300).width > velocity(25, 300).width, "faster closer to the edge")
        #expect(velocity(400, 14, from: CGPoint(x: 400, y: 14)) == .zero, "a drag that starts beside an edge stays put")
        var motion = CanvasMotion()
        motion.edgeVelocity = CGSize(width: -120, height: 0)
        for _ in 0 ..< 120 { motion.step(frame) }
        #expect(abs(motion.viewport.pan.width + 120) < 0.01)
        motion.edgeVelocity = .zero
        #expect(!motion.isMoving)
    }

    @Test func theDotsNeverCrowd() {
        #expect(CanvasGridView.step(at: CanvasViewport.defaultZoom) == 24 * CanvasViewport.defaultZoom)
        for zoom in stride(from: CanvasViewport.minZoom, through: CanvasViewport.maxZoom, by: 0.05) {
            #expect(CanvasGridView.step(at: zoom) >= 14)
        }
    }
}
