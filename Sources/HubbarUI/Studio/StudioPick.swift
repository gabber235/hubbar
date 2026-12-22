import CoreGraphics
import HubbarCore

/// What is picked on the canvas: nothing, one thing or several. One picked thing can also be open,
/// with its editor beside it. The arrows go from one to the next without opening each on the way.
struct StudioPick: Equatable {
    private(set) var items: [StudioSelection] = []
    private(set) var isOpen = false

    static let nothing = StudioPick()

    static func open(_ item: StudioSelection) -> StudioPick { StudioPick(items: [item], isOpen: true) }
    static func one(_ item: StudioSelection) -> StudioPick { StudioPick(items: [item]) }
    static func several(_ items: [StudioSelection]) -> StudioPick { StudioPick(items: items) }

    /// The thing whose editor is open.
    var opened: StudioSelection? { isOpen ? items.first : nil }
    /// The thing the keyboard goes on from: the last one picked.
    var lead: StudioSelection? { items.last }
    var isEmpty: Bool { items.isEmpty }
    var isSeveral: Bool { items.count > 1 }

    func contains(_ item: StudioSelection) -> Bool { items.contains(item) }

    /// Picks one more, or lets go of it. A block, a wire and a box do not go together: boxes and
    /// blocks are moved and copied in different ways.
    func toggling(_ item: StudioSelection) -> StudioPick {
        if items.contains(item) { return StudioPick(items: items.filter { $0 != item }) }
        return StudioPick(items: items.filter { $0.isBox == item.isBox && item.isBox } + [item])
    }

    /// Only what is still there, still open if it was.
    func keeping(_ exists: (StudioSelection) -> Bool) -> StudioPick {
        let kept = items.filter(exists)
        return StudioPick(items: kept, isOpen: isOpen && !kept.isEmpty)
    }
}

extension StudioSelection {
    /// Whether it lies on the canvas by itself: a card, an area or a note.
    var isBox: Bool {
        switch self {
        case .source, .pool, .menuItem, .hoverPanel, .area, .note: true
        case .block, .link: false
        }
    }

    init(_ node: StudioNode) {
        self = switch node {
        case let .source(id): .source(id)
        case let .pool(id): .pool(id)
        case let .item(id): .menuItem(id)
        case let .hover(id): .hoverPanel(id)
        }
    }
}

/// Which way the arrows go.
enum StudioDirection: CaseIterable {
    case up, down, left, right

    var step: CanvasPoint {
        switch self {
        case .up: CanvasPoint(x: 0, y: -1)
        case .down: CanvasPoint(x: 0, y: 1)
        case .left: CanvasPoint(x: -1, y: 0)
        case .right: CanvasPoint(x: 1, y: 0)
        }
    }

    /// The nearest frame this way from `start`: one that lies ahead, where straight ahead counts
    /// for more than aside. Nil at the edge.
    func next<ID: Hashable>(from start: CGRect, in frames: [(id: ID, frame: CGRect)]) -> ID? {
        /// The frame turned so that this way is to the right.
        func turned(_ frame: CGRect) -> CGRect {
            switch self {
            case .right: frame
            case .left: CGRect(x: -frame.maxX, y: frame.minY, width: frame.width, height: frame.height)
            case .down: CGRect(x: frame.minY, y: frame.minX, width: frame.height, height: frame.width)
            case .up: CGRect(x: -frame.maxY, y: frame.minX, width: frame.height, height: frame.width)
            }
        }
        let from = turned(start)
        let ahead = frames.compactMap { id, frame -> (id: ID, cost: CGFloat)? in
            let to = turned(frame)
            // It has to start past our middle, or lie more that way than aside: what is under this one
            // and sticks out a little is not to its right.
            guard to.midX > from.midX + 1, to.minX >= from.midX || to.midX - from.midX > abs(to.midY - from.midY) else { return nil }
            let gap = max(0, to.minX - from.maxX)
            let aside = max(0, max(to.minY - from.maxY, from.minY - to.maxY))
            return (id, gap + aside * 2 + abs(to.midY - from.midY) * 0.2)
        }
        return ahead.min { $0.cost < $1.cost }?.id
    }
}

