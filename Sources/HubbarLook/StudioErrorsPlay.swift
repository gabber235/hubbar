// The eighth studio film: a source that can't be read says so on its card and in the live bar,
// clicking the live bar opens it, and its editor's Test connection tries it once and says how it went.

import AppKit
import HubbarCore
import HubbarSample
import HubbarUI

/// Plays the errors film into `folder` and returns the failed checks.
@MainActor
func playStudioErrors(to folder: URL) async throws -> [String] {
    var layout = Sample.live.layout
    layout.canvas.positions = studioSpots
    let stage = StudioStage(layout: layout, budgets: Sample.budgets)
    stage.health = ["mac-studio": .failed("Nothing answers at mac-studio.local. Check that hubbar-node is running and the port is right.")]
    stage.lastSeen = ["mac-studio": Sample.now.addingTimeInterval(-25 * 60)]
    stage.testAnswer = SourceCheck(ok: true, words: "Connected to mac-studio: 24 cores, 2 disks.")
    let rig = try await StudioRig(stage: stage, folder: folder)
    let file = try await rig.record("studio-errors.mp4")
    try rig.snapshot("errors-1-before")

    // 1. Clicking the problem in the live bar opens the source it is about.
    let editor = ErrorSpots.editor
    let closed = rig.pixels(editor)
    try await rig.click(rig.window(ErrorSpots.liveProblem.x, ErrorSpots.liveProblem.y))
    try await Task.sleep(for: .milliseconds(400))
    try rig.snapshot("errors-2-source-opened")
    let opened = rig.pixels(editor)
    rig.check(difference(closed, opened) > 0.05, "clicking the live bar's problem opens that source's editor")

    // 2. Test connection tries the source once and says how it went.
    try await rig.click(rig.window(ErrorSpots.test.x, ErrorSpots.test.y))
    try await Task.sleep(for: .milliseconds(400))
    try rig.snapshot("errors-3-tested")
    rig.check(stage.tests == 1, "Test connection tries the source once")
    rig.check(difference(opened, rig.pixels(editor)) > 0.005, "the editor shows how the test went")

    try await rig.finish()
    print(file.path(percentEncoded: false))
    return rig.failures
}

/// Where the errors film clicks and looks, from the window's top left.
enum ErrorSpots {
    static let liveProblem = CGPoint(x: 750, y: 24)
    static let test = CGPoint(x: 821, y: 642)
    static let editor = CGRect(x: 696, y: 360, width: 230, height: 350)
}
