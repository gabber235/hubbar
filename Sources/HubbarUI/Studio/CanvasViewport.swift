import AppKit
import HubbarCore
import SwiftUI

/// Pure pan and zoom transform for the infinite canvas studio.
///
/// The canvas layer renders world coordinates `(wx, wy)` at screen position
/// `(wx * zoom + pan.width, wy * zoom + pan.height)` inside the viewport.
public struct CanvasViewport: Equatable, Sendable {
    public static let minZoom: CGFloat = 0.25
    public static let maxZoom: CGFloat = 2.0
    public static let defaultZoom: CGFloat = 0.68

    public var pan: CGSize
    public var zoom: CGFloat

    public init(pan: CGSize = .zero, zoom: CGFloat = CanvasViewport.defaultZoom) {
        self.pan = pan
        self.zoom = Self.clampZoom(zoom)
    }

    /// Looks where a saved camera looked.
    public init(camera: CanvasCamera) {
        self.init(pan: CGSize(width: camera.x, height: camera.y), zoom: CGFloat(camera.zoom))
    }

    /// Where this viewport looks, to save as a view.
    public var camera: CanvasCamera {
        CanvasCamera(x: Double(pan.width), y: Double(pan.height), zoom: Double(zoom))
    }

    public static func clampZoom(_ value: CGFloat) -> CGFloat {
        min(maxZoom, max(minZoom, value))
    }

    /// Maps a world coordinate to viewport (screen) points.
    public func screenPoint(for world: CanvasPoint) -> CGPoint {
        CGPoint(
            x: CGFloat(world.x) * zoom + pan.width,
            y: CGFloat(world.y) * zoom + pan.height
        )
    }

    /// Maps a viewport (screen) point to world coordinates.
    public func worldPoint(for screen: CGPoint) -> CanvasPoint {
        CanvasPoint(
            x: Double((screen.x - pan.width) / zoom),
            y: Double((screen.y - pan.height) / zoom)
        )
    }

    /// Converts a drag delta measured in viewport points into the matching world-space delta so
    /// dragged nodes track the cursor 1:1 at every zoom level.
    public func worldDelta(forScreenDelta delta: CGSize) -> CanvasPoint {
        CanvasPoint(
            x: Double(delta.width / zoom),
            y: Double(delta.height / zoom)
        )
    }

    /// Pans the viewport by a screen-space delta.
    public func translated(by screenDelta: CGSize) -> CanvasViewport {
        CanvasViewport(
            pan: CGSize(width: pan.width + screenDelta.width, height: pan.height + screenDelta.height),
            zoom: zoom
        )
    }

    /// Zooms to `proposedZoom` while keeping the world point under `anchor` fixed on screen.
    public func zoomed(to proposedZoom: CGFloat, around anchor: CGPoint) -> CanvasViewport {
        let nextZoom = Self.clampZoom(proposedZoom)
        guard abs(nextZoom - zoom) > 1e-6 else { return self }
        let ratio = nextZoom / zoom
        let nextPan = CGSize(
            width: anchor.x - (anchor.x - pan.width) * ratio,
            height: anchor.y - (anchor.y - pan.height) * ratio
        )
        return CanvasViewport(pan: nextPan, zoom: nextZoom)
    }

    /// Multiplies zoom by `factor` while keeping `anchor` fixed on screen.
    public func zoomed(by factor: CGFloat, around anchor: CGPoint) -> CanvasViewport {
        zoomed(to: zoom * factor, around: anchor)
    }

    /// Converts a scroll wheel Y delta (with Ctrl or Cmd held) into a smooth multiplicative zoom factor.
    public static func scrollZoomFactor(deltaY: CGFloat, precise: Bool) -> CGFloat {
        let sensitivity: CGFloat = precise ? 0.005 : 0.08
        let clampedDelta = min(max(deltaY * sensitivity, -0.35), 0.35)
        return exp(clampedDelta)
    }

    /// Computes a viewport that frames `bounds` comfortably centered inside `viewportSize`.
    public static func fit(bounds: CGRect, in viewportSize: CGSize, padding: CGFloat = 56) -> CanvasViewport {
        guard bounds.width > 1, bounds.height > 1, viewportSize.width > padding * 2, viewportSize.height > padding * 2 else {
            return CanvasViewport()
        }
        let scaleX = (viewportSize.width - padding * 2) / bounds.width
        let scaleY = (viewportSize.height - padding * 2) / bounds.height
        let fittedZoom = clampZoom(min(scaleX, scaleY, 0.85))
        let panX = (viewportSize.width - bounds.width * fittedZoom) / 2 - bounds.minX * fittedZoom
        let panY = (viewportSize.height - bounds.height * fittedZoom) / 2 - bounds.minY * fittedZoom
        return CanvasViewport(pan: CGSize(width: panX, height: panY), zoom: fittedZoom)
    }
}

