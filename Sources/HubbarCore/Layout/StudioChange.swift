import Foundation

/// What one step in the studio did, in a few plain words, told from the document before and after.
/// So no step can go without a name, and undo says exactly what it takes back.
public struct StudioChange: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case removed, added, moved, changed }

    public let kind: Kind
    /// Such as "Removed Claude" or "Moved 3 boxes".
    public let words: String

    public init(from old: StudioDocument, to new: StudioDocument) {
        let before = Self.things(in: old), after = Self.things(in: new)
        func missing(_ all: [Thing], from others: [Thing]) -> [Thing] {
            let ids = Set(others.map(\.id))
            return all.filter { !ids.contains($0.id) }
        }
        let removed = missing(before.boxes, from: after.boxes), added = missing(after.boxes, from: before.boxes)
        let removedParts = missing(before.parts, from: after.parts), addedParts = missing(after.parts, from: before.parts)

        if !removed.isEmpty {
            self.init(.removed, "Removed", removed)
        } else if !added.isEmpty {
            self.init(.added, "Added", added)
        } else if !removedParts.isEmpty, addedParts.isEmpty {
            self.init(.removed, "Removed", removedParts)
        } else if !addedParts.isEmpty, removedParts.isEmpty {
            self.init(.added, "Added", addedParts)
        } else if let renamed = zip(after.boxes, before.boxes).first(where: { $0.id == $1.id && $0.name != $1.name })?.0 {
            self.init(kind: .changed, words: "Renamed \(renamed.name)")
        } else if old.budgets == new.budgets, old.sources == new.sources, old.layout.items == new.layout.items, old.layout.hoverPanels == new.layout.hoverPanels {
            self.init(canvasFrom: old.layout.canvas, to: new.layout.canvas, named: after.boxes)
        } else if let moved = Self.movedPart(from: old.layout, to: new.layout) {
            self.init(kind: .moved, words: "Moved \(moved)")
        } else {
            self.init(kind: .changed, words: "Changed \(Self.changedBox(from: old, to: new) ?? "the studio")")
        }
    }

    private init(kind: Kind, words: String) {
        self.kind = kind
        self.words = words
    }

    /// Several of one kind are counted; a mix is counted as things. What only came along (a block in
    /// a column that went) is not mentioned.
    private init(_ kind: Kind, _ verb: String, _ things: [Thing]) {
        let columns = things.filter { $0.sort == .column }
        let told = columns.isEmpty ? things : columns
        if told.count == 1 {
            self.init(kind: kind, words: "\(verb) \(told[0].name)")
        } else {
            let sorts = Set(told.map(\.sort))
            self.init(kind: kind, words: "\(verb) \(told.count) \(sorts.count == 1 ? told[0].sort.plural : "things")")
        }
    }

    private init(canvasFrom old: CanvasLayout, to new: CanvasLayout, named: [Thing]) {
        let nodes = new.positions.filter { old.positions[$0.key] != $0.value }.keys.map { "node:\($0)" }
        let areas = zip(new.areas, old.areas).filter { $0.x != $1.x || $0.y != $1.y }.map { "area:\($0.0.id)" }
        let notes = zip(new.notes, old.notes).filter { $0.x != $1.x || $0.y != $1.y }.map { "note:\($0.0.id)" }
        // An area moves what is in it: the area is what was moved.
        let moved = areas.isEmpty ? nodes + notes : areas
        if moved.count == 1, let name = named.first(where: { $0.id == moved[0] })?.name {
            self.init(kind: .moved, words: "Moved \(name)")
        } else if !moved.isEmpty {
            self.init(kind: .moved, words: "Moved \(moved.count) boxes")
        } else if let area = zip(new.areas, old.areas).first(where: { $0 != $1 })?.0 {
            self.init(kind: .changed, words: "Changed \(area.title.isEmpty ? "an area" : area.title)")
        } else {
            self.init(kind: .changed, words: new.notes != old.notes ? "Changed a note" : "Changed the canvas")
        }
    }

    // MARK: What there is

    private enum Sort {
        case source, budget, item, panel, area, note, view, column, block

        var plural: String {
            switch self {
            case .source: "sources"
            case .budget: "budgets"
            case .item: "menu bar items"
            case .panel: "hover panels"
            case .area: "areas"
            case .note: "notes"
            case .view: "views"
            case .column: "columns"
            case .block: "blocks"
            }
        }
    }

    private struct Thing {
        let id: String
        let sort: Sort
        let name: String
    }

    /// Boxes stand on their own; parts sit in one.
    private static func things(in document: StudioDocument) -> (boxes: [Thing], parts: [Thing]) {
        let layout = document.layout, canvas = layout.canvas
        var boxes = document.sources.map { Thing(id: "node:\(StudioNode.source($0.id).id)", sort: .source, name: $0.displayName) }
        boxes += document.budgets.map { Thing(id: "node:\(StudioNode.pool($0.id).id)", sort: .budget, name: $0.name) }
        boxes += layout.items.map { Thing(id: "node:\(StudioNode.item($0.id).id)", sort: .item, name: $0.name) }
        boxes += layout.hoverPanels.map { Thing(id: "node:\(StudioNode.hover($0.id).id)", sort: .panel, name: $0.name) }
        boxes += canvas.areas.map { Thing(id: "area:\($0.id)", sort: .area, name: $0.title.isEmpty ? "an area" : $0.title) }
        boxes += canvas.notes.map { Thing(id: "note:\($0.id)", sort: .note, name: "a note") }
        boxes += canvas.views.map { Thing(id: "view:\($0.id)", sort: .view, name: $0.name) }

        let columns = layout.items.flatMap(\.columns)
        var parts = columns.map { Thing(id: "column:\($0.id)", sort: .column, name: "a column") }
        let blocks = layout.items.flatMap(\.menuBar) + columns.flatMap(\.blocks) + layout.hoverPanels.flatMap(\.blocks)
        parts += blocks.map { Thing(id: "block:\($0.id)", sort: .block, name: "a block") }
        return (boxes, parts)
    }

    /// A block or column that is somewhere else now, when that is all that changed.
    private static func movedPart(from old: Layout, to new: Layout) -> String? {
        func order(_ layout: Layout) -> [String] { layout.items.flatMap { $0.columns.map(\.id) } }
        if order(old) != order(new) { return "a column" }
        func places(_ layout: Layout) -> [[String]] {
            layout.items.flatMap { [$0.menuBar.map(\.id)] + $0.columns.map { $0.blocks.map(\.id) } } + layout.hoverPanels.map { $0.blocks.map(\.id) }
        }
        return places(old) != places(new) ? "a block" : nil
    }

    private static func changedBox(from old: StudioDocument, to new: StudioDocument) -> String? {
        if old.sources != new.sources { return zip(new.sources, old.sources).first { $0 != $1 }?.0.displayName }
        if old.budgets != new.budgets { return zip(new.budgets, old.budgets).first { $0 != $1 }?.0.name }
        return zip(new.layout.items, old.layout.items).first { $0 != $1 }?.0.name
            ?? zip(new.layout.hoverPanels, old.layout.hoverPanels).first { $0 != $1 }?.0.name
    }
}
