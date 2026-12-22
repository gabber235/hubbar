import AppKit
import HubbarSample
import HubbarStage

/// Who gets a scroll: over an open editor, the editor; over the bare canvas, the canvas.
let scroll = Play(name: "scroll", stage: menuAlone) { play in
    guard let block = play.stage.layout.items.first?.columns.first?.blocks.first else { throw StageError("the sample's menu has no block to open") }
    try await play.click(.id("block:\(block.id)"))

    /// Where the menu and the heading of the editor's second setting are.
    @MainActor func menu() -> CGFloat? { play.screen.find("item:main")?.frame.minY }
    @MainActor func heading() -> CGFloat? { play.screen.find("editor")?.first(.words("Counts"))?.frame.minY }
    let editor = try await play.middle(of: "editor")
    guard let menuBefore = menu(), let headingBefore = heading() else { throw StageError("the block's editor is not open") }

    try await play.scroll(over: editor)
    try await play.check("scrolling over the open editor scrolls its content") { heading().map { $0 > headingBefore + 20 } ?? true }
    try await play.checkStill("scrolling over the open editor leaves the canvas behind it still") { menu() == menuBefore }

    try await play.scroll(over: play.bare(1100, 740))
    try await play.check("scrolling over the bare canvas moves the canvas") { menu().map { $0 > menuBefore + 100 } ?? false }
}
