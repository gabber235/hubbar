import HubbarCore
import Observation
import SwiftUI

/// What the views on the canvas measured, in world units.
@MainActor @Observable
final class StudioMeasures {
    /// Each box's size. Wires and editors sit by these, so a change draws them again.
    var sizes: [StudioNode: CGSize] = [:]
    /// Where blocks, the surfaces they sit in and each menu's ghost column are. Only a drop reads
    /// them, so they draw nothing again.
    @ObservationIgnored var blocks: [String: CGRect] = [:]
    @ObservationIgnored var targets: [SurfaceTarget: CGRect] = [:]
    @ObservationIgnored var ghosts: [String: CGRect] = [:]
    @ObservationIgnored var editor = CGSize.zero
    /// The remove zone, in points from the canvas view's top left.
    @ObservationIgnored var removeZone = CGRect.zero
}

/// Where everything on the canvas is, worked out from one layout and the measured sizes.
struct StudioScene {
    private(set) var layout: HubbarCore.Layout
    let content: MenuContent
    /// The content without where the boxes lie, which no card shows.
    let shown: MenuContent
    let budgets: [Config.Budget]
    /// The pools that get a card: each budget's first step, and each lone account's pool.
    let pools: [Pool]
    let sizes: [StudioNode: CGSize]
    /// The budget whose card is open, which is wider then.
    var open: StudioNode?

    init(layout: HubbarCore.Layout, content: MenuContent, budgets: [Config.Budget], sizes: [StudioNode: CGSize] = [:]) {
        self.layout = layout
        self.content = content.with(layout)
        var bare = layout
        bare.canvas = CanvasLayout()
        shown = content.with(bare)
        self.budgets = budgets
        self.sizes = sizes
        pools = StudioCanvas.cardPools(content.pools, budgets: budgets)
        unplaced = freeSpots()
    }

    /// Where the boxes go that have no spot of their own yet, such as an account a removed budget
    /// let go: their usual spot, or under what is in the way there. A drag leaves them where they
    /// are, so nothing moves aside while something passes over it.
    private var unplaced: [StudioNode: CanvasPoint] = [:]

    private func freeSpots() -> [StudioNode: CanvasPoint] {
        let gap = 28.0
        var taken = nodes.compactMap { node in layout.canvas[node].map { frame(node, at: $0) } }
        guard !taken.isEmpty else { return [:] }
        var spots: [StudioNode: CanvasPoint] = [:]
        for node in nodes where layout.canvas[node] == nil {
            var box = frame(node, at: usualSpot(node))
            // Each step goes past at least one box for good, so this ends.
            while let bottom = taken.filter({ $0.intersects(box) }).map(\.maxY).max() { box.origin.y = bottom + gap }
            spots[node] = CanvasPoint(x: box.minX, y: box.minY)
            taken.append(box)
        }
        return spots
    }

    /// A box at a spot, at the size it has while closed.
    private func frame(_ node: StudioNode, at spot: CanvasPoint) -> CGRect {
        let measured = sizes[node]?.height
        let size = if case let .pool(id) = node {
            CGSize(width: BudgetCanvasCard.closedWidth, height: pools.first { $0.id == id }.map { StudioGraph.cardHeight(of: $0, budgets: budgets) } ?? 100)
        } else {
            CGSize(width: estimatedWidth(node), height: measured ?? 100)
        }
        return CGRect(origin: CGPoint(x: spot.x, y: spot.y), size: size)
    }

    private func usualSpot(_ node: StudioNode) -> CanvasPoint {
        StudioGraph.defaultPosition(
            for: node, sources: content.sources, pools: pools, budgets: budgets, items: layout.items, hoverPanels: layout.hoverPanels
        )
    }

    /// The scene with the canvas a drag shows, if there is one.
    func moving(_ canvas: CanvasLayout?) -> StudioScene {
        guard let canvas else { return self }
        var moved = self
        moved.layout.canvas = canvas
        return moved
    }

    /// Every node on the canvas, in drawing order.
    var nodes: [StudioNode] {
        content.sources.map { .source($0.id) } + pools.map { .pool($0.id) }
            + layout.items.map { .item($0.id) } + layout.hoverPanels.map { .hover($0.id) }
    }

    func position(_ node: StudioNode) -> CanvasPoint {
        layout.canvas[node] ?? unplaced[node] ?? usualSpot(node)
    }

    func origin(_ node: StudioNode) -> CGPoint {
        let spot = position(node)
        return CGPoint(x: spot.x - (node == open ? stepAside(node, at: spot) : 0), y: spot.y)
    }

    /// How far an open budget card moves to the left, so its extra width covers no card on its
    /// right: only what it needs, and no further than there is room.
    private func stepAside(_ node: StudioNode, at spot: CanvasPoint) -> CGFloat {
        guard let size = sizes[node], size.width > BudgetCanvasCard.closedWidth else { return 0 }
        let gap: CGFloat = 12, own = CGRect(x: spot.x, y: spot.y, width: BudgetCanvasCard.closedWidth, height: size.height)
        let level = nodes.filter { $0 != node }.map(frame).filter { $0.minY < own.maxY && $0.maxY > own.minY }
        let right = level.map(\.minX).filter { $0 >= own.maxX }.min() ?? .infinity
        let left = level.map(\.maxX).filter { $0 <= own.minX }.max() ?? -.infinity
        return max(0, min(own.minX + size.width + gap - right, own.minX - left - gap))
    }

