import AppKit
import HubbarCore
import HubbarSample
import HubbarStage

/// The menu alone in view; every other box waits far to the right.
func menuAlone() -> StudioStage {
    var layout = Sample.studioLayout
    layout.canvas.positions = Sample.studioSpots.mapValues { CanvasPoint(x: $0.x + 4000, y: $0.y) }
    layout.canvas[.item("main")] = CanvasPoint(x: 40, y: 40)
    return StudioStage(layout: layout)
}

/// The menu edited where it is drawn: columns added and removed, a block added from the library,
/// and one dragged out into a column of its own.
let menu = Play(name: "menu", stage: menuAlone) { play in
    let stage = play.stage
    @MainActor func columns() -> [MenuColumn] { stage.layout.items.first?.columns ?? [] }

    try await play.click("ghost-column")
    try await play.check("clicking the ghost column adds an empty column") {
        columns().count == 2 && columns().last?.blocks.isEmpty == true
    }

    try await play.click(.words("Add a block here"), in: "column:1")
    try await play.click("tile:budget pace")
    try await play.check("the plus line's library adds the clicked block in that column") { columns().last?.blocks.flatMap(\.shows).map(\.metric) == [.pace] }

    guard let moved = columns().first?.blocks.first else { throw StageError("the sample's menu has no block to drag") }
    try await play.drag(from: play.middle(of: .id("block:\(moved.id)")), to: play.middle(of: "ghost-column"))
    try await play.check("a block dropped on the ghost column moves into a new column") {
        columns().count == 3 && columns().last?.blocks.map(\.id) == [moved.id] && columns().first?.blocks.contains { $0.id == moved.id } == false
    }

    // The studio loses any click in the first half second or so after a block is dropped, longer
    // without animation. Take this pause out once it no longer does.
    try await Task.sleep(for: .seconds(1))
    try await play.click(.help("Move or remove this column"), in: "column:2")
    try await play.click(.words("Remove column"))
    try await play.check("the column menu removes the column with its block") {
        columns().count == 2 && !columns().contains { $0.blocks.contains { $0.id == moved.id } }
    }
    try await play.press(.letter("z"), .command)
    try await play.check("Command Z brings the column back with its block") { columns().count == 3 && columns().last?.blocks.map(\.id) == [moved.id] }
}
