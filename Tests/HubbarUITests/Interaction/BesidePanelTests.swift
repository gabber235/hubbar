import AppKit
import HubbarStage
@testable import HubbarUI
import SwiftUI
import Testing

/// What opens beside a menu, in a real popover that is see through and far from every screen. The
/// popover keeps its views once closed, so only the panel itself can take itself away.
@MainActor @Suite(.serialized)
struct BesidePanelTests {
    private let state = BesideState()
    private let popover = NSPopover()
    private let bar = QuietWindow(content: NSView(frame: CGRect(x: 0, y: 0, width: 40, height: 20)))
    private let others = NSApplication.shared.windows
    private static let farAway = CGPoint(x: -20_000, y: -20_000)

    private var menu: NSWindow? { popover.contentViewController?.viewIfLoaded?.window }
    private var isPanelShown: Bool {
        NSApp.windows.contains { window in
            window.level == .popUpMenu && window.ignoresMouseEvents && window.isVisible && window !== menu && !others.contains { $0 === window }
        }
    }

    private func open() throws {
        bar.alphaValue = 0
        bar.setFrameOrigin(Self.farAway)
        bar.orderBack(nil)
        popover.behavior = .applicationDefined
        popover.contentViewController = NSHostingController(rootView: Color.clear.frame(width: 260, height: 200).background { Beside(state: state) })
        let button = try #require(bar.contentView)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // AppKit moves a popover onto a screen, so it is hidden and moved away before it is ever drawn.
        let menu = try #require(menu)
        menu.alphaValue = 0
        menu.ignoresMouseEvents = true
        menu.setFrameOrigin(Self.farAway)
    }

    private func enter() { state.enter(UUID(), .label("the details", style: .body, tone: .normal), CGRect(x: 0, y: 50, width: 100, height: 20)) }

    @Test func `it goes away with its menu, though the pointer never left the part`() async throws {
        try open()
        defer { bar.orderOut(nil) }
        enter()
        try await eventually("it opens") { isPanelShown }
        popover.close()
        try await eventually("it goes away", within: .seconds(3)) { !isPanelShown }
    }

    @Test func `it does not open anymore once its menu closes`() async throws {
        try open()
        defer { bar.orderOut(nil) }
        enter()
        popover.close()
        // The pointer comes upon another part while the menu fades out.
        enter()
        try await Task.sleep(for: BesideState.openDelay * 3)
        #expect(!isPanelShown)
    }
}
