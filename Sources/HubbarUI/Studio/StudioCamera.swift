import CoreGraphics
import Foundation
import HubbarCore
import Observation

/// What draws the canvas at the camera's place (`CanvasSurfaceView`).
@MainActor
protocol CanvasScreen: AnyObject {
    /// Whether someone can see it move; a canvas drawn offscreen lands every move at once.
    var isWatched: Bool { get }
    /// Shows the world from `viewport`. Runs for every step, so it only moves layers.
    func show(_ viewport: CanvasViewport)
    /// The canvas came to rest at `viewport`: draw it sharp and let clicks land.
    func rest(at viewport: CanvasViewport)
    /// Starts or stops calling `StudioCamera.tick` for every frame of the display.
    func runClock(_ on: Bool)
}

/// The studio's camera. Where it looks is deliberately not observed: a view that read it would be
/// built again for every step of a pan. Views read `percent` and `resting`, which change rarely.
@MainActor @Observable
final class StudioCamera {
    /// The zoom, in whole percents.
    private(set) var percent = Int((CanvasViewport.defaultZoom * 100).rounded())
    /// Where the canvas looked when it last came to rest.
    private(set) var resting = CanvasViewport()
    /// Its zoom, for views that do not care where it looks.
    private(set) var restingZoom = CanvasViewport.defaultZoom
    /// The canvas's size on screen.
    var size = CGSize(width: 900, height: 760)
    /// What of that nothing floats over: all but the strip the dock takes at the bottom.
    var room: CGSize { CGSize(width: size.width, height: max(1, size.height - Self.dockRoom)) }
    static let dockRoom: CGFloat = 64

    @ObservationIgnored private var motion = CanvasMotion()
    @ObservationIgnored private(set) var opened = false
    @ObservationIgnored private var input = CanvasInput()
    @ObservationIgnored private weak var screen: (any CanvasScreen)?
    @ObservationIgnored private var restTask: Task<Void, Never>?
    /// Called after every step, so what is being dragged stays under the pointer.
    @ObservationIgnored var moved: () -> Void = {}

    /// Where the canvas looks right now.
    var viewport: CanvasViewport { motion.viewport }
    /// Where it will look once it lands.
    var destination: CanvasViewport { motion.destination }

    var center: CGPoint { CGPoint(x: room.width / 2, y: room.height / 2) }

    /// Whether it still moves, or has yet to come to rest where it stopped.
    var isMoving: Bool { restTask != nil || motion.isMoving }

    func attach(_ screen: any CanvasScreen) {
        self.screen = screen
        rest()
    }

    func move<Answer>(_ change: (inout CanvasMotion) -> Answer) -> Answer {
        // On a copy, since working out the change may read the camera.
        var next = motion
        let answer = change(&next)
        if screen?.isWatched != true { next.finish() }
        guard next != motion else { return answer }
        motion = next
        stepped()
        return answer
    }

    /// Moves by what a hand did. `area` tells whether a scroll area under the pointer has room.
    func handle(_ event: CanvasInputEvent, area: (CGSize) -> Bool) -> CanvasInput.Answer {
        move { input.handle(event, in: size, motion: &$0, area: area) }
    }

    var spaceHeld: Bool { input.spaceHeld }
    var isPanning: Bool { input.panning != nil }

    /// The press under way turned out to drag the bare canvas.
    func panFromPress() { input.panFromPress() }
    func letGo() { input.letGo() }

    func fly(to target: CanvasViewport) { move { $0.fly(to: target) } }

    /// Zooms by a factor around the middle of the canvas. Presses in a row add up.
    func zoom(by factor: CGFloat) { fly(to: destination.zoomed(to: destination.zoom * factor, around: center)) }
    func zoom(to zoom: CGFloat) { fly(to: destination.zoomed(to: zoom, around: center)) }

    /// Where a studio first looks: at everything when that can be read, else at the top left of it,
    /// close enough to read. Only the first call moves it; false after that.
    func open(on bounds: CGRect) -> Bool {
        guard !opened else { return false }
        opened = true
        guard bounds.width > 1, bounds.height > 1 else { return true }
        let whole = CanvasViewport.fit(bounds: bounds, in: room)
        // A little smaller when that keeps the tallest card clear of the dock.
        let margin: CGFloat = 40
        let readable = min(CanvasViewport.defaultZoom, max(0.6, (room.height - margin - 12) / bounds.height))
        motion.jump(to: whole.zoom >= readable ? whole : CanvasViewport(
            pan: CGSize(width: margin - bounds.minX * readable, height: margin - bounds.minY * readable), zoom: readable
        ))
        screen?.show(motion.viewport)
        percent = Int((motion.viewport.zoom * 100).rounded())
        rest()
        return true
    }

    /// Fits `bounds` in view, or goes back to the start when there is nothing to fit.
    func fit(_ bounds: CGRect, closest: CGFloat = 0.85) {
        fly(to: CanvasViewport.fit(bounds: bounds, in: room, closest: closest))
    }

    /// Brings `frame` whole into view, moving no more than it takes.
    func reveal(_ frame: CGRect, margin: CGFloat) {
        let target = destination
        let topLeft = target.screenPoint(for: CanvasPoint(x: frame.minX, y: frame.minY))
        func shift(_ start: CGFloat, _ length: CGFloat, _ end: CGFloat) -> CGFloat {
            // When it does not fit, its start shows.
            max(margin - start, min(0, end - start - length))
        }
        let delta = CGSize(
            width: shift(topLeft.x, frame.width * target.zoom, room.width - margin),
            height: shift(topLeft.y, frame.height * target.zoom, room.height - margin)
        )
        if delta != .zero { fly(to: target.translated(by: delta)) }
    }

    func setCalm(_ calm: Bool) { move { $0.calm = calm } }

    func tick(_ seconds: TimeInterval) {
        motion.step(seconds)
        stepped()
    }

    /// Comes to rest now, so a press lands on what is shown under it.
    func settle() {
        guard isMoving else { return }
        motion.stop()
        stepped()
        rest()
    }

    private func stepped() {
        screen?.show(motion.viewport)
        let shown = Int((motion.viewport.zoom * 100).rounded())
        if shown != percent { percent = shown }
        moved()
        screen?.runClock(motion.isMoving)
        restTask?.cancel()
        restTask = nil
        guard !motion.isMoving else { return }
        guard screen?.isWatched == true else { return rest() }
        // The next event of a swipe is a few milliseconds away; resting between two would cost a
        // full layout each time.
        restTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            if !Task.isCancelled { self?.rest() }
        }
    }

    private func rest() {
        restTask?.cancel()
        restTask = nil
        if resting != motion.viewport { resting = motion.viewport }
        if restingZoom != resting.zoom { restingZoom = resting.zoom }
        screen?.rest(at: resting)
    }
}