extension CanvasGroup {
    /// What moves when `items` do.
    init(_ items: [StudioSelection]) {
        self.init()
        for item in items {
            switch item {
            case let .area(id): areas.insert(id)
            case let .note(id): notes.insert(id)
            default: if let node = item.node { nodes.insert(node.id) }
            }
        }
    }
}

extension StudioScene {
    /// Everything on the canvas the arrows go to, with where it is. An area counts as its title:
    /// what lies in it is reached on its own.
    var stops: [(id: StudioSelection, frame: CGRect)] {
        nodes.map { (StudioSelection($0), frame($0)) }
            + layout.canvas.notes.compactMap { note in frame(of: .note(note.id)).map { (.note(note.id), $0) } }
            + layout.canvas.areas.map { (.area($0.id), CGRect(x: $0.x + 16, y: $0.y - 14, width: 160, height: 28)) }
    }

    /// Everything on the canvas that lies whole or in part in `rectangle`. An area has to lie in it
    /// whole, or a box drawn inside one would pick it too.
    func boxes(in rectangle: CGRect) -> [StudioSelection] {
        nodes.filter { frame($0).intersects(rectangle) }.map(StudioSelection.init)
            + layout.canvas.notes.filter { frame(of: .note($0.id))?.intersects(rectangle) == true }.map { .note($0.id) }
            + layout.canvas.areas.filter { frame(of: .area($0.id)).map(rectangle.contains) == true }.map { .area($0.id) }
    }

    /// The box that holds a block, a wire's start, or the box itself.
    func box(of item: StudioSelection) -> StudioSelection? {
        guard case let .block(id) = item else { return item.isBox ? item : nil }
        switch layout.locateAnywhere(id)?.target {
        case let .menuBar(itemID)?, let .column(itemID, _)?: return .menuItem(itemID)
        case let .hover(panelID)?: return .hoverPanel(panelID)
        case nil: return nil
        }
    }

    /// The blocks of a card in reading order: its strip, then column by column.
    func blocks(of box: StudioSelection) -> [String] {
        switch box {
        case let .menuItem(id):
            guard let item = layout.items.first(where: { $0.id == id }) else { return [] }
            return (item.menuBar + item.columns.flatMap(\.blocks)).map(\.id)
        case let .hoverPanel(id): return layout.hoverPanels.first { $0.id == id }?.blocks.map(\.id) ?? []
        default: return []
        }
    }

    func exists(_ item: StudioSelection, wires: [StudioLink]) -> Bool {
        switch item {
        case let .block(id): layout.locateAnywhere(id) != nil
        case let .link(id): wires.contains { $0.id == id }
        default: frame(of: item) != nil
        }
    }

    /// The rectangle around `items`.
    func bounds(of items: [StudioSelection]) -> CGRect? {
        let frames = items.compactMap(frame(of:))
        return frames.dropFirst().reduce(frames.first) { $0?.union($1) }
    }

    /// The name a person gave it, or what it is.
    @MainActor func name(of item: StudioSelection) -> String {
        switch item {
        case let .source(id): content.sources.first { $0.id == id }?.displayName ?? "Source"
        case let .pool(id): pools.first { $0.id == id }?.name ?? "Budget"
        case let .menuItem(id): layout.items.first { $0.id == id }?.name ?? "Menu bar item"
        case let .hoverPanel(id): layout.hoverPanels.first { $0.id == id }?.name ?? "Hover panel"
        case let .area(id): layout.canvas.areas.first { $0.id == id }.map { $0.title.isEmpty ? "Area" : $0.title } ?? "Area"
        case let .note(id): layout.canvas.notes.first { $0.id == id }.map { $0.title.isEmpty ? "Note" : $0.title } ?? "Note"
        case let .block(id): layout.block(id)?.face.title ?? "Block"
        case .link: "Wire"
        }
    }
}
