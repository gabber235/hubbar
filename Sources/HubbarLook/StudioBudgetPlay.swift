// The third studio film: the Claude budget card opens in place, OpenRouter credits join its stack,
// the spare step moves up, the budget is renamed, Command Z takes back only the rename, the
// Forecast tab tells the outlook, a note is typed on the Notes tab, and Escape closes the card.

import AppKit
import HubbarCore
import HubbarSample
import HubbarUI

/// Plays the budget film into `folder` and returns the failed checks.
@MainActor
func playStudioBudget(to folder: URL) async throws -> [String] {
    // Claude uses the main account, then the spare; the spare's forecast is the sample's, and the
    // credits step, once added, leaves 130.50 of the 142.50 balance, so it costs about $12.
    let claude = Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["b"]), .accounts(["a"])])
    let spare = Sample.outlooks["claude-spare"]!
    let outlooks = [
        "claude/2": PoolOutlook(pool: "claude/2", runOutChance: spare.runOutChance, runsOutAt: spare.runsOutAt, spareAtReset: spare.spareAtReset),
        "claude/3": PoolOutlook(pool: "claude/3", runOutChance: 0.1, runsOutAt: nil, spareAtReset: [Pool.creditsAccount("openrouter"): 130.5]),
    ]
    var layout = Sample.live.layout
    layout.canvas.positions = studioSpots
    let stage = StudioStage(layout: layout, budgets: [claude], outlooks: outlooks)
    let rig = try await StudioRig(stage: stage, folder: folder)
    let file = try await rig.record("studio-budget.mp4")
    try rig.snapshot("budget-1-before")

    /// A point on the Claude card, from its top left in world units.
    func card(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        let spot = studioSpots["pool:claude"]!
        return rig.at(CGPoint(x: spot.x + x, y: spot.y + y))
    }
    // A strip down the card's left edge, below where wires arrive: the open card's accent ring
    // runs along it, the closed card's gray edge stops short of most of it.
    // The studio's view is flipped, so the rect is measured from the window's top left.
    let edgeTop = card(-8, 150)
    let edge = CGRect(x: edgeTop.x, y: rig.size.height - edgeTop.y, width: 16 * rig.viewport.zoom, height: 150 * rig.viewport.zoom)
    func ringed() -> Bool { accentShare(rig.pixels(edge)) > 0.03 }
    let closedAtStart = !ringed()
    func steps() -> [Config.Budget.Step]? {
        stage.budgets.first { $0.id == "claude" }?.steps
    }

    // 1. Click the Claude card: it opens in place, wider, over what lies beside it.
    try await rig.click(card(120, 60))
    try rig.snapshot("budget-2-open")
    rig.check(closedAtStart && ringed() && stage.budgets == [claude], "clicking the Claude budget opens it in place and changes nothing")

    // 2. Add OpenRouter credits from "+ Add to the stack".
    try await rig.click(card(BudgetSpots.add.x, BudgetSpots.add.y))
    try rig.snapshot("budget-3-add-list")
    try await rig.click(card(BudgetSpots.credits.x, BudgetSpots.credits.y))
    try rig.snapshot("budget-4-credits-added")
    rig.check(steps() == [.accounts(["b"]), .accounts(["a"]), .credits("openrouter")], "adding OpenRouter from the stack menu ends the budget in its credits")

    // 3. Move the spare step up with its up button.
    try await rig.click(card(BudgetSpots.spareUp.x, BudgetSpots.spareUp.y))
    try rig.snapshot("budget-5-spare-first")
    rig.check(steps() == [.accounts(["a"]), .accounts(["b"]), .credits("openrouter")], "the spare step's up button uses it first, before the main account and the credits")

    // 4. Rename the budget: double click the name to select it, type a new one, press Return.
    // It saves once.
    let saves = stage.budgetSaves
    try await rig.doubleClick(card(BudgetSpots.name.x, BudgetSpots.name.y))
    try await rig.type("Anthropic")
    try await rig.key("\r", code: 36, flags: [])
    try rig.snapshot("budget-6-renamed")
    rig.check(
        stage.budgets.first?.name == "Anthropic" && stage.budgetSaves == saves + 1,
        "typing a new name saves it once, when editing ends"
    )

    // 5. Command Z takes back the rename and nothing before it.
    try await rig.key("z", code: 6, flags: .command)
    try rig.snapshot("budget-7-rename-undone")
    rig.check(
        stage.budgets.first?.name == "Claude" && steps() == [.accounts(["a"]), .accounts(["b"]), .credits("openrouter")],
        "Command Z takes back the rename only"
    )

    // 6. The Forecast tab says the outlook of each step: the spare step runs out, so a warning
    // line shows in the out color that the Stack tab's pane does not hold in the same place.
    let paneTop = card(0, BudgetSpots.paneTop)
    let pane = CGRect(x: paneTop.x, y: rig.size.height - paneTop.y, width: BudgetCanvasCardWidth * rig.viewport.zoom, height: 140 * rig.viewport.zoom)
    let stackPane = rig.pixels(pane).tiffRepresentation
    try await rig.click(card(BudgetSpots.forecastTab.x, BudgetSpots.tabs))
    try rig.snapshot("budget-8-forecast")
    rig.check(
        rig.pixels(pane).tiffRepresentation != stackPane && outShare(rig.pixels(pane)) > 0.002,
        "the Forecast tab draws each step's outlook, with the step that runs out in the warning color"
    )

    // 7. The Notes tab takes a typed note, saved once when the person leaves the tab.
    try await rig.click(card(BudgetSpots.notesTab.x, BudgetSpots.tabs))
    try await rig.click(card(BudgetSpots.note.x, BudgetSpots.note.y))
    let notedSaves = stage.budgetSaves
    try await rig.type("Shared with the team")
    try rig.snapshot("budget-9-note")
    try await rig.click(card(BudgetSpots.stackTab.x, BudgetSpots.tabs))
    rig.check(
        stage.budgets.first?.note == "Shared with the team" && stage.budgetSaves == notedSaves + 1,
        "a note typed on the Notes tab saves with the budget once, when the tab is left"
    )

    // 8. Escape closes the card.
    try await rig.key("\u{1b}", code: 53, flags: [])
    try rig.snapshot("budget-10-closed")
    rig.check(!ringed(), "Escape closes the open budget card")

    try await rig.finish()
    print(file.path(percentEncoded: false))
    return rig.failures
}

