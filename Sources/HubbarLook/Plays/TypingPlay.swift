import AppKit
import HubbarSample
import HubbarStage

/// Keys and pointer by turns: what the keys open takes clicks too, a click in a name or a note being
/// typed keeps it open, and the click after it still does what it should. A text view may wait
/// inside a press for the release to come through the app's queue, which only a running app has.
let typing = Play(name: "typing", stage: { StudioStage() }) { play in
    let stage = play.stage
    let budgets = stage.budgets.count

    try await play.press(.letter("n"), .command)
    try await play.click("row:Budget", in: "add-menu")
    try await play.check("the Add menu opened with keys takes a click") { stage.budgets.count == budgets + 1 }
    try await play.press(.letter("z"), .command)
    try await play.check("Command Z takes the budget away") { stage.budgets.count == budgets }
    try await play.click(.words("Redo"), in: "word")
    try await play.check("Redo in the line that says so brings it back") { stage.budgets.count == budgets + 1 }
    try await play.press(.letter("z"), .command)

    try await play.press(.letter("?"), .shift)
    try await play.click(.words("Close"), in: "shortcuts")
    try await play.check("the list of shortcuts closes with a click") { !play.screen.shows("shortcuts") }

    try await play.press(.right)
    try await play.press(.letter("g"), .command)
    guard let area = stage.layout.canvas.areas.last else { throw StageError("Command G made no area") }
    try await play.type("Wo")
    let title = try await play.element(.id("area:\(area.id)")).frame
    try await play.click(CGPoint(x: title.maxX - 14, y: title.midY))
    try await play.type("rk")
    try await play.press(.enter)
    try await play.check("a click in an area's name being typed keeps it open") { stage.layout.canvas.areas.last?.title == "Work" }

    try await play.press(.letter("n"), .command)
    try await play.click("row:Note", in: "add-menu")
    guard let note = stage.layout.canvas.notes.last else { throw StageError("the click after it added no note") }
    try await play.type("Pl")
    try await play.click(.id("note:\(note.id)"))
    try await play.type("an")
    try await play.press(.escape)
    try await play.check("a click in a note being typed keeps it open") { stage.layout.canvas.notes.last?.text == "Plan" }

    try await play.click("pool:claude")
    for turn in 1 ... 2 {
        try await play.click("budget-name")
        try await play.click(.words("Notes"), in: "pool:claude")
        try await play.check("the click after one in a name opens the notes, turn \(turn)") { play.screen.shows("budget-note") }
        try await play.click("budget-name")
        try await play.click(.words("Stack"), in: "pool:claude")
        try await play.check("and the next goes back to the stack, turn \(turn)") { !play.screen.shows("budget-note") }
    }
}
