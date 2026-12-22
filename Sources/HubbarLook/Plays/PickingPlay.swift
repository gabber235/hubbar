import AppKit
import HubbarCore
import HubbarSample
import HubbarStage

/// Several boxes picked with Shift, moved and put in an area together, and the right click menus,
/// each on the thing under the pointer. A plain drag on the bare canvas still moves the canvas.
let picking = Play(name: "picking", stage: { StudioStage() }) { play in
    let stage = play.stage
    @MainActor func picked() -> Set<String> { Set(play.screen.root.all.filter(\.isSelected).compactMap(\.identifier)) }
    @MainActor func moved(_ node: String) -> CanvasPoint {
        let (now, was) = (stage.layout.canvas.positions[node], Sample.studioSpots[node])
        return CanvasPoint(x: (now?.x ?? 0) - (was?.x ?? 0), y: (now?.y ?? 0) - (was?.y ?? 0))
    }

    try await play.drag(from: play.bare(20, 66), to: play.bare(230, 240), flags: .shift)
    try await play.check("dragging with Shift picks every box it touches") { picked() == ["source:hub", "source:antigravity"] }
    try await play.click("source:mac-studio", holding: .shift)
    try await play.check("a click with Shift picks one more") { picked() == ["source:hub", "source:antigravity", "source:mac-studio"] }
    try await play.click("source:hub", holding: .shift)
    try await play.check("a click with Shift on a picked box lets it go") { picked() == ["source:antigravity", "source:mac-studio"] }

    let grip = try await play.middle(of: "source:mac-studio")
    try await play.drag(from: grip, to: CGPoint(x: grip.x, y: grip.y - 200))
    try await play.check("dragging one of them moves both, and nothing else") {
        let (one, other) = (moved("source:antigravity"), moved("source:mac-studio"))
        return one.y > 100 && abs(one.y - other.y) < 0.5 && moved("source:hub").y == 0
    }

    try await play.click("source:mac-studio", with: .right)
    try await play.choose("Put in an area")
    try await play.type("Macs")
    try await play.press(.enter)
    try await play.check("the right click menu puts both in an area, ready to be named") { stage.layout.canvas.areas.map(\.title) == ["Macs"] }
    try await play.press(.escape)
    try await play.press(.escape)

    let blocks = stage.layout.items.first?.columns.first?.blocks.map(\.id) ?? []
    guard blocks.count > 1 else { throw StageError("the sample's menu has too few blocks") }
    try await play.click(.id("block:\(blocks[0])"), with: .right)
    try await play.choose("Move down")
    try await play.check("a right click on a block moves it down") { stage.layout.items.first?.columns.first?.blocks.map(\.id).prefix(2) == [blocks[1], blocks[0]] }
    try await play.press(.letter("z"), .command)

    let budgets = stage.budgets
    try await play.click("pool:claude", with: .right)
    try await play.choose("Remove")
    try await play.check("a right click removes a budget") { stage.budgets.count == budgets.count - 1 }
    try await play.click(.words("Undo"), in: "word")
    try await play.check("Undo in the line that says so brings it back") { stage.budgets == budgets }

    let before = try await play.element("source:hub").frame
    try await play.drag(from: play.bare(1120, 620), to: play.bare(900, 620))
    try await play.check("without Shift the drag still moves the canvas") { play.screen.find("source:hub").map { $0.frame.minX < before.minX - 100 } ?? false }
}
