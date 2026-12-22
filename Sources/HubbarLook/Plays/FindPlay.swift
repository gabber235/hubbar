import AppKit
import HubbarSample
import HubbarStage

/// The studio by keyboard: Command N adds, Command K finds, runs and goes, Escape leaves.
let find = Play(name: "find", stage: { StudioStage() }) { play in
    let stage = play.stage

    try await play.press(.letter("n"), .command)
    try await play.click("row:Menu bar item", in: "add-menu")
    try await play.click("row:Budgets", in: "add-menu")
    try await play.check("the Add menu, opened with Command N, adds a menu bar item") { stage.layout.items.count == 2 }

    try await play.click("live:main")
    try await play.check("clicking an item in the live menu bar opens its editor") { play.screen.shows("editor") }

    try await play.press(.letter("k"), .command)
    try await play.type("add hover")
    try await play.press(.enter)
    try await play.check("Command K finds Add a hover panel and Return runs it") { stage.layout.hoverPanels.count == 2 }

    try await play.press(.letter("k"), .command)
    try await play.type("codex d")
    try await play.press(.enter)
    try await play.check("Command K brings the box whose name was typed into the middle") {
        guard let frame = play.screen.find("pool:d")?.frame else { return false }
        return abs(frame.midX - play.screen.size.width / 2) < 60 && abs(frame.midY - play.screen.size.height / 2) < 90
    }

    let before = stage.layout
    try await play.press(.letter("k"), .command)
    try await play.check("Command K opens Find or do anything") { play.screen.shows("find") }
    try await play.press(.escape)
    try await play.checkStill("Escape closes it and changes nothing") { !play.screen.shows("find") && stage.layout == before }
}
