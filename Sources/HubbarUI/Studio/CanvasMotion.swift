import CoreGraphics
import Foundation

/// How the canvas moves: where it looks now and what carries it on from there. Plain values and a
/// clock handed in from outside, so every feel rule is a unit test.
struct CanvasMotion: Equatable, Sendable {
    private enum Drive: Equatable {
        case rest
        /// A pinch in progress: the zoom the fingers ask for, which may lie past the limits.
        case pinch(asked: CGFloat)
        /// Wheel clicks still to be played out, in screen points.
        case wheel(left: CGSize)
        /// Zoom clicks still to be played out, as the logarithm of the factor left.
        case zoomWheel(left: CGFloat, anchor: CGPoint)
        /// Coasting after a dragged pan, in points per second.
        case glide(velocity: CGSize)
        /// On its way to a place.
        case fly(from: CanvasViewport, to: CanvasViewport, elapsed: TimeInterval)
    }

    private(set) var viewport = CanvasViewport()
    /// Reduce Motion: every move lands at once and nothing coasts or bounces.
    var calm = false
    /// How fast a drag held at the edge pans the canvas, in points per second.
    var edgeVelocity = CGSize.zero
    private var drive = Drive.rest
    private var trail: [(delta: CGSize, at: TimeInterval)] = []

    static func == (lhs: CanvasMotion, rhs: CanvasMotion) -> Bool {
        lhs.viewport == rhs.viewport && lhs.calm == rhs.calm && lhs.edgeVelocity == rhs.edgeVelocity && lhs.drive == rhs.drive
    }

    /// Whether time alone still moves the canvas.
    var isMoving: Bool {
        if edgeVelocity != .zero { return true }
        return switch drive {
        case .rest, .pinch: false
        case .wheel, .zoomWheel, .glide, .fly: true
        }
    }

    /// Where the canvas will look once a flight lands; where it looks now otherwise.
    var destination: CanvasViewport {
        if case let .fly(_, to, _) = drive { to } else { viewport }
    }

    /// Looks somewhere else at once.
    mutating func jump(to target: CanvasViewport) {
        stop()
        viewport = target
    }

    // MARK: What input asks for

    /// Moves with the fingers, point for point.
    mutating func pan(by delta: CGSize) {
        stop()
        viewport = viewport.translated(by: delta)
    }

    /// Clicks of a mouse wheel: each adds to what is left to travel, and the canvas eases after it.
    mutating func wheel(by delta: CGSize) {
        guard !calm else { return pan(by: delta) }
        var total = delta
        if case let .wheel(left) = drive {
            total.width += left.width
            total.height += left.height
        }
        drive = .wheel(left: total)
    }

    mutating func zoomWheel(by factor: CGFloat, around anchor: CGPoint) {
        guard !calm else {
            viewport = viewport.zoomed(to: viewport.zoom * factor, around: anchor)
            return
        }
        var total = log(factor)
        if case let .zoomWheel(left, _) = drive { total += left }
        drive = .zoomWheel(left: total, anchor: anchor)
    }

    /// Zooms with the fingers. Past a limit the canvas follows less and less, until `endPinch`
    /// brings it back.
    mutating func pinch(by factor: CGFloat, around anchor: CGPoint) {
        var asked = viewport.zoom
        if case let .pinch(before) = drive { asked = before }
        asked *= factor
        if calm { asked = CanvasViewport.clampZoom(asked) }
        drive = .pinch(asked: asked)
        viewport = viewport.zoomed(past: Self.softened(asked), around: anchor)
    }

    mutating func endPinch(around anchor: CGPoint) {
        guard case .pinch = drive else { return }
        drive = .rest
        let within = viewport.zoomed(to: viewport.zoom, around: anchor)
        if within != viewport { fly(to: within) }
    }

    /// Moves with a dragging pointer, remembering how fast it goes for `release`.
    mutating func drag(by delta: CGSize, at time: TimeInterval) {
        pan(by: delta)
        trail.append((delta, time))
        trail.removeAll { time - $0.at > Self.trailLength }
    }

    /// Lets go of a dragged pan: it coasts on at the speed it had, unless the pointer had stopped.
    mutating func release(at time: TimeInterval) {
        let recent = trail.filter { time - $0.at <= Self.trailLength }
        trail = []
        guard !calm, let first = recent.first, recent.count > 1 else { return }
        // The first sample's move happened before its own moment, so it only starts the clock.
        let seconds = max(time - first.at, 1.0 / 120)
        let velocity = recent.dropFirst().reduce(into: CGSize.zero) { sum, sample in
            sum.width += sample.delta.width / seconds
            sum.height += sample.delta.height / seconds
        }
        if hypot(velocity.width, velocity.height) > Self.slowestGlide { drive = .glide(velocity: velocity) }
    }

    mutating func fly(to target: CanvasViewport) {
        if calm {
            drive = .rest
            viewport = target
        } else {
            drive = .fly(from: viewport, to: target, elapsed: 0)
        }
    }

