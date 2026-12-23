import Foundation
import HubbarCore

/// A copy of something on the canvas, kept to be put down again. Sources are never copied: two
/// sources reading the same hub would count every account twice.
enum StudioPiece: Equatable {
    case block(Block)
    case item(MenuBarEntry)
    case panel(HoverPanelLayout)
    case budget(Config.Budget)
    case area(CanvasArea)
    case note(CanvasNote)
}

/// Pieces with where each lay, so several keep their places among each other.
struct StudioCopies: Equatable {
    struct Part: Equatable {
        let piece: StudioPiece
        /// Where it lay; nothing for a block, which sits in a card.
        let spot: CanvasPoint?
    }

    var parts: [Part]
    var isBlocks: Bool { parts.contains { if case .block = $0.piece { true } else { false } } }

    init(parts: [Part]) { self.parts = parts }

    /// Copies of what can be copied among `items`.
    init(of items: [StudioSelection], in scene: StudioScene, budgets: [Config.Budget]) {
        parts = items.compactMap { item in
            let piece: StudioPiece? = switch item {
            case let .block(id): scene.layout.block(id).map(StudioPiece.block)
            case let .menuItem(id): scene.layout.items.first { $0.id == id }.map(StudioPiece.item)
            case let .hoverPanel(id): scene.layout.hoverPanels.first { $0.id == id }.map(StudioPiece.panel)
            case let .pool(id): budgets.budget(id).map(StudioPiece.budget)
            case let .area(id): scene.layout.canvas.areas.first { $0.id == id }.map(StudioPiece.area)
            case let .note(id): scene.layout.canvas.notes.first { $0.id == id }.map(StudioPiece.note)
            case .source, .link: nil
            }
            guard let piece else { return nil }
            return Part(piece: piece, spot: scene.frame(of: item).map { CanvasPoint(x: $0.minX, y: $0.minY) })
        }
    }

    /// The top left of them all.
    var corner: CanvasPoint? {
        let spots = parts.compactMap(\.spot)
        guard let first = spots.first else { return nil }
        return spots.dropFirst().reduce(first) { CanvasPoint(x: min($0.x, $1.x), y: min($0.y, $1.y)) }
    }

    /// `document` with a fresh copy of each, moved by `delta` from where it lay, and what they are
    /// now. A block goes to `spot`; one that cannot is left out.
    func put(into document: StudioDocument, movedBy delta: CanvasPoint, blocksAt spot: StudioBlockDrag.DropTarget?) -> (document: StudioDocument, made: [StudioSelection]) {
        var next = document, made: [StudioSelection] = [], index = spot?.index ?? 0
        for part in parts {
            let at = CanvasPoint(x: (part.spot?.x ?? 0) + delta.x, y: (part.spot?.y ?? 0) + delta.y)
            switch part.piece {
            case let .block(block):
                guard let spot, let id = next.layout.insert(block.fresh, into: spot.target, at: index) else { continue }
                index += 1
                made.append(.block(id))
            case let .item(item):
                var copy = item
                copy.id = "item-\(Self.newID)"
                copy.name = Self.copyName(item.name, among: next.layout.items.map(\.name))
                copy.menuBar = item.menuBar.map(\.fresh)
                copy.columns = item.columns.map { MenuColumn(id: "col-\(Self.newID)", title: $0.title, width: $0.width, blocks: $0.blocks.map(\.fresh)) }
                next.layout.items.append(copy)
                next.layout.canvas[.item(copy.id)] = at
                made.append(.menuItem(copy.id))
            case let .panel(panel):
                var copy = panel
                copy.id = "hover-\(Self.newID)"
                copy.name = Self.copyName(panel.name, among: next.layout.hoverPanels.map(\.name))
                copy.blocks = panel.blocks.map(\.fresh)
                next.layout.hoverPanels.append(copy)
                next.layout.canvas[.hover(copy.id)] = at
                made.append(.hoverPanel(copy.id))
            case let .budget(budget):
                // An account is in one budget, so the copy starts with the rest of the setup.
                var copy = budget
                copy.id = "pool-\(Self.newID)"
                copy.name = Self.copyName(budget.name, among: next.budgets.map(\.name))
                copy.steps = [.accounts([])]
                next.budgets.append(copy)
                next.layout.canvas[.pool(copy.id)] = at
                made.append(.pool(copy.id))
            case let .area(area):
                var copy = area
                copy.id = UUID().uuidString
                (copy.x, copy.y) = (at.x, at.y)
                next.layout.canvas.areas.append(copy)
                made.append(.area(copy.id))
            case let .note(note):
                var copy = note
                copy.id = UUID().uuidString
                (copy.x, copy.y) = (at.x, at.y)
                next.layout.canvas.notes.append(copy)
                made.append(.note(copy.id))
            }
        }
        return (next, made)
    }

    private static var newID: String { String(UUID().uuidString.prefix(8).lowercased()) }

    /// "Main copy", then "Main copy 2".
    static func copyName(_ name: String, among taken: [String]) -> String {
        let first = "\(name) copy"
        guard taken.contains(first) else { return first }
        return (2...).lazy.map { "\(first) \($0)" }.first { !taken.contains($0) } ?? first
    }
}

extension Block {
    /// The same block under an id of its own.
    var fresh: Block {
        var copy = self
        copy.id = UUID().uuidString
        return copy
    }
}
