// The sixth studio film: an empty studio shows its starting points, and Set up on AI subscriptions
// makes the hub, the Claude budget and the menu bar item, wired together on the canvas.

import AppKit
import HubbarCore
import HubbarSample
import HubbarUI

/// Plays the first run film into `folder` and returns the failed checks.
@MainActor
func playStudioStart(to folder: URL) async throws -> [String] {
    let stage = StudioStage(layout: .standard, budgets: [], sources: [])
    let rig = try await StudioRig(stage: stage, folder: folder)
    let file = try await rig.record("studio-start.mp4")
    try rig.snapshot("start-1-empty")

    // 1. Set up on the AI subscriptions card makes its boxes.
    try await rig.click(rig.window(StartSpots.aiSetUp.x, StartSpots.aiSetUp.y))
    try await Task.sleep(for: .milliseconds(600))
    try rig.snapshot("start-2-set-up")
    rig.check(stage.sources?.map(\.id) == ["hub"], "Set up on AI subscriptions adds the hub")
    rig.check(stage.budgets.map(\.id) == ["claude"], "Set up on AI subscriptions adds the Claude budget")
    rig.check(stage.layout.items.map(\.name) == ["Claude"], "Set up on AI subscriptions fills the menu bar item")

    try await rig.finish()
    print(file.path(percentEncoded: false))
    return rig.failures
}

/// Where the first run film clicks, from the window's top left.
enum StartSpots {
    static let aiSetUp = CGPoint(x: 403, y: 578)
}
