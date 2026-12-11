// The second studio film: an area dragged by its title with the nodes inside it, a note added and
// typed into, a view saved and returned to, and Command Z taking the last change back.

import AppKit
import HubbarCore
import HubbarSample
import HubbarUI

/// Plays the areas film into `folder` and returns the failed checks.
@MainActor
func playStudioAreas(to folder: URL) async throws -> [String] {
    // An area around the hub and Antigravity, which stops short of the Mac Studio below them.
    let area = CanvasArea(id: "sources", title: "Coding", x: 20, y: 20, width: 300, height: 280, tint: .green)
    var layout = Sample.live.layout
    layout.canvas = CanvasLayout(
        positions: studioSpots,
        areas: [area],
        notes: [CanvasNote(id: "intro", text: "Sources\nThe hub and Antigravity feed the Claude pools.", x: 40, y: 640, width: 220)]
    )
    let stage = StudioStage(layout: layout, budgets: Sample.budgets)
    let rig = try await StudioRig(stage: stage, folder: folder)
    let file = try await rig.record("studio-areas.mp4")
    try rig.snapshot("areas-1-before")

    // 1. Drag the area by its title pill: the hub and Antigravity come along, the Mac Studio stays.
    let pill = rig.at(CGPoint(x: area.x + 70, y: area.y))
    let lift = CGPoint(x: 380, y: 620)
    try await rig.drag(from: pill, to: CGPoint(x: pill.x + lift.x * rig.viewport.zoom, y: pill.y - lift.y * rig.viewport.zoom))
    try rig.snapshot("areas-2-area-moved")
    let canvas = stage.layout.canvas
    let moved = canvas.areas.first { $0.id == "sources" }
    let delta = CanvasPoint(x: (moved?.x ?? area.x) - area.x, y: (moved?.y ?? area.y) - area.y)
    func carried(_ node: String) -> Bool {
        guard let now = canvas.positions[node], let was = studioSpots[node] else { return false }
        return abs(now.x - was.x - delta.x) < 0.5 && abs(now.y - was.y - delta.y) < 0.5
    }
    rig.check(
        abs(delta.x - lift.x) < 3 && abs(delta.y - lift.y) < 3 && carried("source:hub") && carried("source:antigravity"),
        "dragging the area's title moves it and the nodes inside it by the same amount"
    )
    rig.check(canvas.positions["source:mac-studio"] == studioSpots["source:mac-studio"], "a node outside the area stays where it was")

    // 2. Add a note with the toolbar button and type into it.
    try await rig.click(StudioToolbar.note(in: rig))
    let typed = "Budgets\nClaude first, then Gemini.\nCodex stays apart.\nThe hub feeds both.\nCheck weekly."
    try await rig.type(typed)
    try rig.snapshot("areas-3-note-typed")
    // Drag the note being edited by its grip onto the hub's wires: it draws above them.
    let grip = rig.window(430, 371)
    try await rig.drag(from: grip, to: CGPoint(x: grip.x, y: grip.y - 70), hold: .milliseconds(200))
    try rig.snapshot("areas-3b-note-over-wires")

    // 3. Click the empty canvas to finish the note, then save the view, pan away, then return to it.
    // The text is saved once, when editing ends.
    try await rig.click(rig.window(820, 330))
    rig.check(stage.layout.canvas.notes.count == 2 && stage.layout.canvas.notes.last?.text == typed, "a note added from the toolbar saves the text typed into it")
    // Studio history groups changes less than 0.8 seconds apart into one undo step; wait past it
    // so saving the view is a step of its own, as it is when a person does it.
    try await Task.sleep(for: .seconds(1))
    try await rig.click(StudioToolbar.saveView(in: rig))
    let viewRect = CGRect(x: 0, y: 150, width: 850, height: 500)
    let saved = rig.pixels(viewRect)
    rig.check(stage.layout.canvas.views.map(\.name) == ["View 1"], "Save view saves the camera as View 1")
    try await rig.drag(from: rig.window(820, 330), to: rig.window(560, 160), hold: .milliseconds(200))
    try rig.snapshot("areas-4-panned")
    let panned = rig.pixels(viewRect)
    try await rig.click(StudioToolbar.firstView(in: rig))
    try await Task.sleep(for: .milliseconds(400))
    try rig.snapshot("areas-5-view-restored")
    let restored = rig.pixels(viewRect)
    rig.check(
        difference(saved, panned) > 0.05 && difference(saved, restored) < 0.005,
        "clicking View 1 brings back the camera it saved"
    )

    // 4. Command Z takes back the last change, the saved view, and keeps the note.
    try await rig.key("z", code: 6, flags: .command)
    try rig.snapshot("areas-6-undone")
    rig.check(
        stage.layout.canvas.views.isEmpty && stage.layout.canvas.notes.last?.text == typed,
        "Command Z removes the saved view, the last change, and nothing before it"
    )

    try await rig.finish()
    print(file.path(percentEncoded: false))
    return rig.failures
}

/// Where the floating toolbar's buttons sit in the 1200 by 800 studio window, from its top left.
/// The toolbar is centered under the canvas, so these hold while its contents stay the same.
@MainActor
private enum StudioToolbar {
    static func note(in rig: StudioRig) -> CGPoint { rig.window(596, 764) }
    static func saveView(in rig: StudioRig) -> CGPoint { rig.window(476, 721) }
    static func firstView(in rig: StudioRig) -> CGPoint { rig.window(420, 721) }
}

/// The share of pixels that differ clearly between two pictures of the same size.
@MainActor
private func difference(_ lhs: NSBitmapImageRep, _ rhs: NSBitmapImageRep) -> Double {
    guard lhs.pixelsWide == rhs.pixelsWide, lhs.pixelsHigh == rhs.pixelsHigh else { return 1 }
    var differing = 0
    for y in stride(from: 0, to: lhs.pixelsHigh, by: 2) {
        for x in stride(from: 0, to: lhs.pixelsWide, by: 2) {
            guard let a = lhs.colorAt(x: x, y: y), let b = rhs.colorAt(x: x, y: y) else { continue }
            let gap = abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent) + abs(a.blueComponent - b.blueComponent)
            if gap > 0.1 { differing += 1 }
        }
    }
    let sampled = ((lhs.pixelsHigh + 1) / 2) * ((lhs.pixelsWide + 1) / 2)
    return Double(differing) / Double(max(1, sampled))
}
