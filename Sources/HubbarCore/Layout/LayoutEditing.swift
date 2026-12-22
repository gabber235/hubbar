import Foundation

/// The three surface roles blocks can occupy.
public enum Surface: String, CaseIterable, Sendable, Codable {
    case menuBar, menu, hover

    /// Whether blocks here choose their subject; in a hover pop-up the hovered row is the subject.
    public var choosesSubject: Bool { self != .hover }
}

/// Identifies one exact container inside a multi-item, multi-column, multi-hover layout.
public enum SurfaceTarget: Hashable, Sendable {
    case menuBar(itemID: String)
    case column(itemID: String, columnID: String)
    case hover(panelID: String)

    public var surface: Surface {
        switch self {
        case .menuBar: .menuBar
        case .column: .menu
        case .hover: .hover
        }
    }
}

/// Every change the studio makes, as plain operations on `Layout`.
public extension Layout {
    subscript(target: SurfaceTarget) -> [Block] {
        get {
            switch target {
            case let .menuBar(itemID):
                items.first(where: { $0.id == itemID })?.menuBar ?? []
            case let .column(itemID, columnID):
                items.first(where: { $0.id == itemID })?.columns.first(where: { $0.id == columnID })?.blocks ?? []
            case let .hover(panelID):
                hoverPanels.first(where: { $0.id == panelID })?.blocks ?? []
            }
        }
        set {
            switch target {
            case let .menuBar(itemID):
                if let i = items.firstIndex(where: { $0.id == itemID }) { items[i].menuBar = newValue }
            case let .column(itemID, columnID):
                if let i = items.firstIndex(where: { $0.id == itemID }),
                   let c = items[i].columns.firstIndex(where: { $0.id == columnID }) {
                    items[i].columns[c].blocks = newValue
                }
            case let .hover(panelID):
                if let h = hoverPanels.firstIndex(where: { $0.id == panelID }) { hoverPanels[h].blocks = newValue }
            }
        }
    }

    /// Where a block lives anywhere across all menu bar items, columns, and hover panels.
    func locateAnywhere(_ id: String) -> (target: SurfaceTarget, index: Int)? {
        for item in items {
            if let index = item.menuBar.firstIndex(where: { $0.id == id }) {
                return (.menuBar(itemID: item.id), index)
            }
            for column in item.columns {
                if let index = column.blocks.firstIndex(where: { $0.id == id }) {
                    return (.column(itemID: item.id, columnID: column.id), index)
                }
            }
        }
        for panel in hoverPanels {
            if let index = panel.blocks.firstIndex(where: { $0.id == id }) {
                return (.hover(panelID: panel.id), index)
            }
        }
        return nil
    }

    func block(_ id: String) -> Block? {
        locateAnywhere(id).map { self[$0.target][$0.index] }
    }

    /// Whether `target` currently exists in this layout.
    func targetExists(_ target: SurfaceTarget) -> Bool {
        switch target {
        case let .menuBar(itemID):
            items.contains { $0.id == itemID }
        case let .column(itemID, columnID):
            items.first { $0.id == itemID }?.columns.contains { $0.id == columnID } ?? false
        case let .hover(panelID):
            hoverPanels.contains { $0.id == panelID }
        }
    }

    /// Whether `target` can show `block`. Every block fits every menu bar and menu; a hover panel
    /// only takes what it can say about the rows it opens over.
    func takes(_ block: Block, at target: SurfaceTarget) -> Bool {
        guard case let .hover(panelID) = target else { return targetExists(target) }
        guard let panel = hoverPanels.first(where: { $0.id == panelID }) else { return false }
        return panel.trigger.topic == nil || panel.trigger.topic == block.subject.topic || panel.blocks.contains { $0.id == block.id }
    }

    /// Puts a new block at `index` (clamped). Returns its id, or nil when `target` cannot take it.
    @discardableResult
    mutating func insert(_ block: Block, into target: SurfaceTarget, at index: Int) -> String? {
        guard takes(block, at: target) else { return nil }
        self[target].insert(block, at: min(max(index, 0), self[target].count))
        return block.id
    }