/// Pure input state machine for canvas middle-mouse panning and modifier+scroll zooming,
/// separated from `NSEvent` so every interaction rule is directly unit-testable.
public struct CanvasInputRouter: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case passthrough
        case consume
        case pan(CGSize)
        case zoom(factor: CGFloat, anchor: CGPoint)
    }

    public private(set) var isMiddleDragging = false
    private var lastMiddlePoint: CGPoint = .zero

    public init() {}

    public mutating func handleMiddleMouseDown(buttonNumber: Int, at point: CGPoint, in bounds: CGRect) -> Action {
        guard buttonNumber == 2, bounds.contains(point) else { return .passthrough }
        isMiddleDragging = true
        lastMiddlePoint = point
        return .consume
    }

    public mutating func handleMiddleMouseDragged(to point: CGPoint) -> Action {
        guard isMiddleDragging else { return .passthrough }
        let delta = CGSize(width: point.x - lastMiddlePoint.x, height: point.y - lastMiddlePoint.y)
        lastMiddlePoint = point
        return .pan(delta)
    }

    public mutating func handleMiddleMouseUp() -> Action {
        guard isMiddleDragging else { return .passthrough }
        isMiddleDragging = false
        return .consume
    }

    public mutating func cancel() {
        isMiddleDragging = false
    }

    public func handleScroll(
        deltaX: CGFloat,
        deltaY: CGFloat,
        precise: Bool,
        zoomModifierHeld: Bool,
        at point: CGPoint,
        in bounds: CGRect
    ) -> Action {
        guard bounds.contains(point) else { return .passthrough }
        if zoomModifierHeld {
            guard abs(deltaY) > 1e-6 else { return .consume }
            let factor = CanvasViewport.scrollZoomFactor(deltaY: deltaY, precise: precise)
            return .zoom(factor: factor, anchor: point)
        }
        let scale: CGFloat = precise ? 1.0 : 12.0
        let delta = CGSize(width: deltaX * scale, height: deltaY * scale)
        if abs(delta.width) > 1e-6 || abs(delta.height) > 1e-6 {
            return .pan(delta)
        }
        return .consume
    }
}

/// Captures macOS middle-mouse drag (always pans the canvas, even over cards or controls) and
/// scroll wheel events (Ctrl/Cmd+scroll zooms at the pointer; plain scroll pans, unless it lands on
/// a scroll area whose content overflows, which then scrolls alone) scoped to the canvas viewport
/// bounds.
struct CanvasEventMonitor: NSViewRepresentable {
    var onPan: (CGSize) -> Void
    var onZoom: (CGFloat, CGPoint) -> Void

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.onPan = onPan
        view.onZoom = onZoom
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.onPan = onPan
        nsView.onZoom = onZoom
    }

    static func dismantleNSView(_ nsView: MonitorView, coordinator: ()) {
        nsView.teardown()
    }

    final class MonitorView: NSView {
        var onPan: ((CGSize) -> Void)?
        var onZoom: ((CGFloat, CGPoint) -> Void)?

        private var monitor: Any?
        private var router = CanvasInputRouter()
        private var cursorPushed = false
        /// Whether the scroll gesture under way belongs to a scroll area rather than the canvas.
        private var scrollBelongsToArea = false

        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                installIfNeeded()
            } else {
                teardown()
            }
        }

        isolated deinit {
            teardown()
        }

        private func installIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.otherMouseDown, .otherMouseDragged, .otherMouseUp, .scrollWheel]
            ) { [weak self] event in
                self?.handle(event) ?? event
            }
        }

        func teardown() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            router.cancel()
            if cursorPushed {
                NSCursor.pop()
                cursorPushed = false
            }
        }

        func handle(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window else { return event }
            let point = convert(event.locationInWindow, from: nil)
            let action: CanvasInputRouter.Action

            switch event.type {
            case .otherMouseDown:
                action = router.handleMiddleMouseDown(buttonNumber: event.buttonNumber, at: point, in: bounds)
                if router.isMiddleDragging, !cursorPushed {
                    NSCursor.closedHand.push()
                    cursorPushed = true
                }
            case .otherMouseDragged:
                action = router.handleMiddleMouseDragged(to: point)
            case .otherMouseUp:
                action = router.handleMiddleMouseUp()
                if !router.isMiddleDragging, cursorPushed {
                    NSCursor.pop()
                    cursorPushed = false
                }
            case .scrollWheel:
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                let zoomModifierHeld = flags.contains(.control) || flags.contains(.command)
                // A plain scroll over a scroll area on the canvas (an open editor, a list) belongs to
                // that area alone; panning too would move the page under it. A trackpad swipe keeps
                // the owner it began with through its momentum, so a pan that slides an editor under
                // the pointer goes on panning; a mouse wheel's clicks carry no phase and each decide.
                if event.phase == .began || (event.phase.isEmpty && event.momentumPhase.isEmpty) {
                    scrollBelongsToArea = !zoomModifierHeld && bounds.contains(point) && scrollAreaCanScroll(at: event.locationInWindow, in: window)
                }
                if scrollBelongsToArea {
                    return event
                }
                action = router.handleScroll(
                    deltaX: event.scrollingDeltaX,
                    deltaY: event.scrollingDeltaY,
                    precise: event.hasPreciseScrollingDeltas,
                    zoomModifierHeld: zoomModifierHeld,
                    at: point,
                    in: bounds
                )
            default:
                action = .passthrough
            }

            switch action {
            case .passthrough: return event
            case .consume: return nil
            case let .pan(delta):
                onPan?(delta)
                return nil
            case let .zoom(factor, anchor):
                onZoom?(factor, anchor)
                return nil
            }
        }

        /// Whether `location` lies over a scroll area whose content is taller or wider than the area,
        /// so the scroll would move something there. SwiftUI answers AppKit's hit test with its
        /// hosting view, so this looks for the scroll areas themselves, which are real scroll views
        /// (a SwiftUI ScrollView is one on macOS; the studio scroll film fails if that changes).
        private func scrollAreaCanScroll(at location: CGPoint, in window: NSWindow) -> Bool {
            func search(_ view: NSView) -> Bool {
                if view.isHidden { return false }
                if let scrollView = view as? NSScrollView,
                   let document = scrollView.documentView,
                   scrollView.convert(scrollView.bounds, to: nil).contains(location) {
                    let visible = scrollView.contentView.bounds.size
                    if document.frame.height > visible.height + 1 || document.frame.width > visible.width + 1 {
                        return true
                    }
                }
                return view.subviews.contains(where: search)
            }
            return window.contentView.map(search) ?? false
        }
    }
}
