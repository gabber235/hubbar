import Foundation

/// The three surface roles blocks can occupy.
public enum Surface: String, CaseIterable, Sendable, Codable {
    case menuBar, menu, hover

    /// The kinds that make sense here. The menu bar draws only compact readings; a hover pop-up
    /// focuses on one subject so it skips top-level pool/account lists.
    public var kinds: [Block.Kind] {
        let stats: [Block.Kind] = [.pace, .perDay, .today, .spend, .models, .chance, .reset]
        return switch self {
        case .menuBar: [.name, .used, .outlook, .gauge] + stats + [.days, .pastDays]
        case .menu: [.outlook, .days, .pools, .used, .name, .gauge, .accounts] + stats + [.pastDays]
        case .hover: [.outlook, .days, .used, .name, .gauge] + stats + [.pastDays]
        }
    }

    /// All block kinds including machines and cloud credits, used by the unified studio.
    public var studioKinds: [Block.Kind] {
        switch self {
        case .menuBar:
            kinds + [.machineCPU, .machineMemory, .creditBalance]
        case .menu:
            kinds + [.machines, .machineCPU, .machineMemory, .machineProcesses, .credits, .creditBalance, .creditBurn, .creditBreakdown]
        case .hover:
            kinds + [.machineCPU, .machineMemory, .machineProcesses, .creditBalance, .creditBurn, .creditBreakdown]
        }
    }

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

/// Every change the layout editor and infinite canvas studio make, as plain operations on `Layout`.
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

    /// Where a block is across the primary item's surfaces (legacy single-item API).
    func locate(_ id: String) -> (surface: Surface, index: Int)? {
        for surface in Surface.allCases {
            if let index = self[surface].firstIndex(where: { $0.id == id }) { return (surface, index) }
        }
        return nil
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

    /// Adds a new block of `kind` at `index` (clamped), unless the surface does not take that kind.
    /// Returns the new block's id.
    @discardableResult
    mutating func insert(_ kind: Block.Kind, into surface: Surface, at index: Int) -> String? {
        guard surface.kinds.contains(kind) else { return nil }
        let block = Block(kind: kind, width: surface == .menuBar ? .compact : .regular)
        self[surface].insert(block, at: min(max(index, 0), self[surface].count))
        return block.id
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

    /// Inserts a new block of `kind` into any menu bar item, column, or hover panel.
    @discardableResult
    mutating func insert(_ kind: Block.Kind, into target: SurfaceTarget, at index: Int, subject: Block.Subject = .inUse) -> String? {
        guard targetExists(target), target.surface.studioKinds.contains(kind) else { return nil }
        let block = Block(kind: kind, subject: subject, width: target.surface == .menuBar ? .compact : .regular)
        var list = self[target]
        list.insert(block, at: min(max(index, 0), list.count))
        self[target] = list
        return block.id
    }

    /// Moves a block to `index` on `surface` (legacy single-item API).
    mutating func move(_ id: String, to surface: Surface, at index: Int) {
        guard let from = locate(id) else { return }
        let block = self[from.surface][from.index]
        guard surface.kinds.contains(block.kind) else { return }
        self[from.surface].remove(at: from.index)
        var target = index
        if from.surface == surface, from.index < index { target -= 1 }
        self[surface].insert(block, at: min(max(target, 0), self[surface].count))
    }

    /// Moves a block across any menu bar items, columns, or hover panels.
    mutating func move(_ id: String, to target: SurfaceTarget, at index: Int) {
        guard let from = locateAnywhere(id) else { return }
        let block = self[from.target][from.index]
        guard target.surface.studioKinds.contains(block.kind) else { return }
        var sourceList = self[from.target]
        sourceList.remove(at: from.index)
        self[from.target] = sourceList

        var destIndex = index
        if from.target == target, from.index < index { destIndex -= 1 }
        var destList = self[target]
        destList.insert(block, at: min(max(destIndex, 0), destList.count))
        self[target] = destList
    }

    mutating func remove(_ id: String) {
        guard let at = locateAnywhere(id) else { return }
        var list = self[at.target]
        list.remove(at: at.index)
        self[at.target] = list
    }

    /// Replaces the block with the same id anywhere in the layout.
    mutating func update(_ block: Block) {
        guard let at = locateAnywhere(block.id) else { return }
        var list = self[at.target]
        list[at.index] = block
        self[at.target] = list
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
            presentation: presentation,
            defaultHoverID: hoverPanels.first?.id
        )
        items.append(entry)
        return id
    }

    /// Removes a menu bar item unless it is the last remaining one.
    mutating func removeMenuBarItem(_ id: String) {
        guard items.count > 1 else { return }
        items.removeAll { $0.id == id }
        canvas.positions.removeValue(forKey: "item:\(id)")
        canvas.wires.removeAll { $0.fromNode == "item:\(id)" || $0.toNode == "item:\(id)" }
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

    @discardableResult
    mutating func addHoverPanel(name: String, trigger: HoverPanelLayout.Trigger = .pool, blocks: [Block] = []) -> String {
        let id = "hover-\(UUID().uuidString.prefix(8).lowercased())"
        hoverPanels.append(HoverPanelLayout(id: id, name: name, trigger: trigger, width: 300, blocks: blocks))
        return id
    }

    mutating func removeHoverPanel(_ id: String) {
        hoverPanels.removeAll { $0.id == id }
        for index in items.indices where items[index].defaultHoverID == id {
            items[index].defaultHoverID = hoverPanels.first?.id
        }
        canvas.positions.removeValue(forKey: "hover:\(id)")
        canvas.wires.removeAll { $0.fromNode == "hover:\(id)" || $0.toNode == "hover:\(id)" }
    }

    // MARK: Canvas Wiring & Auto-Layout

    @discardableResult
    mutating func connectWire(fromNode: String, fromPort: String = "out", toNode: String, toPort: String = "in") -> CanvasWire? {
        guard fromNode != toNode else { return nil }
        if let existing = canvas.wires.first(where: { $0.fromNode == fromNode && $0.fromPort == fromPort && $0.toNode == toNode && $0.toPort == toPort }) {
            return existing
        }
        let wire = CanvasWire(fromNode: fromNode, fromPort: fromPort, toNode: toNode, toPort: toPort)
        canvas.wires.append(wire)
        return wire
    }

    mutating func removeWire(_ id: String) {
        canvas.wires.removeAll { $0.id == id }
    }

    /// Computes clean left-to-right column positions for Sources → Pools → Menu Bar Items → Hover Panels.
    mutating func autoArrange(sourceIDs: [String], poolIDs: [String]) {
        var positions: [String: CanvasPoint] = [:]
        for (i, id) in sourceIDs.enumerated() {
            positions["source:\(id)"] = CanvasPoint(x: 40, y: 40 + Double(i) * 140)
        }
        for (i, id) in poolIDs.enumerated() {
            positions["pool:\(id)"] = CanvasPoint(x: 344, y: 40 + Double(i) * 130)
        }
        var itemY = 40.0
        for item in items {
            positions["item:\(item.id)"] = CanvasPoint(x: 650, y: itemY)
            itemY += 540
        }
        let maxItemColumns = items.map { $0.presentation == .columns ? $0.columns.count : 1 }.max() ?? 1
        let hoverX = 650 + Double(maxItemColumns) * 355 + 75
        for (i, panel) in hoverPanels.enumerated() {
            positions["hover:\(panel.id)"] = CanvasPoint(x: hoverX, y: 40 + Double(i) * 440)
        }
        canvas.positions = positions
    }
}
