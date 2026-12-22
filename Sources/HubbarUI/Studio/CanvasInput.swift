import AppKit

/// Something a hand did over the canvas, in points from the canvas's top left.
enum CanvasInputEvent {
    /// Where in its gesture an event falls. A mouse wheel's clicks belong to no gesture.
    enum Stage { case loose, began, moved, ended, momentum }
    enum Button { case left, middle }

    case scroll(CGSize, precise: Bool, zooms: Bool, stage: Stage, at: CGPoint, time: TimeInterval)
    case pinch(CGFloat, stage: Stage, at: CGPoint)
    /// A two finger double tap.
    case smartZoom(at: CGPoint)
    case press(Button, at: CGPoint)
    case drag(to: CGPoint, time: TimeInterval)
    case release(Button, time: TimeInterval)
    case space(down: Bool, at: CGPoint)
}

/// The one path from the hand to the camera: trackpad, wheel, pinch, dragged pans and the space
/// bar all come through here and move a `CanvasMotion`. It holds no view and reads no clock.
struct CanvasInput {
    enum Answer: Equatable {
        /// The event goes on to whatever lies under the pointer.
        case pass
        /// The canvas took it.
        case take
        /// The canvas took it, and wants the box at this point brought close, or everything shown.
        case smartZoom(CGPoint)
    }

    private enum ScrollOwner { case canvas, zoom, area, elsewhere }

    private var owner: ScrollOwner?
    private var lastLoose = -TimeInterval.infinity
    /// Whether the space bar is held, so the left button pans over anything.
    private(set) var spaceHeld = false
    /// The button that is panning, if one is, and where the pointer last was.
    private(set) var panning: CanvasInputEvent.Button?
    /// Whether the views under the pointer see the pan's events too, since one of them started it.
    private var shared = false
    private var last = CGPoint.zero

    /// Wheel clicks closer together than this are one turn of the wheel, and stay with who had them.
    private static let turnGap: TimeInterval = 0.25
    /// How far one click of a wheel pans.
    private static let click: CGFloat = 12

    /// `area` tells whether a scroll area under the pointer still has room to move by a delta. It
    /// is asked once per gesture.
    mutating func handle(_ event: CanvasInputEvent, in size: CGSize, motion: inout CanvasMotion, area: (CGSize) -> Bool = { _ in false }) -> Answer {
        let bounds = CGRect(origin: .zero, size: size)
        switch event {
        case let .scroll(delta, precise, zooms, stage, point, time):
            return scroll(delta, precise: precise, zooms: zooms, stage: stage, at: point, time: time, over: bounds.contains(point), motion: &motion, area: area)

        case let .pinch(amount, stage, point):
            guard bounds.contains(point) || stage != .began else { return .pass }
            if stage == .ended { motion.endPinch(around: point) } else { motion.pinch(by: max(0.1, 1 + amount), around: point) }
            return .take

        case let .smartZoom(point):
            return bounds.contains(point) ? .smartZoom(point) : .pass

        case let .press(button, point):
            guard bounds.contains(point) else { return .pass }
            last = point
            motion.stop()
            guard button == .middle || spaceHeld else { return .pass }
            panning = button
            shared = false
            return .take

        case let .drag(point, time):
            guard panning != nil else { return .pass }
            motion.drag(by: CGSize(width: point.x - last.x, height: point.y - last.y), at: time)
            last = point
            return shared ? .pass : .take

        case let .release(button, time):
            guard panning == button else { return .pass }
            panning = nil
            motion.release(at: time)
            return shared ? .pass : .take

        case let .space(down, point):
            // Elsewhere the space bar presses the button that has the keyboard.
            guard spaceHeld || (down && bounds.contains(point)) else { return .pass }
            spaceHeld = down
            return .take
        }
    }

