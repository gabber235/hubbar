import Foundation

/// The three places blocks go.
public enum Surface: String, CaseIterable, Sendable, Codable {
    case menuBar, menu, hover

    /// The kinds that make sense here. The menu bar draws only text, so it takes the short kinds;
    /// a hover pop-up is about one pool, so it skips the lists of every pool and account.
    public var kinds: [Block.Kind] {
        let stats: [Block.Kind] = [.pace, .perDay, .today, .spend, .models, .chance, .reset]
        return switch self {
        case .menuBar: [.name, .used, .outlook, .gauge] + stats + [.days, .pastDays]
        case .menu: [.outlook, .days, .pools, .used, .name, .gauge, .accounts] + stats + [.pastDays]
        case .hover: [.outlook, .days, .used, .name, .gauge] + stats + [.pastDays]
        }
    }

    /// Whether blocks here choose their pool; in a hover pop-up the hovered pool is the subject.
    public var choosesSubject: Bool { self != .hover }
}

/// Every change the settings editor makes, as plain operations on the layout.
public extension Layout {
    subscript(surface: Surface) -> [Block] {
        get {
            switch surface {
            case .menuBar: menuBar
            case .menu: menu
            case .hover: hover
            }
        }
        set {
            switch surface {
            case .menuBar: menuBar = newValue
            case .menu: menu = newValue
            case .hover: hover = newValue
            }
        }
    }

    /// Where a block is, if it is anywhere.
    func locate(_ id: String) -> (surface: Surface, index: Int)? {
        for surface in Surface.allCases {
            if let index = self[surface].firstIndex(where: { $0.id == id }) { return (surface, index) }
        }
        return nil
    }

    func block(_ id: String) -> Block? {
        locate(id).map { self[$0.surface][$0.index] }
    }

    /// Adds a new block of `kind` at `index` (clamped), unless the surface does not take that kind.
    /// Returns the new block's id.
    @discardableResult
    mutating func insert(_ kind: Block.Kind, into surface: Surface, at index: Int) -> String? {
        guard surface.kinds.contains(kind) else { return nil }
        let block = Block(kind: kind, width: surface == .menuBar ? .compact : .regular)
        self[surface].insert(block, at: min(max(index, 0), self[surface].count))
        return block.id
    }

    /// Moves a block to `index` on `surface`, where `index` counts positions before the move, the
    /// way a drop between two blocks names them. A surface that does not take the kind refuses it.
    mutating func move(_ id: String, to surface: Surface, at index: Int) {
        guard let from = locate(id) else { return }
        let block = self[from.surface][from.index]
        guard surface.kinds.contains(block.kind) else { return }
        self[from.surface].remove(at: from.index)
        var target = index
        if from.surface == surface, from.index < index { target -= 1 }
        self[surface].insert(block, at: min(max(target, 0), self[surface].count))
    }

    mutating func remove(_ id: String) {
        guard let at = locate(id) else { return }
        self[at.surface].remove(at: at.index)
    }

    /// Replaces the block with the same id.
    mutating func update(_ block: Block) {
        guard let at = locate(block.id) else { return }
        self[at.surface][at.index] = block
    }
}
