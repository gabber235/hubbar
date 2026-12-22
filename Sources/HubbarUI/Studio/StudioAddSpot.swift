import AppKit
import HubbarCore
import SwiftUI

/// Where the Add menu is open: over the toolbar (the Add button or its shortcut), or at the spot a
/// right click on empty canvas chose.
public enum StudioAddMenuPlace: Equatable, Sendable {
    case toolbar
    case spot(StudioAddSpot)
}

/// Where the Block panel is open: over the toolbar (Block in the Add menu), or under a column's
/// plus line, for that spot in the column. `anchor` is the plus line, in the studio's own space.
public enum StudioBlockPalettePlace: Equatable, Sendable {
    case toolbar
    case plusLine(StudioBlockDrag.DropTarget, anchor: CGPoint)

    /// The spot in a column the panel adds to, when a plus line opened it.
    var insertAt: StudioBlockDrag.DropTarget? {
        if case let .plusLine(spot, _) = self { spot } else { nil }
    }
}

/// Where a panel opened at a point goes: its top left at the point, moved in just enough to stay
/// whole inside its container, `margin` points from each edge.
enum StayInside {
    static func origin(of panel: CGSize, at point: CGPoint, in container: CGSize, margin: CGFloat) -> CGPoint {
        CGPoint(
            x: max(margin, min(point.x, container.width - panel.width - margin)),
            y: max(margin, min(point.y, container.height - panel.height - margin))
        )
    }
}

/// Where a right click on empty canvas opened the Add menu: the clicked point in the canvas view,
/// where the menu opens, and the same point in the world, where what is added goes.
public struct StudioAddSpot: Equatable, Sendable {
    /// The click, in points from the canvas view's top left.
    public let screen: CGPoint
    /// The click on the canvas itself, through the camera at the moment of the click.
    public let world: CanvasPoint

    public init(click: CGPoint, viewport: CanvasViewport) {
        screen = click
        world = viewport.worldPoint(for: click)
    }

    /// About how much room the Add menu takes, so a menu opened at the pointer stays on screen.
    public static let menuSize = CGSize(width: 360, height: 500)

    /// The menu's top left: at the pointer, moved in just enough to stay whole inside the canvas.
    public func menuOrigin(in canvas: CGSize, menu: CGSize = menuSize, margin: CGFloat = 12) -> CGPoint {
        StayInside.origin(of: menu, at: screen, in: canvas, margin: margin)
    }

    /// Whether a mouse press asks for the canvas's menu: a right click, or a click with Control.
    static func opensMenu(_ type: NSEvent.EventType, flags: NSEvent.ModifierFlags) -> Bool {
        switch type {
        case .rightMouseDown: true
        case .leftMouseDown: flags.intersection(.deviceIndependentFlagsMask).contains(.control)
        default: false
        }
    }
}

/// Lies over the empty canvas and takes only the presses that open the Add menu, so plain clicks
/// and drags still reach the canvas under it. Cards, areas and notes sit above it, so a right
/// click on one of them never gets here.
struct CanvasMenuClick: NSViewRepresentable {
    var open: (CGPoint) -> Void

    func makeNSView(context: Context) -> ClickView {
        let view = ClickView()
        view.open = open
        return view
    }

    func updateNSView(_ nsView: ClickView, context: Context) {
        nsView.open = open
    }

    final class ClickView: NSView {
        var open: ((CGPoint) -> Void)?

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            // NSApp is nil until an app exists, as in a test run.
            guard let event = NSApp?.currentEvent, StudioAddSpot.opensMenu(event.type, flags: event.modifierFlags) else { return nil }
            return super.hitTest(point)
        }

        override func rightMouseDown(with event: NSEvent) {
            open?(convert(event.locationInWindow, from: nil))
        }

        override func mouseDown(with event: NSEvent) {
            open?(convert(event.locationInWindow, from: nil))
        }
    }
}
