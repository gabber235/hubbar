// The fourth studio film: the menu edited in place. The ghost column adds a column, its plus line
// opens the block library there, a block dropped on the ghost column makes a column of its own,
// the column menu removes that column, and Command Z brings it back.

import AppKit
import HubbarCore
import HubbarSample
import HubbarUI

/// Plays the menu film into `folder` and returns the failed checks.
@MainActor
func playStudioMenu(to folder: URL) async throws -> [String] {
    // Only the menu sits in view; every other box waits far to the right.
    let menuSpot = CanvasPoint(x: 40, y: 40)
    var layout = Sample.live.layout
    layout.canvas.positions = studioSpots.mapValues { CanvasPoint(x: $0.x + 4000, y: $0.y) }
    layout.canvas.positions["item:main"] = menuSpot
    let stage = StudioStage(layout: layout, budgets: Sample.budgets)
    let rig = try await StudioRig(stage: stage, folder: folder)
    let file = try await rig.record("studio-menu.mp4")
    try rig.snapshot("menu-1-before")

    /// A point on the menu card, from its top left in world units.
    func card(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        rig.at(CGPoint(x: menuSpot.x + x, y: menuSpot.y + y))
    }
    func columns() -> [MenuColumn] { stage.layout.items.first { $0.id == "main" }?.columns ?? [] }
    let firstBlocks = columns().first?.blocks ?? []

    // 1. Click the ghost column: a new, empty column is added and is the one being edited.
    try await rig.click(card(MenuSpots.ghostX(columns: 1), MenuSpots.ghostY))
    try rig.snapshot("menu-2-column-added")
    rig.check(columns().count == 2 && columns().last?.blocks.isEmpty == true, "clicking the ghost column adds an empty column")

    // 2. Its plus line opens the block library there; a click on the first block adds it and closes it.
    try await rig.click(card(MenuSpots.columnX(1) + 60, MenuSpots.emptyPlusY))
    try rig.snapshot("menu-3-library-open")
    let firstKind = Surface.menu.studioKinds.first
    try await rig.click(MenuSpots.firstTile(below: card(MenuSpots.columnX(1) + 10, MenuSpots.emptyPlusY + 8), in: rig))
    try rig.snapshot("menu-4-block-added")
    rig.check(columns().last?.blocks.map(\.kind) == firstKind.map { [$0] }, "the plus line's library adds the clicked block in that column")

    // 3. Drag the first column's top block onto the ghost column: it lands in a column of its own.
    let moved = firstBlocks.first
    try await rig.drag(from: card(MenuSpots.columnX(0) + 120, MenuSpots.firstBlockY), to: card(MenuSpots.ghostX(columns: 2), MenuSpots.ghostY))
    // Each step of the drag redraws the whole menu, so the events land a little behind the script.
    try await Task.sleep(for: .seconds(2))
    try rig.snapshot("menu-5-dropped-on-ghost")
    rig.check(
        columns().count == 3 && columns().last?.blocks.map(\.id) == moved.map { [$0.id] } && columns().first?.blocks.contains { $0.id == moved?.id } == false,
        "a block dropped on the ghost column moves into a new column"
    )

    // 4. The new column's menu removes it, with its block.
    try await rig.click(card(MenuSpots.menuButtonX(column: 2), MenuSpots.headerY))
    try rig.snapshot("menu-6-column-menu")
    try await rig.click(card(MenuSpots.menuButtonX(column: 2) - 70, MenuSpots.removeY))
    try rig.snapshot("menu-7-column-removed")
    rig.check(columns().count == 2 && !columns().contains { $0.blocks.contains { $0.id == moved?.id } }, "the column menu removes the column and its blocks")

    // 5. Command Z brings the removed column back.
    try await rig.key("z", code: 6, flags: .command)
    try rig.snapshot("menu-8-undone")
    rig.check(columns().count == 3 && columns().last?.blocks.map(\.id) == moved.map { [$0.id] }, "Command Z brings the removed column back with its block")

    try await rig.finish()
    print(file.path(percentEncoded: false))
    return rig.failures
}

/// Where the parts of the menu card sit, in world units from its top left. Columns are 320 wide
/// with 12 between them, inside 14 of padding; the ghost column follows the last one.
private enum MenuSpots {
    static let headerY: CGFloat = 96
    static let firstBlockY: CGFloat = 140
    static let ghostY: CGFloat = 150
    /// The plus line under an empty column's hint.
    static let emptyPlusY: CGFloat = 200
    /// The Remove column row of an open column menu.
    static let removeY: CGFloat = 179

    static func columnX(_ index: Int) -> CGFloat { 14 + CGFloat(index) * 332 }
    static func ghostX(columns: Int) -> CGFloat { columnX(columns) + 90 }
    static func menuButtonX(column: Int) -> CGFloat { columnX(column) + 309 }

    /// The first tile of the block library opened under the point `line`, in the window.
    @MainActor
    static func firstTile(below line: CGPoint, in rig: StudioRig) -> CGPoint {
        CGPoint(x: line.x + 90, y: line.y - 4 - 94)
    }
}