    /// The pressed left button turned out to drag the bare canvas: it pans from where it went down.
    /// The view that noticed goes on seeing the drag, so its gesture ends when the button does.
    mutating func panFromPress() {
        guard panning == nil else { return }
        panning = .left
        shared = true
    }

    /// Forgets every button and key held, when the window goes or loses the keyboard.
    mutating func letGo() {
        panning = nil
        spaceHeld = false
    }

    private mutating func scroll(
        _ delta: CGSize, precise: Bool, zooms: Bool, stage: CanvasInputEvent.Stage, at point: CGPoint, time: TimeInterval,
        over: Bool, motion: inout CanvasMotion, area: (CGSize) -> Bool
    ) -> Answer {
        // A gesture keeps the owner it began with through its momentum, so a pan that slides an
        // editor under the pointer goes on panning, and a list that reaches its end never hands a
        // swipe on halfway. The next swipe asks again, so at that end it pans the canvas.
        if stage == .began || (stage == .loose && time - lastLoose > Self.turnGap) { owner = nil }
        if stage == .loose { lastLoose = time }
        let current = owner ?? (!over ? .elsewhere : zooms ? .zoom : area(delta) ? .area : .canvas)
        owner = current

        switch current {
        case .elsewhere, .area:
            return .pass
        case .canvas:
            let points = precise ? delta : CGSize(width: delta.width * Self.click, height: delta.height * Self.click)
            guard points != .zero else { return .take }
            if precise { motion.pan(by: points) } else { motion.wheel(by: points) }
        case .zoom:
            // Zooming ends with the fingers: a coasting zoom overshoots what was aimed at.
            guard stage != .momentum else { return .take }
            if stage == .ended {
                motion.endPinch(around: point)
            } else if delta.height != 0 {
                let factor = exp(min(max(delta.height * (precise ? 0.005 : 0.08), -0.35), 0.35))
                if precise, stage != .loose { motion.pinch(by: factor, around: point) } else { motion.zoomWheel(by: factor, around: point) }
            }
        }
        return .take
    }
}

extension CanvasInputEvent {
    /// Reads an AppKit event whose pointer is at `point`; nil for one the canvas has no use for.
    init?(_ event: NSEvent, at point: CGPoint) {
        switch event.type {
        // Fingers resting on the trackpad ask for nothing yet.
        case .scrollWheel where event.phase == .mayBegin: return nil
        case .scrollWheel:
            let flags = event.modifierFlags
            self = .scroll(
                CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY),
                precise: event.hasPreciseScrollingDeltas,
                zooms: flags.contains(.command) || flags.contains(.control),
                stage: Stage(event.phase, momentum: event.momentumPhase),
                at: point,
                time: event.timestamp
            )
        case .magnify: self = .pinch(event.magnification, stage: Stage(event.phase, momentum: []), at: point)
        case .smartMagnify: self = .smartZoom(at: point)
        case .leftMouseDown: self = .press(.left, at: point)
        case .otherMouseDown where event.buttonNumber == 2: self = .press(.middle, at: point)
        case .leftMouseDragged, .otherMouseDragged: self = .drag(to: point, time: event.timestamp)
        case .leftMouseUp: self = .release(.left, time: event.timestamp)
        case .otherMouseUp where event.buttonNumber == 2: self = .release(.middle, time: event.timestamp)
        case .keyDown where event.keyCode == 49 && event.modifierFlags.intersection([.command, .control, .option]).isEmpty: self = .space(down: true, at: point)
        case .keyUp where event.keyCode == 49: self = .space(down: false, at: point)
        default: return nil
        }
    }
}

private extension CanvasInputEvent.Stage {
    init(_ phase: NSEvent.Phase, momentum: NSEvent.Phase) {
        if !momentum.isEmpty { self = .momentum }
        else if phase.isEmpty { self = .loose }
        else if phase.contains(.began) { self = .began }
        else if phase.contains(.ended) || phase.contains(.cancelled) { self = .ended }
        else { self = .moved }
    }
}
