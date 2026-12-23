import AppKit
import HubbarSample
import HubbarStage

/// Keys and pointer by turns: a click in a name or a note being typed keeps it open, and the click
/// after it still reaches the Add menu. A text view may take the release of such a click itself.
let typing = Play(name: "typing", stage: { StudioStage() }) { play in
    let stage = play.stage

    try await play.press(.right)
    try await play.press(.letter("g"), .command)
    try await play.type("Wo")
    guard let area = stage.layout.canvas.areas.last else { throw StageError("Command G made no area") }
    let title = try await play.element(.id("area:\(area.id)")).frame
    try await play.click(CGPoint(x: title.maxX - 14, y: title.midY))
    try await play.type("rk")
    try await play.press(.enter)
    try await play.check("a click in an area's name being typed keeps it open") { stage.layout.canvas.areas.map(\.title) == ["Work"] }

    try await play.press(.letter("n"), .command)
    try await play.click("row:Note", in: "add-menu")
    try await play.check("the next click adds a note") { stage.layout.canvas.notes.count == 1 }
    guard let note = stage.layout.canvas.notes.last else { return }
    try await play.type("Pl")
    try await play.click(.id("note:\(note.id)"))
    try await play.type("an")
    try await play.press(.escape)
    try await play.check("a click in a note being typed keeps it open") { stage.layout.canvas.notes.map(\.text) == ["Plan"] }
}
