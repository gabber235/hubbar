// The fifth studio film: Command N opens the one Add menu and makes a menu bar item, the live menu
// bar opens an item on the canvas, and Command K finds and runs an action, goes to a box, and
// closes with Escape without changing anything.

import AppKit
import HubbarCore
import HubbarSample
import HubbarUI

/// Plays the Add and Find film into `folder` and returns the failed checks.
@MainActor
func playStudioFind(to folder: URL) async throws -> [String] {
    var layout = Sample.live.layout
    layout.canvas.positions = studioSpots
    let stage = StudioStage(layout: layout, budgets: Sample.budgets)
    let rig = try await StudioRig(stage: stage, folder: folder)
    let file = try await rig.record("studio-find.mp4")
    try rig.snapshot("find-1-before")
    // The canvas between the live menu bar and the views strip, from the window's top left.
    let canvas = CGRect(x: 0, y: 150, width: rig.size.width, height: 560)

    // 1. Command N opens the Add menu; its Menu bar item row asks what the item is about,
    // and Budgets adds one.
    try await rig.key("n", code: 45, flags: .command)
    try rig.snapshot("find-2-add-menu")
    try await rig.click(FindSpots.addMenuBarItem(in: rig))
    try rig.snapshot("find-2-item-topics")
    try await rig.click(FindSpots.firstTopic(in: rig))
    try rig.snapshot("find-3-item-added")
    rig.check(stage.layout.items.count == 2, "the Add menu, opened with Command N, adds a menu bar item")

    // 2. Clicking Main in the live menu bar brings it into the middle with its editor open.
    let beforeOpen = rig.pixels(canvas)
    try await rig.click(FindSpots.liveMain(in: rig))
    try await Task.sleep(for: .milliseconds(400))
    try rig.snapshot("find-4-main-opened")
    rig.check(difference(beforeOpen, rig.pixels(canvas)) > 0.05, "clicking an item in the live menu bar opens it on the canvas")

    // 3. Command K, a few letters and Return run the action that fits best.
    try await rig.key("k", code: 40, flags: .command)
    try await rig.type("add hover")
    try rig.snapshot("find-5-typed")
    try await rig.key("\r", code: 36, flags: [])
    try rig.snapshot("find-6-hover-added")
    rig.check(stage.layout.hoverPanels.count == 2, "Command K finds Add a hover panel and Return runs it")

    // 4. Command K finds a box by name and goes to it.
    let beforeGo = rig.pixels(canvas)
    try await rig.key("k", code: 40, flags: .command)
    try await rig.type("codex d")
    try await rig.key("\r", code: 36, flags: [])
    try await Task.sleep(for: .milliseconds(400))
    try rig.snapshot("find-7-went-to-codex-d")
    rig.check(difference(beforeGo, rig.pixels(canvas)) > 0.05, "Command K goes to the box whose name was typed")

    // 5. Escape closes the palette and changes nothing.
    let layoutBefore = stage.layout
    let beforeEscape = rig.pixels(canvas)
    try await rig.key("k", code: 40, flags: .command)
    try await rig.key("\u{1b}", code: 53, flags: [])
    try rig.snapshot("find-8-closed")
    rig.check(
        stage.layout == layoutBefore && difference(beforeEscape, rig.pixels(canvas)) < 0.01,
        "Escape closes Find or do anything without changing anything"
    )

    try await rig.finish()
    print(file.path(percentEncoded: false))
    return rig.failures
}

/// Spots in the 1200 by 800 studio window, from its top left.
@MainActor
private enum FindSpots {
    /// The Menu bar item row of the open Add menu, which sits centered over the toolbar.
    static func addMenuBarItem(in rig: StudioRig) -> CGPoint { rig.window(480, 493) }
    /// The Budgets row that comes after it: the panel is shorter then and still ends above the toolbar.
    static func firstTopic(in rig: StudioRig) -> CGPoint { rig.window(480, 538) }
    /// The first item in the live menu bar strip across the top.
    static func liveMain(in rig: StudioRig) -> CGPoint { rig.window(185, 24) }
}