/// Where the open Claude card's controls sit, from its top left in world units, while it holds
/// two or three steps.
private enum BudgetSpots {
    static let name = CGPoint(x: 40, y: 26)
    static let add = CGPoint(x: 79, y: 206)
    static let credits = CGPoint(x: 80, y: 326)
    static let spareUp = CGPoint(x: 317, y: 167)
    /// The middle of the tab row, and each tab's middle across.
    static let tabs: CGFloat = 74
    static let stackTab = CGPoint(x: 28, y: tabs)
    static let forecastTab = CGPoint(x: 85, y: tabs)
    static let notesTab = CGPoint(x: 193, y: tabs)
    /// Where the tab's pane starts, below the tab row.
    static let paneTop: CGFloat = 95
    static let note = CGPoint(x: 150, y: 160)
}

/// The open card's width in world units, as BudgetCanvasCard.openWidth sets it (internal to
/// HubbarUI, so the film keeps its own copy).
private let BudgetCanvasCardWidth: CGFloat = 400

/// The share of pixels in the warning red, as a step that runs out draws it.
@MainActor
private func outShare(_ image: NSBitmapImageRep) -> Double {
    var out = 0
    var sampled = 0
    for y in 0 ..< image.pixelsHigh {
        for x in 0 ..< image.pixelsWide {
            guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
            sampled += 1
            if color.redComponent > 0.6, color.redComponent - color.blueComponent > 0.3, color.redComponent - color.greenComponent > 0.3 { out += 1 }
        }
    }
    return Double(out) / Double(max(1, sampled))
}

/// The share of pixels in the accent blue, as the open card's ring draws it.
@MainActor
private func accentShare(_ image: NSBitmapImageRep) -> Double {
    var accent = 0
    var sampled = 0
    for y in 0 ..< image.pixelsHigh {
        for x in 0 ..< image.pixelsWide {
            guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
            sampled += 1
            if color.blueComponent > 0.5, color.blueComponent - color.redComponent > 0.3 { accent += 1 }
        }
    }
    return Double(accent) / Double(max(1, sampled))
}