    /// Stops where it is, within the zoom limits: a hand on the canvas always holds it.
    mutating func stop() {
        drive = .rest
        viewport.zoom = CanvasViewport.clampZoom(viewport.zoom)
    }

    /// Lands everything under way at once, for a canvas nobody watches.
    mutating func finish() {
        edgeVelocity = .zero
        while isMoving { step(1) }
    }

    // MARK: Time

    mutating func step(_ seconds: TimeInterval) {
        if edgeVelocity != .zero {
            viewport = viewport.translated(by: CGSize(width: edgeVelocity.width * seconds, height: edgeVelocity.height * seconds))
        }
        switch drive {
        case .rest, .pinch:
            break
        case let .wheel(left):
            let share = hypot(left.width, left.height) < 0.5 ? 1 : 1 - exp(-seconds / Self.wheelTime)
            viewport = viewport.translated(by: CGSize(width: left.width * share, height: left.height * share))
            drive = share == 1 ? .rest : .wheel(left: CGSize(width: left.width * (1 - share), height: left.height * (1 - share)))
        case let .zoomWheel(left, anchor):
            let share = abs(left) < 0.001 ? 1 : 1 - exp(-seconds / Self.wheelTime)
            viewport = viewport.zoomed(to: viewport.zoom * exp(left * share), around: anchor)
            drive = share == 1 ? .rest : .zoomWheel(left: left * (1 - share), anchor: anchor)
        case let .glide(velocity):
            let kept = exp(-seconds / Self.glideTime)
            let reach = Self.glideTime * (1 - kept)
            viewport = viewport.translated(by: CGSize(width: velocity.width * reach, height: velocity.height * reach))
            let slower = CGSize(width: velocity.width * kept, height: velocity.height * kept)
            drive = hypot(slower.width, slower.height) < 10 ? .rest : .glide(velocity: slower)
        case let .fly(from, to, elapsed):
            let now = elapsed + seconds
            if now >= Self.flightTime {
                viewport = to
                drive = .rest
            } else {
                viewport = Self.between(from, to, share: Self.settled(now))
                drive = .fly(from: from, to: to, elapsed: now)
            }
        }
    }

    // MARK: Feel

    private static let trailLength: TimeInterval = 0.08
    private static let slowestGlide: CGFloat = 80
    private static let glideTime: TimeInterval = 0.325
    private static let wheelTime: TimeInterval = 0.05
    private static let flightTime: TimeInterval = 0.5
    /// How far past a limit a pinch can pull, as a logarithm of zoom.
    private static let give: CGFloat = 0.25

    /// A spring without bounce: quick off the mark, soft into place, exactly there at `flightTime`.
    private static func settled(_ time: TimeInterval) -> CGFloat {
        func spring(_ time: TimeInterval) -> Double { 1 - (1 + 16 * time) * exp(-16 * time) }
        return CGFloat(spring(time) / spring(flightTime))
    }

    /// A place between two others. Zoom moves by ratio, so it looks even, and the pan follows the
    /// zoom, so the one point both ends agree on never moves.
    private static func between(_ from: CanvasViewport, _ to: CanvasViewport, share: CGFloat) -> CanvasViewport {
        let zoom = from.zoom * pow(to.zoom / from.zoom, share)
        let along = abs(to.zoom / from.zoom - 1) < 0.001 ? share : (zoom - from.zoom) / (to.zoom - from.zoom)
        return CanvasViewport(
            pan: CGSize(
                width: from.pan.width + (to.pan.width - from.pan.width) * along,
                height: from.pan.height + (to.pan.height - from.pan.height) * along
            ),
            zoom: zoom
        )
    }

    /// The zoom shown for one asked for: the same inside the limits, giving way less and less past.
    private static func softened(_ asked: CGFloat) -> CGFloat {
        let within = CanvasViewport.clampZoom(asked)
        let past = log(asked / within)
        return within * exp((past < 0 ? -1 : 1) * give * (1 - exp(-abs(past) / give)))
    }

    /// How fast the canvas pans while something is dragged at `point`, near an edge of a canvas of
    /// `size`: faster the closer to the edge, and only toward an edge the drag moved to. A drag
    /// that starts beside an edge does not set it off until it goes further out.
    static func edgeVelocity(at point: CGPoint, from start: CGPoint, in size: CGSize) -> CGSize {
        func speed(_ value: CGFloat, _ began: CGFloat, _ length: CGFloat) -> CGFloat {
            let zone: CGFloat = 36, fastest: CGFloat = 900
            if value < zone, value < began - 4 { return fastest * min(1, (zone - value) / zone) }
            if value > length - zone, value > began + 4 { return -fastest * min(1, (value - length + zone) / zone) }
            return 0
        }
        return CGSize(width: speed(point.x, start.x, size.width), height: speed(point.y, start.y, size.height))
    }
}
