import AppKit
@testable import HubbarCore
@testable import HubbarUI
import Testing

@MainActor
struct CanvasScrollTests {
    /// A scroll over a scroll area on the canvas whose content overflows belongs to that area: the
    /// canvas must not pan under it. Over an area whose content fits, or over bare canvas, it pans.
    @Test func canvasScrollOverOverflowingScrollAreaLeavesCanvasStill() throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        let root = NSView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        window.contentView = root
        let monitor = CanvasEventMonitor.MonitorView(frame: root.bounds)
        var pans: [CGSize] = []
        monitor.onPan = { pans.append($0) }
        root.addSubview(monitor)
        func scrollArea(x: CGFloat, contentHeight: CGFloat) -> NSScrollView {
            let area = NSScrollView(frame: CGRect(x: x, y: 100, width: 200, height: 300))
            area.documentView = NSView(frame: CGRect(x: 0, y: 0, width: 200, height: contentHeight))
            root.addSubview(area)
            return area
        }
        let editor = scrollArea(x: 500, contentHeight: 900) // an open editor taller than its frame
        _ = scrollArea(x: 100, contentHeight: 120) // a list that fits
        defer { monitor.teardown() }

        func scrollEvent(at point: CGPoint, flags: NSEvent.ModifierFlags, phase: NSEvent.Phase) throws -> NSEvent {
            let event = try #require(NSEvent.mouseEvent(
                with: .mouseMoved, location: point, modifierFlags: flags, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
            )?.cgEvent)
            event.type = .scrollWheel
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: -12)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            return try #require(NSEvent(cgEvent: event))
        }
        func scroll(at point: CGPoint, flags: NSEvent.ModifierFlags = [], phase: NSEvent.Phase = []) throws -> NSEvent? {
            // Through the event system a window point can come back shifted (168 points lower on
            // CI's runner, off the editor), so aim again by the shift and check it landed.
            let aim = try scrollEvent(at: point, flags: flags, phase: phase).locationInWindow
            let scroll = try scrollEvent(at: CGPoint(x: 2 * point.x - aim.x, y: 2 * point.y - aim.y), flags: flags, phase: phase)
            last = "pointer at \(scroll.locationInWindow), phase \(scroll.phase.rawValue), momentum \(scroll.momentumPhase.rawValue)"
            #expect(scroll.locationInWindow == point, "\(last)")
            return monitor.handle(scroll)
        }
        var last = ""
        func scene() -> String {
            "\(last); editor at \(editor.convert(editor.bounds, to: nil)), content \(editor.documentView?.frame ?? .zero), shown \(editor.contentView.bounds)"
        }

        #expect(try scroll(at: CGPoint(x: 600, y: 250)) != nil, "\(scene())")
        #expect(pans.isEmpty, "the canvas stays still under an overflowing scroll area")

        #expect(try scroll(at: CGPoint(x: 200, y: 250)) == nil)
        #expect(try scroll(at: CGPoint(x: 400, y: 500)) == nil)
        #expect(pans.count == 2, "a scroll area that fits, and bare canvas, still pan the canvas")

        // A swipe that begins on bare canvas keeps panning when an editor slides under the pointer.
        #expect(try scroll(at: CGPoint(x: 400, y: 500), phase: .began) == nil)
        #expect(try scroll(at: CGPoint(x: 600, y: 250), phase: .changed) == nil)
        #expect(pans.count == 4, "a pan that began on the canvas stays a pan over the editor")
        // And one that begins over the editor stays with it, wherever the pointer drifts.
        #expect(try scroll(at: CGPoint(x: 600, y: 250), phase: .began) != nil)
        #expect(try scroll(at: CGPoint(x: 400, y: 500), phase: .changed) != nil)
        #expect(pans.count == 4, "a swipe that began over the editor never pans the canvas")
    }
}
