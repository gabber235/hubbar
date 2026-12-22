import AppKit
import HubbarCore
import HubbarSample
import HubbarStage

/// Wires dragged from box to box, refused, undone, redone, picked and unlinked.
let wires = Play(name: "wires", stage: { StudioStage() }) { play in
    let stage = play.stage
    @MainActor func machineBlocks() -> Int {
        stage.layout.items[0].columns[0].blocks.filter { $0.subject == .machine("mac-studio") }.count
    }
    @MainActor func dragWire(from node: String, onto other: Query) async throws {
        try await play.drag(from: play.middle(of: "wire-out", in: .id(node)), to: play.middle(of: other))
    }

    try await dragWire(from: "source:mac-studio", onto: "column:0")
    try await play.check("dragging Mac Studio onto Main adds a Mac Studio block") { machineBlocks() == 1 }

    try await dragWire(from: "source:mac-studio", onto: "pool:claude-spare")
    try await play.checkStill("a machine dropped on a budget changes no budget") { stage.budgets == Sample.budgets }

    // The hub's other Codex account joins codex-c; the Claude accounts stay where they are.
    try await dragWire(from: "source:hub", onto: "pool:c")
    try await play.check("dragging the hub onto codex-c gathers codex-d into it, and nothing else") {
        stage.budgets.first { $0.id == "c" }?.steps.first == .accounts(["c", "d"]) && stage.budgets.filter { $0.id != "c" } == Sample.budgets
    }

    try await play.press(.letter("z"), .command)
    try await play.check("Command Z puts the budgets back") { stage.budgets == Sample.budgets }
    try await play.press(.letter("z"), .command)
    try await play.check("a second Command Z removes the Mac Studio block again") { machineBlocks() == 0 }
    try await play.press(.letter("z"), [.command, .shift])
    try await play.check("Shift Command Z brings the Mac Studio block back") { machineBlocks() == 1 }

    // A wire leaves its dot level, so a point just beside the dot lies on it.
    let dot = try await play.middle(of: "wire-out", in: "source:mac-studio")
    try await play.click(CGPoint(x: dot.x + 20, y: dot.y))
    try await play.click(.words("Unlink"), in: "editor")
    try await play.check("picking the wire and pressing Unlink removes the Mac Studio block") { machineBlocks() == 0 }
}
