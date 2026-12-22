import CoreGraphics
import HubbarCore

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
        self.zoom = zoom
    }

    /// Looks where a saved camera looked, within the zoom limits.
    public init(camera: CanvasCamera) {
        self.init(pan: CGSize(width: camera.x, height: camera.y), zoom: Self.clampZoom(CGFloat(camera.zoom)))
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

    /// Pans the viewport by a screen-space delta.
    public func translated(by screenDelta: CGSize) -> CanvasViewport {
        CanvasViewport(
            pan: CGSize(width: pan.width + screenDelta.width, height: pan.height + screenDelta.height),
            zoom: zoom
        )
    }

    /// Zooms to `next`, within the limits, while keeping the world point under `anchor` fixed on
    /// screen.
    public func zoomed(to next: CGFloat, around anchor: CGPoint) -> CanvasViewport {
        zoomed(past: Self.clampZoom(next), around: anchor)
    }

    /// The same without the limits, for a pinch that pulls past them.
    func zoomed(past next: CGFloat, around anchor: CGPoint) -> CanvasViewport {
        let ratio = next / zoom
        return CanvasViewport(
            pan: CGSize(width: anchor.x - (anchor.x - pan.width) * ratio, height: anchor.y - (anchor.y - pan.height) * ratio),
            zoom: next
        )
    }

    /// This viewport moved so the middle of `frame` sits in the middle of a canvas of `size`.
    func centered(on frame: CGRect, in size: CGSize) -> CanvasViewport {
        CanvasViewport(pan: CGSize(width: size.width / 2 - frame.midX * zoom, height: size.height / 2 - frame.midY * zoom), zoom: zoom)
    }

    /// Computes a viewport that frames `bounds` comfortably centered inside `viewportSize`, zoomed
    /// in no further than `closest`.
    public static func fit(bounds: CGRect, in viewportSize: CGSize, padding: CGFloat = 56, closest: CGFloat = 0.85) -> CanvasViewport {
        guard bounds.width > 1, bounds.height > 1, viewportSize.width > padding * 2, viewportSize.height > padding * 2 else {
            return CanvasViewport()
        }
        let scaleX = (viewportSize.width - padding * 2) / bounds.width
        let scaleY = (viewportSize.height - padding * 2) / bounds.height
        let fittedZoom = clampZoom(min(scaleX, scaleY, closest))
        let panX = (viewportSize.width - bounds.width * fittedZoom) / 2 - bounds.minX * fittedZoom
        let panY = (viewportSize.height - bounds.height * fittedZoom) / 2 - bounds.minY * fittedZoom
        return CanvasViewport(pan: CGSize(width: panX, height: panY), zoom: fittedZoom)
    }
}
