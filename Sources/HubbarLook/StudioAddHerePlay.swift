// The right click film: a right click on empty canvas opens the Add menu at the pointer, and what
// is added lands where the click was. A right click on a card opens nothing.

import AppKit
import HubbarCore
import HubbarSample
import HubbarUI

/// Right click and Control click on the canvas, played into a studio window. Returns the failed
/// checks.
@MainActor
func playStudioAddHere(to folder: URL) async throws -> [String] {
    var layout = Sample.live.layout
    layout.canvas.positions = studioSpots
    let stage = StudioStage(layout: layout, budgets: Sample.budgets)
    let rig = try await StudioRig(stage: stage, folder: folder)
    let file = try await rig.record("studio-add-here.mp4")
    try rig.snapshot("here-1-before")
    // The toolbar's Add button, from the window's top left. It turns the accent color while the
    // Add menu is open, wherever the menu sits.
    let addButton = CGRect(x: 485, y: 752, width: 55, height: 24)
    let addClosed = rig.pixels(addButton)
    func menuOpen() -> Bool { difference(addClosed, rig.pixels(addButton)) > 0.05 }

    /// The world point under a spot given from the window's top left, with the camera the
    /// studio opens with.
    func world(_ spot: CGPoint) -> CanvasPoint {
        rig.viewport.worldPoint(for: CGPoint(x: spot.x, y: spot.y - InfiniteCanvasStudio.liveBarHeight))
    }
    func near(_ lhs: CanvasPoint?, _ rhs: CanvasPoint) -> Bool {
        guard let lhs else { return false }
        return abs(lhs.x - rhs.x) < 4 && abs(lhs.y - rhs.y) < 4
    }

    // 1. A right click or a Control click on a card does not open the Add menu.
    try await rig.rightClick(HereSpots.claudeCard(in: rig))
    try rig.snapshot("here-2-card-right-clicked")
    rig.check(!menuOpen(), "a right click on a card does not open the Add menu")
    try await rig.key("\u{1b}", code: 53, flags: [])
    try await rig.controlClick(HereSpots.claudeCard(in: rig))
    rig.check(!menuOpen(), "a Control click on a card does not open the Add menu")
    try await rig.key("\u{1b}", code: 53, flags: [])

    // 2. A Control click on empty canvas opens the Add menu there; its Note row puts a note
    // around the clicked spot.
    try await rig.controlClick(rig.window(HereSpots.first.x, HereSpots.first.y))
    try rig.snapshot("here-3-control-click-menu")
    rig.check(menuOpen(), "a Control click on empty canvas opens the Add menu")
    try await rig.click(HereSpots.noteRow(in: rig))
    try rig.snapshot("here-4-note-placed")
    let note = stage.layout.canvas.notes.last
    let middle = note.map { CanvasPoint(x: $0.x + $0.width / 2, y: $0.y + 50) }
    rig.check(
        stage.layout.canvas.notes.count == 1 && near(middle, world(HereSpots.first)),
        "the note added from a Control click lands around the clicked spot"
    )
    try await rig.key("\u{1b}", code: 53, flags: [])
    // A right click on the note opens nothing either.
    try await rig.rightClick(rig.window(HereSpots.first.x, HereSpots.first.y))
    rig.check(!menuOpen(), "a right click on a note does not open the Add menu")
    try await rig.key("\u{1b}", code: 53, flags: [])

    // 3. A right click elsewhere opens it at the pointer; its Menu bar item row adds a menu bar
    // item whose top left is the clicked spot.
    try await rig.rightClick(rig.window(HereSpots.second.x, HereSpots.second.y))
    try rig.snapshot("here-5-menu-at-pointer")
    rig.check(menuOpen(), "a right click on empty canvas opens the Add menu")
    let items = stage.layout.items.count
    try await rig.click(HereSpots.menuBarItemRow(in: rig))
    try rig.snapshot("here-6-item-placed")
    let added = stage.layout.items.last.flatMap { stage.layout.canvas.positions["item:\($0.id)"] }
    rig.check(
        stage.layout.items.count == items + 1 && near(added, world(HereSpots.second)),
        "the menu bar item added from a right click lands where the click was"
    )

    // 4. Command N opens the menu over the toolbar again, and what it adds goes to its usual
    // place, not to the spot clicked before.
    try await rig.key("n", code: 45, flags: .command)
    try rig.snapshot("here-7-toolbar-menu")
    try await rig.click(HereSpots.toolbarMenuBarItemRow(in: rig))
    let fromToolbar = stage.layout.items.last.map { stage.layout.canvas.positions["item:\($0.id)"] }
    rig.check(
        stage.layout.items.count == items + 2 && fromToolbar == .some(nil),
        "after a right click, Command N's Add menu puts a new item in its usual place"
    )

    try await rig.finish()
    print(file.path(percentEncoded: false))
    return rig.failures
}

/// Spots in the 1200 by 800 studio window, from its top left.
@MainActor
private enum HereSpots {
    /// Empty canvas below the Pool details card, and under the OpenRouter card.
    static let first = CGPoint(x: 900, y: 600)
    static let second = CGPoint(x: 100, y: 440)
    /// The middle of the Claude budget card.
    static func claudeCard(in rig: StudioRig) -> CGPoint { rig.at(CGPoint(x: 480, y: 100)) }
    /// The Menu bar item row of the Add menu over the toolbar.
    static func toolbarMenuBarItemRow(in rig: StudioRig) -> CGPoint { rig.window(480, 493) }
    /// Rows of the Add menu opened at `first` and at `second`.
    static func menuBarItemRow(in rig: StudioRig) -> CGPoint { row(130, menuAt: second, in: rig) }
    static func noteRow(in rig: StudioRig) -> CGPoint { row(310, menuAt: first, in: rig) }

    /// A row `down` points below the top of the Add menu opened at `click`, which sits at the
    /// pointer, moved in to stay inside the canvas by the studio's own rule.
    private static func row(_ down: CGFloat, menuAt click: CGPoint, in rig: StudioRig) -> CGPoint {
        let canvasTop = InfiniteCanvasStudio.liveBarHeight
        let canvas = CGSize(width: rig.size.width, height: rig.size.height - canvasTop)
        let spot = StudioAddSpot(click: CGPoint(x: click.x, y: click.y - canvasTop), viewport: rig.viewport)
        let origin = spot.menuOrigin(in: canvas)
        return rig.window(origin.x + 120, origin.y + canvasTop + down)
    }
}