    func frame(_ node: StudioNode) -> CGRect {
        CGRect(origin: origin(node), size: sizes[node] ?? CGSize(width: estimatedWidth(node), height: 140))
    }

    private func estimatedWidth(_ node: StudioNode) -> CGFloat {
        switch node {
        case .source: return 244
        case .pool: return BudgetCanvasCard.closedWidth
        case let .item(id):
            guard let entry = layout.items.first(where: { $0.id == id }) else { return 348 }
            let columns = entry.presentation == .columns ? max(1, entry.columns.count) : 1
            let widths = entry.columns.prefix(columns).reduce(0.0) { $0 + max(240, $1.width) }
            let ghost = entry.presentation == .columns ? MenuItemCanvasCard.ghostSpace : 0
            return CGFloat(widths) + CGFloat(columns - 1) * 12 + ghost + 28
        case let .hover(id):
            return CGFloat(max(240, layout.hoverPanels.first { $0.id == id }?.width ?? 300)) + 28
        }
    }

    /// Fixed distance from the top of each card to the center of its input and output dots, shared
    /// by the cards' `CanvasPort`s and the ends of the wires: the middle of the card's header.
    static func portY(_ node: StudioNode) -> CGFloat { 30 }

    func outputPort(_ node: StudioNode) -> CGPoint {
        let frame = frame(node)
        return CGPoint(x: frame.maxX, y: frame.minY + Self.portY(node))
    }

    func inputPort(_ node: StudioNode) -> CGPoint {
        let origin = origin(node)
        return CGPoint(x: origin.x, y: origin.y + Self.portY(node))
    }

    /// Where a selectable box sits. A block or wire is no box of its own.
    func frame(of target: StudioSelection) -> CGRect? {
        switch target {
        case let .area(id): layout.canvas.areas.first { $0.id == id }.map(Self.frame)
        case let .note(id): layout.canvas.notes.first { $0.id == id }.map(Self.frame)
        default: target.node.flatMap { nodes.contains($0) ? frame($0) : nil }
        }
    }

    /// The frame of the topmost box, note or area at a world point.
    func box(at point: CGPoint) -> CGRect? {
        layout.canvas.notes.map(Self.frame).last { $0.contains(point) }
            ?? nodes.map(frame).last { $0.contains(point) }
            ?? layout.canvas.areas.map(Self.frame).last { $0.contains(point) }
    }

    /// The rectangle around everything on the canvas, or zero when it is empty.
    var bounds: CGRect {
        let frames = nodes.map(frame) + layout.canvas.areas.map(Self.frame) + layout.canvas.notes.map(Self.frame)
        return frames.dropFirst().reduce(frames.first ?? .zero) { $0.union($1) }
    }

    /// The top left of the open editor, or nil when the selection opens none: beside the box it
    /// edits (or that holds the block it edits), on the side where it covers least, or under the
    /// middle of a wire.
    func editorSpot(for selection: StudioSelection?, wires: [StudioLink], width: CGFloat) -> CGPoint? {
        func beside(_ node: StudioNode) -> CGPoint {
            let box = frame(node)
            let others = nodes.filter { $0 != node }.map(frame)
            /// By about how tall an editor is, so it stays on its side while it grows and shrinks.
            func covered(_ x: CGFloat) -> CGFloat {
                let spot = CGRect(x: x, y: box.minY, width: width, height: width * 1.4)
                return others.reduce(0) { $0 + $1.intersection(spot).area }
            }
            let right = box.maxX + 18, left = box.minX - 18 - width
            return CGPoint(x: covered(left) < covered(right) ? left : right, y: box.minY)
        }
        switch selection {
        case let .pool(id): return budgets.budget(id) == nil ? beside(.pool(id)) : nil
        case let .block(id):
            switch layout.locateAnywhere(id)?.target {
            case let .menuBar(itemID)?, let .column(itemID, _)?: return beside(.item(itemID))
            case let .hover(panelID)?: return beside(.hover(panelID))
            case nil: return nil
            }
        case let .link(id):
            return wires.first { $0.id == id }.map { link in
                // Under the whole wire, so it can still be followed from end to end.
                let route = route(link)
                return CGPoint(x: route.middle.x - width / 2, y: route.line.boundingBoxOfPath.maxY + 18)
            }
        case .area, .note, nil: return nil
        case .source, .menuItem, .hoverPanel: return selection?.node.map(beside)
        }
    }

    /// Drawn spots of the nodes a drag moves that were never placed.
    func unsavedSpots(movedBy kind: CanvasOrganizerDrag.Kind) -> [String: CanvasPoint] {
        switch kind {
        case let .moveNode(node):
            return layout.canvas[node] == nil ? [node.id: position(node)] : [:]
        case let .moveArea(id):
            return unsavedSpots(movedBy: .moveGroup(CanvasGroup(areas: [id])))
        case let .moveGroup(group):
            let drawn = Dictionary(nodes.map { ($0.id, position($0)) }) { first, _ in first }
            return layout.canvas.unsavedSpots(carriedBy: group, drawn: drawn)
        case .resizeArea, .moveNote:
            return [:]
        }
    }

    private static func frame(_ area: CanvasArea) -> CGRect {
        CGRect(x: area.x, y: area.y, width: area.width, height: area.height)
    }

    private static func frame(_ note: CanvasNote) -> CGRect {
        CGRect(x: note.x, y: note.y, width: note.width, height: CanvasNoteView.estimatedHeight)
    }
}

private extension CGRect {
    /// Nothing for rectangles that do not meet.
    var area: CGFloat { isNull ? 0 : width * height }
}