    /// Moves a block to `index` in any menu bar item, column or hover panel; a position after the
    /// block's own counts it as still there.
    mutating func move(_ id: String, to target: SurfaceTarget, at index: Int) {
        guard let from = locateAnywhere(id) else { return }
        let block = self[from.target][from.index]
        guard takes(block, at: target) else { return }
        self[from.target].remove(at: from.index)
        insert(block, into: target, at: from.target == target && from.index < index ? index - 1 : index)
    }

    mutating func remove(_ id: String) {
        guard let at = locateAnywhere(id) else { return }
        self[at.target].remove(at: at.index)
    }

    /// Replaces the block with the same id anywhere in the layout.
    mutating func update(_ block: Block) {
        guard let at = locateAnywhere(block.id) else { return }
        self[at.target][at.index] = block
    }

    // MARK: Multi-Menu-Bar, Columns & Hover Panels

    @discardableResult
    mutating func addMenuBarItem(name: String, menuBar: [Block] = [], blocks: [Block] = [], presentation: MenuBarEntry.Presentation = .columns) -> String {
        let id = "item-\(UUID().uuidString.prefix(8).lowercased())"
        let entry = MenuBarEntry(
            id: id,
            name: name,
            menuBar: menuBar,
            columns: [MenuColumn(id: "\(id)-col-1", blocks: blocks)],
            presentation: presentation
        )
        items.append(entry)
        return id
    }

    /// Removes a menu bar item unless it is the last remaining one.
    mutating func removeMenuBarItem(_ id: String) {
        guard items.count > 1 else { return }
        items.removeAll { $0.id == id }
        canvas[.item(id)] = nil
    }

    @discardableResult
    mutating func addColumn(to itemID: String, title: String? = nil, width: Double = 320, blocks: [Block] = []) -> String? {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return nil }
        let colID = "col-\(UUID().uuidString.prefix(8).lowercased())"
        items[index].columns.append(MenuColumn(id: colID, title: title, width: width, blocks: blocks))
        return colID
    }

    mutating func removeColumn(_ columnID: String, from itemID: String) {
        guard let index = items.firstIndex(where: { $0.id == itemID }), items[index].columns.count > 1 else { return }
        items[index].columns.removeAll { $0.id == columnID }
    }

    /// Moves a column `offset` places left (negative) or right (positive), stopping at either end.
    mutating func moveColumn(_ columnID: String, in itemID: String, by offset: Int) {
        guard let item = items.firstIndex(where: { $0.id == itemID }),
              let from = items[item].columns.firstIndex(where: { $0.id == columnID }) else { return }
        let to = min(max(from + offset, 0), items[item].columns.count - 1)
        guard to != from else { return }
        let column = items[item].columns.remove(at: from)
        items[item].columns.insert(column, at: to)
    }

    @discardableResult
    mutating func addHoverPanel(name: String, trigger: HoverPanelLayout.Trigger = .pool, blocks: [Block] = []) -> String {
        let id = "hover-\(UUID().uuidString.prefix(8).lowercased())"
        hoverPanels.append(HoverPanelLayout(id: id, name: name, trigger: trigger, width: 300, blocks: blocks))
        return id
    }

    mutating func removeHoverPanel(_ id: String) {
        let trigger = hoverPanels.first { $0.id == id }?.trigger
        hoverPanels.removeAll { $0.id == id }
        for index in items.indices where items[index].defaultHoverID == id {
            items[index].defaultHoverID = hoverPanels.first { $0.trigger == trigger }?.id
        }
        canvas[.hover(id)] = nil
    }
}

public extension HoverPanelLayout {
    /// Opens the panel over other rows. Blocks that say nothing about those go, and a panel left
    /// empty starts with what such rows usually want.
    mutating func open(over trigger: Trigger) {
        self.trigger = trigger
        guard let topic = trigger.topic else { return }
        blocks.removeAll { $0.subject.topic != topic }
        guard blocks.isEmpty else { return }
        blocks = Self.startingBlocks(about: topic).map { block in
            var block = block
            block.id = UUID().uuidString
            return block
        }
    }
}
