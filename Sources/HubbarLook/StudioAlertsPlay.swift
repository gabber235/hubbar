// The seventh studio film: the live menu bar says what is on alert, clicking it goes to that
// budget, and its Alerts tab turns the alert off, which clears the live bar.

import AppKit
import HubbarCore
import HubbarSample
import HubbarUI

/// Plays the alerts film into `folder` and returns the failed checks.
@MainActor
func playStudioAlerts(to folder: URL) async throws -> [String] {
    var layout = Sample.live.layout
    layout.canvas.positions = studioSpots
    let stage = StudioStage(layout: layout, budgets: Sample.budgets)
    let rig = try await StudioRig(stage: stage, folder: folder)
    let file = try await rig.record("studio-alerts.mp4")
    try rig.snapshot("alerts-1-before")
    // The alert line at the live bar's right end, in the studio view, which counts from the top.
    let alertLine = CGRect(x: 850, y: 8, width: 330, height: 32)
    // 1. Clicking the alert in the live bar opens the budget it is about.
    try await rig.click(rig.window(AlertSpots.liveAlert.x, AlertSpots.liveAlert.y))
    try await Task.sleep(for: .milliseconds(400))
    try rig.snapshot("alerts-2-budget-opened")

    // 2. Its Alerts tab says it is on alert; switching the alert off saves that and clears the bar.
    try await rig.click(rig.window(AlertSpots.alertsTab.x, AlertSpots.alertsTab.y))
    try rig.snapshot("alerts-3-alerts-tab")
    let withAlert = rig.pixels(alertLine)
    try await rig.click(rig.window(AlertSpots.toggle.x, AlertSpots.toggle.y))
    try await Task.sleep(for: .milliseconds(300))
    try rig.snapshot("alerts-4-turned-off")
    let spare = stage.budgets.first { $0.id == "claude-spare" }
    rig.check(spare?.alert?.enabled == false, "the Alerts tab's switch turns the budget's alert off")
    rig.check(difference(withAlert, rig.pixels(alertLine)) > 0.02, "with its alert off, the live bar no longer shows it")

    try await rig.finish()
    print(file.path(percentEncoded: false))
    return rig.failures
}

/// Where the alerts film clicks, from the window's top left.
enum AlertSpots {
    static let liveAlert = CGPoint(x: 1014, y: 24)
    static let alertsTab = CGPoint(x: 559, y: 454)
    static let toggle = CGPoint(x: 708, y: 478)
}
