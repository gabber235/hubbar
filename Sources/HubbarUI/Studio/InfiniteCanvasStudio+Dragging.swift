import HubbarCore
import SwiftUI

/// What the studio's drags do: moving boxes, areas and notes, pulling wires, and carrying blocks
/// from one surface to another.
extension InfiniteCanvasStudio {
    // MARK: Boxes, areas and notes

    /// Moves or resizes one thing on the canvas, and saves it as one step when it is let go. One of
    /// several picked things takes the others along.
    func boxDrag(_ one: CanvasOrganizerDrag.Kind) -> CanvasDragHandler {
        let kind: CanvasOrganizerDrag.Kind = if pick.isSeveral, let item = one.moved, pick.contains(item) { .moveGroup(CanvasGroup(pick.items)) } else { one }
        return CanvasDragHandler(
            changed: { start, now in
                guard drags.block == nil else { return }
                let delta = CanvasPoint(x: now.x - start.x, y: now.y - start.y)
                let spots = scene.unsavedSpots(movedBy: kind)
                drags.move(CanvasOrganizerDrag(kind: kind, delta: delta, unsavedSpots: spots), on: layout.canvas)
            },
            ended: {
                guard let moved = drags.canvas else { return drags.end() }
                let changes = moved != layout.canvas
                drags.end(landed: changes)
                if changes { layout.canvas = moved }
            }
        )
    }

    // MARK: Wires

    func wirePort(for node: StudioNode) -> WirePort {
        let target = drags.wireTarget.flatMap { $0.node == node ? $0 : nil }
        return WirePort(
            drag: CanvasDragHandler(
                changed: { _, cursor in pullWire(from: node, to: cursor) },
                ended: { dropWire(from: node) }
            ),
            hoverVerdict: target.map { $0.refusal.map(Result.failure) ?? .success(()) }
        )
    }

    private func pullWire(from node: StudioNode, to cursor: CGPoint) {
        let scene = scene
        if drags.wire == nil {
            editor.notice = nil
            selection = nil
        }
        let hit = StudioGraph.node(at: cursor, frames: scene.nodes.map { ($0, scene.frame($0)) })
        let target: StudioDrags.WireTarget? = if let hit, hit != node {
            if hit == drags.wireTarget?.node { drags.wireTarget } else {
                switch StudioCanvas.connect(node, to: hit, in: document, world: world) {
                case .success: StudioDrags.WireTarget(node: hit, refusal: nil)
                case let .failure(refusal): StudioDrags.WireTarget(node: hit, refusal: refusal)
                }
            }
        } else { nil }
        drags.pull(StudioDrags.Wire(from: node, start: scene.outputPort(node), cursor: cursor), over: target)
    }

    private func dropWire(from node: StudioNode) {
        let target = drags.wireTarget?.node
        drags.end()
        guard let target, let next = apply(StudioCanvas.connect(node, to: target, in: document, world: world)) else { return }
        if let made = StudioCanvas.links(in: next, world: world).first(where: { $0.from == node && $0.to == target }) {
            selection = .link(made.id)
        }
    }

    // MARK: Blocks

    var blockDragCallbacks: StudioDragCallbacks {
        StudioDragCallbacks(changed: carryBlock, ended: { _, _, _ in dropBlock() })
    }

    private func carryBlock(_ source: StudioBlockDrag.Source, _ value: DragGesture.Value, _ frame: CGRect) {
        guard !drags.dropped else { return }
        if drags.block == nil {
            let started: StudioBlockDrag? = switch source {
            case let .existing(id, _): StudioBlockDrag(existingBlockID: id, in: layout, start: drags.inWorld(value.startLocation), frame: frame)
            case let .palette(template): StudioBlockDrag(palette: template, start: value.startLocation, frame: frame)
            }
            guard let started else { return }
            drags.block = started
            selection = nil
        }
        func onCanvas(_ point: CGPoint) -> CGPoint {
            switch source {
            case .existing: point
            case .palette: CGPoint(x: point.x, y: point.y - Self.liveBarHeight)
            }
        }
        drags.drag(from: onCanvas(value.startLocation), to: onCanvas(value.location)) { _, now in aimBlock(at: now) }
    }

    private func aimBlock(at point: CGPoint) {
        guard var drag = drags.block else { return }
        let target = StudioBlockDrag.resolveDropTarget(
            for: drag, at: point, in: layout,
            targetFrames: measures.targets, blockFrames: measures.blocks,
            reach: 1 / camera.viewport.zoom
        )
        if target != drag.dropTarget {
            drag.dropTarget = target
            withAnimation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.14)) { drags.block = drag }
        }
        drags.hover(
            ghost: target == nil ? measures.ghosts.first { $0.value.contains(point) }?.key : nil,
            removeZone: target == nil && !drag.isNew && measures.removeZone.contains(drags.pointer)
        )
    }

    private func dropBlock() {
        guard let drag = drags.block else { return }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.1)) {
            if let itemID = drags.ghost, let placed = drag.applyAsNewColumn(in: itemID, to: layout) {
                // Dropped on a menu's ghost column: the block lands in a new column of its own.
                layout = placed.layout
                activeTarget = .column(itemID: itemID, columnID: placed.columnID)
                selection = nil
            } else if let drop = drag.dropTarget {
                layout = drag.apply(to: layout)
                activeTarget = drop.target
                // Placing a block is done once it lands; a click on it opens its editor.
                selection = nil
            } else if drags.overRemoveZone {
                layout.remove(drag.block.id)
                selection = nil
            }
            drags.end()
        }
    }
}
