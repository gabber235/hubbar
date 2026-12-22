import AppKit
import HubbarCore
import HubbarSample
import HubbarStage

/// A right click or a Control click opens the Add menu at the pointer, on bare canvas only, and
/// what it adds lands there; from the keyboard, what it adds lands in the middle of the view.
let addHere = Play(name: "add-here", stage: { StudioStage() }) { play in
    let stage = play.stage
    @MainActor func menuOpen() -> Bool { play.screen.shows("add-menu") }
    @MainActor func near(_ lhs: CanvasPoint?, _ rhs: CanvasPoint) -> Bool {
        guard let lhs else { return false }
        return abs(lhs.x - rhs.x) < 4 && abs(lhs.y - rhs.y) < 4
    }
    let first = play.bare(900, 600)
    let second = play.bare(100, 440)

    for (button, name) in [(Player.Button.right, "right"), (.control, "Control")] {
        try await play.click("pool:c", with: button)
        try await play.checkStill("a \(name) click on a card does not open the Add menu") { !menuOpen() }
        try await play.press(.escape)
    }

    let clicked = try await play.world(first)
    try await play.click(first, with: .control)
    try await play.check("a Control click on bare canvas opens the Add menu") { menuOpen() }
    try await play.click("row:Note", in: "add-menu")
    try await play.check("the note it adds lands around the clicked spot") {
        guard let note = stage.layout.canvas.notes.last else { return false }
        return near(CanvasPoint(x: note.x + note.width / 2, y: note.y + 50), clicked)
    }
    try await play.press(.escape)

    let items = stage.layout.items.count
    let corner = try await play.world(second)
    try await play.click(second, with: .right)
    try await play.check("a right click on bare canvas opens the Add menu") { menuOpen() }
    try await play.click("row:Menu bar item", in: "add-menu")
    try await play.click("row:Budgets", in: "add-menu")
    try await play.check("the menu bar item it adds lands where the click was") {
        stage.layout.items.count == items + 1 && near(stage.layout.items.last.flatMap { stage.layout.canvas[.item($0.id)] }, corner)
    }

    try await play.drag(from: play.bare(1120, 520), to: play.bare(420, 120))
    try await play.press(.letter("n"), .command)
    try await play.click("row:Menu bar item", in: "add-menu")
    try await play.click("row:Budgets", in: "add-menu")
    try await play.check("after panning away, Command N adds in the middle of the view") {
        guard stage.layout.items.count == items + 2, let id = stage.layout.items.last?.id, let frame = play.screen.find(.id("item:\(id)"))?.frame else { return false }
        return CGRect(origin: .zero, size: play.screen.size).insetBy(dx: 200, dy: 100).contains(CGPoint(x: frame.minX, y: frame.maxY))
    }
}
