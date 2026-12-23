import HubbarCore
import SwiftUI

/// Everything being dragged on the canvas, apart from the studio's root view so a drag draws only
/// what it moves. Drags are kept in world units and follow the pointer through the camera, so they
/// stay under it while the canvas pans at an edge.
@MainActor @Observable
final class StudioDrags {
    /// A wire being pulled out of a box's output dot, in world coordinates.
    struct Wire: Equatable {
        let from: StudioNode
        let start: CGPoint
        let cursor: CGPoint
    }

    /// The box a pulled wire is over, and why dropping it there would not link, when it would not.
    struct WireTarget: Equatable {
        let node: StudioNode
        let refusal: StudioRefusal?
    }

    let camera = StudioCamera()

    /// The canvas as the box, area or note being moved leaves it. It outlasts the drop until the
    /// layout has the change, so nothing jumps back for a frame.
    private(set) var canvas: CanvasLayout?
    private(set) var wire: Wire?
    private(set) var wireTarget: WireTarget?
    /// The box being drawn around things to pick them, in the world.
    var box: CGRect?
    /// The wire under the pointer, by id, which stands out while it is.
    var hoveredWire: String?
    /// The block being dragged. It changes only when the spot it would drop on does.
    var block: StudioBlockDrag?
    /// The menu whose ghost column the block is over, and whether it is over the remove zone.
    private(set) var ghost: String?
    private(set) var overRemoveZone = false
    /// Where the pointer is, in points from the canvas's top left.
    private(set) var pointer = CGPoint.zero

    private struct Held {
        /// Where the drag began, on the canvas view and in the world.
        let start: CGPoint
        let world: CGPoint
        var update: (_ start: CGPoint, _ now: CGPoint) -> Void
    }

    @ObservationIgnored private var held: Held?
    /// Escape dropped the drag, but the button is still down: it starts nothing new.
    @ObservationIgnored private(set) var dropped = false

    init() {
        camera.moved = { [weak self] in self?.follow() }
    }

    /// Follows a drag to `point`, in canvas view points. `update` gets where it began and where the
    /// pointer is now, in the world, and runs again whenever the canvas moves under the pointer.
    func drag(from start: CGPoint, to point: CGPoint, update: @escaping (_ start: CGPoint, _ now: CGPoint) -> Void) {
        guard !dropped else { return }
        let began = held ?? Held(start: start, world: world(at: start), update: update)
        held = Held(start: began.start, world: began.world, update: update)
        pointer = point
        follow()
        camera.move { $0.edgeVelocity = CanvasMotion.edgeVelocity(at: point, from: began.start, in: camera.size) }
    }

    /// The point on the canvas view of a world point a view reported. Views see the canvas as it
    /// last came to rest.
    func onScreen(_ world: CGPoint) -> CGPoint {
        camera.resting.screenPoint(for: CanvasPoint(x: world.x, y: world.y))
    }

    /// The world point views see at a point of the canvas view.
    func inWorld(_ point: CGPoint) -> CGPoint {
        let world = camera.resting.worldPoint(for: point)
        return CGPoint(x: world.x, y: world.y)
    }

    func move(_ drag: CanvasOrganizerDrag, on canvas: CanvasLayout) {
        self.canvas = drag.apply(to: canvas)
    }

    func pull(_ wire: Wire, over target: WireTarget?) {
        self.wire = wire
        if wireTarget != target { wireTarget = target }
    }

    func hover(ghost: String?, removeZone: Bool) {
        if self.ghost != ghost { self.ghost = ghost }
        if overRemoveZone != removeZone { overRemoveZone = removeZone }
    }

    /// Ends the drag. `landed` says the moved canvas went into the layout, which shows it next.
    func end(landed: Bool = false) {
        held = nil
        camera.move { $0.edgeVelocity = .zero }
        if !landed { settled() }
        if wire != nil { wire = nil }
        if wireTarget != nil { wireTarget = nil }
        if block != nil { block = nil }
        if box != nil { box = nil }
        hover(ghost: nil, removeZone: false)
    }

    /// The layout shows what was moved.
    func settled() {
        if held == nil, canvas != nil { canvas = nil }
    }

    var isDragging: Bool { held != nil }

    /// Escape: puts back what was being dragged.
    func drop() {
        guard held != nil else { return }
        end()
        dropped = true
    }

    /// The gesture is over, whether it ended or the system took it away.
    func released() {
        if held != nil { end() }
        dropped = false
    }

    private func follow() {
        guard let held else { return }
        held.update(held.world, world(at: pointer))
    }

    private func world(at point: CGPoint) -> CGPoint {
        let world = camera.viewport.worldPoint(for: point)
        return CGPoint(x: world.x, y: world.y)
    }
}

/// What a drag on the canvas does: `changed` gets where it began and where it is, in the world.
struct CanvasDragHandler {
    let changed: (_ start: CGPoint, _ now: CGPoint) -> Void
    let ended: () -> Void
}

extension View {
    /// Drags this view on the canvas. The drag begins `minimum` points from the press on screen.
    func canvasDrag(minimum: CGFloat, _ handler: CanvasDragHandler, including mask: GestureMask = .all) -> some View {
        modifier(CanvasDragModifier(minimum: minimum, handler: handler, mask: mask))
    }

    /// Puts this view at its spot on the canvas, following whatever is being moved.
    func placed(in scene: StudioScene, _ spot: @escaping (StudioScene) -> CGPoint) -> some View {
        modifier(CanvasPlacement(scene: scene, spot: spot))
    }
}

private struct CanvasDragModifier: ViewModifier {
    let minimum: CGFloat
    let handler: CanvasDragHandler
    let mask: GestureMask
    @GestureState private var held = false
    @Environment(StudioDrags.self) private var drags: StudioDrags?

    func body(content: Content) -> some View {
        content
            .gesture(
                DragGesture(minimumDistance: minimum, coordinateSpace: .named(StudioSpace.canvas))
                    .updating($held) { _, held, _ in held = true }
                    .onChanged { value in
                        drags?.drag(from: value.startLocation, to: value.location, update: handler.changed)
                    }
                    .onEnded { _ in handler.ended() },
                including: mask
            )
            .onChange(of: held) { if !held { drags?.released() } }
    }
}

private struct CanvasPlacement: ViewModifier {
    let scene: StudioScene
    let spot: (StudioScene) -> CGPoint
    @Environment(StudioDrags.self) private var drags: StudioDrags?

    func body(content: Content) -> some View {
        let point = spot(scene.moving(drags?.canvas))
        content.offset(x: point.x, y: point.y)
    }
}
