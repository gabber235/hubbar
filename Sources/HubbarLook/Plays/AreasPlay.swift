import AppKit
import HubbarCore
import HubbarSample
import HubbarStage

/// An area around the hub and Antigravity, which stops short of the Mac Studio below them.
private let area = CanvasArea(id: "sources", title: "Coding", x: 20, y: 20, width: 300, height: 280, tint: .green)

/// An area dragged with the boxes inside it, a note typed and dragged, a view saved and gone back
/// to, and Command Z taking back only the last of it.
let areas = Play(name: "areas", stage: {
    var layout = Sample.studioLayout
    layout.canvas.areas = [area]
    return StudioStage(layout: layout)
}) { play in
    let stage = play.stage

    let pill = try await play.middle(of: "area:sources")
    try await play.drag(from: pill, to: CGPoint(x: pill.x + 200, y: pill.y - 360))
    try await play.check("dragging the area's title moves it and the boxes inside it by the same amount") {
        guard let moved = stage.layout.canvas.areas.first, moved.x > area.x + 100, moved.y > area.y + 100 else { return false }
        return ["source:hub", "source:antigravity"].allSatisfy { node in
            guard let now = stage.layout.canvas.positions[node], let was = Sample.studioSpots[node] else { return false }
            return abs(now.x - was.x - (moved.x - area.x)) < 0.5 && abs(now.y - was.y - (moved.y - area.y)) < 0.5
        }
    }
    try await play.checkStill("a box outside the area stays where it was") {
        stage.layout.canvas.positions["source:mac-studio"] == Sample.studioSpots["source:mac-studio"]
    }

    try await play.click("area:sources", times: 2)
    try await play.type("Agents")
    try await play.press(.enter)
    try await play.check("double clicking an area's title and typing renames it") { stage.layout.canvas.areas.map(\.title) == ["Agents"] }

    try await play.click(.words("Add"))
    try await play.click("row:Note")
    let typed = "Budgets\nClaude first, then Gemini."
    try await play.type(typed)
    let grip = try await play.middle(of: "note-grip")
    let before = stage.layout.canvas.notes.last
    try await play.drag(from: grip, to: CGPoint(x: grip.x, y: grip.y + 70))
    try await play.check("a note being typed in is dragged by its grip") {
        guard let before, let now = stage.layout.canvas.notes.last else { return false }
        return now.y < before.y - 50 && abs(now.x - before.x) < 1
    }
    try await play.click(play.bare(1120, 620))
    try await play.check("the typed note is saved once the canvas is clicked") { stage.layout.canvas.notes.map(\.text) == [typed] }

    try await play.click(.words("Save view"))
    try await play.check("Save view saves the camera as View 1") { stage.layout.canvas.views.map(\.name) == ["View 1"] }
    let saved = try await play.element("source:mac-studio").frame
    try await play.drag(from: play.bare(1120, 620), to: play.bare(900, 480))
    let panned = try await play.element("source:mac-studio").frame
    try await play.click(.words("View 1"))
    try await play.check("clicking View 1 brings back the camera it saved") {
        guard let now = play.screen.find("source:mac-studio")?.frame else { return false }
        return abs(panned.minX - saved.minX) > 100 && abs(now.minX - saved.minX) < 1 && abs(now.minY - saved.minY) < 1
    }

    try await play.press(.letter("z"), .command)
    try await play.check("Command Z takes back the saved view and nothing before it") {
        stage.layout.canvas.views.isEmpty && stage.layout.canvas.notes.map(\.text) == [typed]
    }
}
