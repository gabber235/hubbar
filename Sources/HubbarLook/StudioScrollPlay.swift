// The scroll film: scrolling over an open editor scrolls the editor only, and the canvas
// behind it stays where it is; scrolling over the bare canvas still moves the canvas.

import AppKit
import HubbarCore
import HubbarSample
import HubbarUI

/// Plays the scroll film into `folder` and returns the failed checks.
@MainActor
func playStudioScroll(to folder: URL) async throws -> [String] {
    // Only the menu sits in view; every other box waits far to the right.
    let menuSpot = CanvasPoint(x: 40, y: 40)
    var layout = Sample.live.layout
    layout.canvas.positions = studioSpots.mapValues { CanvasPoint(x: $0.x + 4000, y: $0.y) }
    layout.canvas[.item("main")] = menuSpot
    let stage = StudioStage(layout: layout, budgets: Sample.budgets)
    let rig = try await StudioRig(stage: stage, folder: folder)
    let file = try await rig.record("studio-scroll.mp4")
    try rig.snapshot("scroll-1-before")

    // 1. Click the menu's first block: its editor opens beside the menu.
    try await rig.click(rig.at(CGPoint(x: menuSpot.x + 134, y: menuSpot.y + 140)))
    try rig.snapshot("scroll-2-editor-open")

    // 2. Scroll over the editor: its own content moves, the menu card beside it does not.
    let menu = ScrollSpots.menu
    let editor = ScrollSpots.editor
    let menuBefore = rig.pixels(menu), editorBefore = rig.pixels(editor)
    try await rig.scroll(at: rig.window(editor.midX, editor.midY))
    try rig.snapshot("scroll-3-editor-scrolled")
    rig.check(difference(editorBefore, rig.pixels(editor)) > 0.02, "scrolling over the open editor scrolls its content")
    rig.check(difference(menuBefore, rig.pixels(menu)) < 0.002, "scrolling over the open editor leaves the canvas behind it still")

    // 3. Scroll over the bare canvas: the canvas moves, as before.
    try await rig.scroll(at: rig.window(ScrollSpots.bare.x, ScrollSpots.bare.y))
    try rig.snapshot("scroll-4-canvas-scrolled")
    rig.check(difference(menuBefore, rig.pixels(menu)) > 0.02, "scrolling over the bare canvas still moves the canvas")

    try await rig.finish()
    print(file.path(percentEncoded: false))
    return rig.failures
}

/// Where the scroll film looks and scrolls, from the window's top left.
private enum ScrollSpots {
    /// Part of the menu card's first column.
    static let menu = CGRect(x: 50, y: 130, width: 150, height: 170)
    /// The middle of the open editor, beside the menu.
    static let editor = CGRect(x: 360, y: 120, width: 160, height: 240)
    /// Empty canvas under the menu.
    static let bare = CGPoint(x: 300, y: 650)
}
