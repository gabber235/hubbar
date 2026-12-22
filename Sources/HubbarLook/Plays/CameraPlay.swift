import AppKit
import HubbarCore
import HubbarSample
import HubbarStage
import HubbarUI

/// The camera by hand and by key: clicks and drags land where things are drawn at any zoom, the
/// space bar pans over a card, and a card held at the edge brings the canvas along.
let camera = Play(name: "camera", stage: { StudioStage() }) { play in
    let stage = play.stage
    let machine = "source:mac-studio"
    @MainActor func spot() -> CanvasPoint { stage.layout.canvas.positions[machine] ?? CanvasPoint(x: 0, y: 0) }
    @MainActor func frame() -> CGRect { play.screen.find(.id(machine))?.frame ?? .zero }
    let small = try await play.element(.id(machine)).frame

    try await play.press(.letter("0"), .command)
    try await play.check("Command 0 shows the canvas at full size") { abs(frame().width - small.width / CanvasViewport.defaultZoom) < 1 }

    let before = frame(), spots = stage.layout.canvas.positions
    let card = try await play.middle(of: "pool:c")
    try await play.holdingSpace(at: card) {
        try await play.drag(from: card, to: CGPoint(x: card.x + 300, y: card.y))
    }
    try await play.check("a drag with the space bar held pans over a card and moves no box") {
        abs(frame().minX - before.minX - 300) < 2 && stage.layout.canvas.positions == spots
    }

    let start = spot(), grip = try await play.middle(of: .id(machine))
    try await play.drag(from: grip, to: CGPoint(x: grip.x + 60, y: grip.y - 40))
    try await play.check("at full size a card follows the pointer point for point") {
        abs(spot().x - start.x - 60) < 3 && abs(spot().y - start.y - 40) < 3
    }

    let placed = spot(), again = try await play.middle(of: .id(machine)), edge = play.screen.size.width - 6
    try await play.drag(from: again, to: CGPoint(x: edge, y: again.y), holding: .milliseconds(700))
    try await play.check("a card held at the edge brings the canvas along") { spot().x - placed.x > edge - again.x + 150 }
    try await play.press(.letter("z"), .command)
    try await play.check("Command Z takes the whole drag back") { spot() == placed }

    try await play.press(.letter("1"), .command)
    let everything = frame()
    try await play.check("Command 1 brings every box into view") {
        Sample.studioSpots.keys.allSatisfy { node in
            play.screen.find(.id(node)).map { CGRect(origin: .zero, size: play.screen.size).contains($0.frame) } ?? false
        }
    }
    try await play.press(.letter("-"), .command)
    try await play.check("Command minus zooms out") { frame().width < everything.width - 5 }
    try await play.press(.letter("="), .command)
    try await play.check("Command plus zooms back in to the same place") {
        abs(frame().minX - everything.minX) < 1 && abs(frame().width - everything.width) < 1
    }
}
