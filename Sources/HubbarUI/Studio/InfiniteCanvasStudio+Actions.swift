import AppKit
import HubbarCore
import SwiftUI

/// What can be done to what is picked, the same from the keyboard, a right click and Find.
extension InfiniteCanvasStudio {
    // MARK: Menus

    /// The menu of what lies at a point of the canvas view. It picks that thing first, unless it is
    /// one of several picked. Nil on the bare canvas and in an open editor, which have their own.
    func contextMenu(at click: CGPoint) -> NSMenu? {
        let point = drags.inWorld(click)
        guard let hit = hit(at: point) else { return nil }
        editor.notice = nil
        switch hit {
        case let .item(item):
            if !pick.contains(item) { pick = .one(item) }
            return StudioMenu.make(actions(for: pick.items))
        case let .column(itemID, columnID):
            pick = .one(.menuItem(itemID))
            activeTarget = .column(itemID: itemID, columnID: columnID)
            return StudioMenu.make(columnActions(itemID, columnID, at: point))
        }
    }

    private enum Hit { case item(StudioSelection), column(String, String) }

    private func hit(at point: CGPoint) -> Hit? {
        let scene = scene, wires = links(in: layout)
        if let selection {
            if let spot = scene.editorSpot(for: selection, wires: wires, width: measures.editor.width),
               CGRect(origin: spot, size: measures.editor).contains(point) { return nil }
            if case .pool = selection, scene.frame(of: selection)?.contains(point) == true { return nil }
            if case .note = selection, scene.frame(of: selection)?.contains(point) == true { return nil }
        }
        if let note = layout.canvas.notes.last(where: { scene.frame(of: .note($0.id))?.contains(point) == true }) { return .item(.note(note.id)) }
        if let node = scene.nodes.last(where: { scene.frame($0).contains(point) }) {
            let box = StudioSelection(node), own = Set(scene.blocks(of: box))
            if let block = measures.blocks.first(where: { own.contains($0.key) && $0.value.contains(point) })?.key { return .item(.block(block)) }
            for (target, frame) in measures.targets {
                guard case let .column(itemID, columnID) = target, box == .menuItem(itemID) else { continue }
                // The title of a column is the column too.
                let title = MenuItemCanvasCard.columnTitle
                if CGRect(x: frame.minX, y: frame.minY - title, width: frame.width, height: frame.height + title).contains(point) { return .column(itemID, columnID) }
            }
            return .item(box)
        }
        if let wire = wires.last(where: { scene.route($0).line.copy(strokingWithWidth: 16, lineCap: .round, lineJoin: .round, miterLimit: 10).contains(point) }) {
            return .item(.link(wire.id))
        }
        if let area = scene.stops.last(where: { if case .area = $0.id { $0.frame.contains(point) } else { false } }) { return .item(area.id) }
        return nil
    }

    /// Everything that can be done to `items`, in groups: open, change, copy, remove.
    func actions(for items: [StudioSelection]) -> [[StudioAction]] {
        guard let item = items.last else { return [] }
        let scene = scene
        let copyable = !StudioCopies(of: items, in: scene, budgets: document.budgets).parts.isEmpty
        let copying: [StudioAction] = copyable ? [
            StudioAction(title: "Duplicate", symbol: "plus.square.on.square", shortcut: .duplicate, run: duplicatePicked),
            StudioAction(title: "Copy", symbol: "doc.on.doc", shortcut: .copy, run: copyPicked),
            StudioAction(title: "Cut", symbol: "scissors", shortcut: .cut, run: cutPicked),
        ] : []
        let paste = StudioAction(title: "Paste", symbol: "doc.on.clipboard", shortcut: .paste, enabled: copies != nil, run: paste)
        let area = StudioAction(title: "Put in an area", symbol: "rectangle.dashed", shortcut: .area, run: putInArea)
        func remove(_ title: String = "Remove") -> [StudioAction] {
            [StudioAction(title: title, symbol: "trash", shortcut: .delete, mark: .danger, run: removePicked)]
        }
        if items.count > 1 { return [[area], copying, remove("Remove \(items.count)")] }

        let open = StudioAction(title: "Open", symbol: "slider.horizontal.3", shortcut: .open) { openPicked(renaming: false) }
        let rename = StudioAction(title: "Rename", symbol: "pencil", shortcut: .rename) { openPicked(renaming: true) }
        let link = StudioAction(title: "Link", symbol: "point.topleft.down.to.point.bottomright.curvepath", shortcut: .link, run: startLinking)
        let block = StudioAction(title: "Add a block", symbol: "square.grid.2x2", shortcut: .addBlock, run: addBlock)
        switch item {
        case let .source(id):
            let on = content.sources.first { $0.id == id }?.enabled == true
            return [
                [open, rename, link, area],
                [StudioAction(title: "Refresh", symbol: "arrow.clockwise", shortcut: .refresh, run: refresh),
                 StudioAction(title: on ? "Turn off" : "Turn on", symbol: "power") { turnSource(id, on: !on) }],
                remove(),
            ]
        case let .pool(id):
            // An account in no budget has no name of its own to change, and stays while it exists.
            guard document.budgets.budget(id) != nil else { return [[open, link, area]] }
            return [[open, rename, link, area], copying, remove()]
        case let .menuItem(id):
            let inColumns = layout.items.first { $0.id == id }?.presentation == .columns
            let edits = menuCardEdits(for: id)
            return [
                [open, rename, link, area],
                [block, StudioAction(title: "Add a column", symbol: "rectangle.split.3x1", run: edits.addColumn),
                 StudioAction(title: inColumns ? "Show as pages" : "Show as columns", symbol: "rectangle.on.rectangle.angled", run: edits.togglePresentation)],
                copying + [paste],
                remove(),
            ]
        case .hoverPanel: return [[open, rename, link, area], [block], copying + [paste], remove()]
        case let .block(id):
            let place = layout.locateAnywhere(id)?.target
            let upright = [
                StudioAction(title: "Move up", symbol: "arrow.up", shortcut: .moveUp) { movePicked(.up) },
                StudioAction(title: "Move down", symbol: "arrow.down", shortcut: .moveDown) { movePicked(.down) },
            ]
            let sideways = [
                StudioAction(title: "Move left", symbol: "arrow.left", shortcut: .moveLeft) { movePicked(.left) },
                StudioAction(title: "Move right", symbol: "arrow.right", shortcut: .moveRight) { movePicked(.right) },
            ]
            let moves = switch place {
            case .menuBar: sideways
            case .column: upright + sideways
            case .hover, nil: upright
            }
            return [
                [open],
                moves,
                copying + [paste],
                remove(),
            ]
        case .link: return [[open], [StudioAction(title: "Unlink", symbol: "scissors", shortcut: .delete, mark: .danger, run: removePicked)]]
        case let .area(id):
            let tint = layout.canvas.areas.first { $0.id == id }?.tint
            let colors = CanvasTint.allCases.map { color in
                StudioAction(title: color.rawValue.capitalized, mark: color == tint ? .chosen : .plain) { editCanvas { $0.setTint(color, ofArea: id) } }
            }
            return [[rename, StudioAction(title: "Color", symbol: "paintpalette", choices: colors)], copying, remove()]
        case .note: return [[StudioAction(title: "Edit", symbol: "pencil", shortcut: .open) { openPicked(renaming: false) }, area], copying, remove()]
        }
    }

    private func columnActions(_ itemID: String, _ columnID: String, at point: CGPoint) -> [[StudioAction]] {
        let columns = layout.items.first { $0.id == itemID }?.columns ?? []
        let index = columns.firstIndex { $0.id == columnID } ?? 0
        let edits = menuCardEdits(for: itemID)
        return [
            [StudioAction(title: "Add a block", symbol: "square.grid.2x2", shortcut: .addBlock, run: addBlock),
             StudioAction(title: "Paste", symbol: "doc.on.clipboard", shortcut: .paste, enabled: copies?.isBlocks == true, run: paste)],
            [StudioAction(title: "Move left", symbol: "arrow.left", enabled: index > 0) { edits.moveColumn(columnID, -1) },
             StudioAction(title: "Move right", symbol: "arrow.right", enabled: index < columns.count - 1) { edits.moveColumn(columnID, 1) },
             StudioAction(title: "Add a column", symbol: "rectangle.split.3x1", run: edits.addColumn)],
            [StudioAction(title: "Remove column", symbol: "trash", mark: .danger, enabled: columns.count > 1) { edits.removeColumn(columnID) }],
        ]
    }

    // MARK: Sources

    /// Reads every source again, and says so: a source that still fails keeps its reason on its card.
    func refresh() {
        guard let refresh = actions.refresh else { return }
        refresh()
        editor.say("Reading every source")
    }

    private func turnSource(_ id: String, on: Bool) {
        guard var source = content.sources.first(where: { $0.id == id }) else { return }
        source.enabled = on
        editor.separateNextChange()
        if let problem = actions.upsertSource?(source, [:]) { editor.notice = problem }
    }

    /// Opens a source that fails, with the keyboard in the field that is most likely wrong.
    func fix(_ id: String) {
        selection = .source(id)
        let isKey = scene.content.troubles.first { $0.id == id }?.isAboutKey == true
        KeyboardReach.enter(isKey ? .key : .firstSetting, in: keeper.window)
    }

    // MARK: Copying

    func copyPicked() {
        let taken = StudioCopies(of: pick.items, in: scene, budgets: document.budgets)
        guard !taken.parts.isEmpty else { return refuseCopy() }
        copies = taken
        editor.say(taken.parts.count == 1 ? "Copied" : "Copied \(taken.parts.count)")
    }

    func cutPicked() {
        let taken = StudioCopies(of: pick.items, in: scene, budgets: document.budgets)
        guard taken.parts.count == pick.items.count, !pick.isEmpty else { return refuseCopy() }
        copies = taken
        removePicked()
    }

    private func refuseCopy() {
        if pick.items.contains(where: { if case .source = $0 { true } else { false } }) { editor.notice = "A source can't be copied. Its accounts would count twice." }
    }

    func duplicatePicked() {
        let taken = StudioCopies(of: pick.items, in: scene, budgets: document.budgets)
        guard !taken.parts.isEmpty else { return refuseCopy() }
        put(taken, movedBy: CanvasPoint(x: 32, y: 32))
    }

    func paste() {
        guard let copies else { return }
        guard let corner = copies.corner else { return put(copies, movedBy: CanvasPoint(x: 0, y: 0)) }
        let middle = visibleCenter
        // What was cut and what is still in view land beside where they lay; from elsewhere, here.
        let near = abs(corner.x - middle.x) * camera.viewport.zoom < camera.size.width / 2 && abs(corner.y - middle.y) * camera.viewport.zoom < camera.size.height / 2
        put(copies, movedBy: near ? CanvasPoint(x: 32, y: 32) : CanvasPoint(x: middle.x - corner.x, y: middle.y - corner.y))
    }

    private func put(_ copies: StudioCopies, movedBy delta: CanvasPoint) {
        let current = document
        let (next, made) = copies.put(into: current, movedBy: delta, blocksAt: blockSpot)
        guard !made.isEmpty else {
            editor.notice = copies.isBlocks ? "Pick a menu or a panel for it first." : nil
            return
        }
        guard editor.applyAlone(.success(next), over: current, write: write) != nil else { return }
        // Drawn first, so what is new has a place to come into view at.
        show(.several(made))
    }

    /// Where a pasted or new block goes: after the picked block, else at the end of the column last
    /// used in the picked card, else of its first.
    var blockSpot: StudioBlockDrag.DropTarget? {
        func end(_ target: SurfaceTarget) -> StudioBlockDrag.DropTarget { .init(target: target, index: layout[target].count) }
        switch pick.lead {
        case let .block(id)?:
            return layout.locateAnywhere(id).map { .init(target: $0.target, index: $0.index + 1) }
        case let .menuItem(id)?:
            switch activeTarget {
            case .menuBar(id)?, .column(id, _)?: if let activeTarget, layout.targetExists(activeTarget) { return end(activeTarget) }
            default: break
            }
            return layout.items.first { $0.id == id }?.columns.first.map { end(.column(itemID: id, columnID: $0.id)) }
        case let .hoverPanel(id)?: return end(.hover(panelID: id))
        default: return activeTarget.flatMap { layout.targetExists($0) ? end($0) : nil }
        }
    }

    /// Opens the block panel for the picked card or block, ready to be searched.
    func addBlock() {
        closeAddMenu()
        commandsOpen = false
        let spot = blockSpot
        // An open editor would lie under the panel, with a field of its own.
        if let opened = selection { pick = .one(opened) }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            if let spot, !pick.isEmpty {
                let frame = pick.lead.flatMap { if case let .block(id) = $0 { measures.blocks[id] } else { measures.targets[spot.target] } }
                let corner = drags.onScreen(CGPoint(x: frame?.minX ?? 0, y: frame?.maxY ?? 0))
                palettePlace = .plusLine(spot, anchor: CGPoint(x: corner.x, y: corner.y + Self.liveBarHeight))
            } else {
                palettePlace = .toolbar
            }
        }
        KeyboardReach.enter(.name, in: keeper.window)
    }

    // MARK: Areas and links

    /// Puts an area around what is picked, ready to be named.
    func putInArea() {
        let boxes = pick.items.filter(\.isBox)
        guard let around = scene.bounds(of: boxes) else { return }
        var id = ""
        editCanvas { id = $0.addArea(around: around.minX, around.minY, width: around.width, height: around.height) }
        write(in: .area(id))
    }

    /// Opens Find with only what the picked box can link to, and its links to take away.
    func startLinking() {
        guard let node = pick.lead.flatMap(scene.box(of:))?.node else { return }
        withAnimation(.snappy(duration: 0.2)) {
            closeAddMenu()
            linking = node
            commandsOpen = true
        }
        keeper.keep()
    }

    func linkCommands(for node: StudioNode) -> [StudioCommand] {
        let scene = scene, document = document, world = world
        let own = StudioCanvas.links(in: document, world: world).filter { $0.from == node || $0.to == node }
        func command(_ other: StudioNode, _ detail: String, _ symbol: String, _ group: StudioCommand.Group, _ run: @escaping () -> Void) -> StudioCommand {
            StudioCommand(id: "\(group.rawValue):\(other.id)", title: scene.name(of: StudioSelection(other)), detail: detail, symbol: symbol, group: group, run: run)
        }
        let linked = own.map { link in
            let other = link.from == node ? link.to : link.from
            return command(other, link.locked == nil ? "Linked. Return unlinks." : "Linked for good", link.locked == nil ? "checkmark" : "lock", .linked) {
                unlink(link)
            }
        }
        let joined = Set(own.flatMap { [$0.from, $0.to] })
        let free = scene.nodes.filter { $0 != node && !joined.contains($0) }.compactMap { other -> StudioCommand? in
            // A wire has a direction, but the person only says what belongs together.
            for (from, to) in [(node, other), (other, node)] {
                guard case let .success(next) = StudioCanvas.connect(from, to: to, in: document, world: world), next != document else { continue }
                return command(other, other.word, "link", .link) {
                    editor.separateNextChange(saying: "Linked \(scene.name(of: StudioSelection(from))) to \(scene.name(of: StudioSelection(to)))")
                    if apply(.success(next)) == nil { editor.changeTogether() }
                }
            }
            return nil
        }
        return linked + free
    }

    // MARK: Removing

    /// Removes everything picked as one step, and says why when something has to stay.
    func removePicked() {
        guard !pick.isEmpty, !panelOpen else { return }
        let current = document
        if case let .link(id)? = pick.lead {
            if let link = StudioCanvas.links(in: current, world: world).first(where: { $0.id == id }) { unlink(link) }
            return
        }
        var next = current, stays: String?, lastItem = false
        for item in pick.items {
            switch item {
            case let .source(id):
                next.sources.removeAll { $0.id == id }
                next.layout.canvas[.source(id)] = nil
            case let .pool(id):
                guard next.budgets.budget(id) != nil else {
                    stays = "An account stays as long as its source has it."
                    continue
                }
                next = next.with(budgets: next.budgets.deletingBudget(id), world: world)
            case let .menuItem(id):
                next.layout.removeMenuBarItem(id)
                if next.layout.items.contains(where: { $0.id == id }) { lastItem = true }
            case let .hoverPanel(id): next.layout.removeHoverPanel(id)
            case let .block(id): next.layout.remove(id)
            case let .area(id): next.layout.canvas.removeArea(id)
            case let .note(id): next.layout.canvas.removeNote(id)
            case .link: break
            }
        }
        if next != current {
            // After a block the next one is picked, so several can go one after the other.
            let following = blockAfterRemoval()
            guard editor.applyAlone(.success(next), over: current, write: write) != nil else { return }
            pick = following ?? .nothing
        }
        if lastItem {
            editor.refuse("hubbar needs one menu bar item. Add another first.", untilAdding: .menuBarItems)
        } else if let stays {
            editor.notice = stays
        }
    }

    private func blockAfterRemoval() -> StudioPick? {
        guard case let .block(id)? = pick.lead, let at = layout.locateAnywhere(id), let box = scene.box(of: .block(id)) else { return nil }
        let left = layout[at.target].map(\.id).filter { $0 != id }
        return left.isEmpty ? .one(box) : .one(.block(left[min(at.index, left.count - 1)]))
    }

}

extension StudioNode {
    /// What kind of box it is, in the words the studio uses.
    var word: String {
        switch self {
        case .source: "Source"
        case .pool: "Budget"
        case .item: "Menu bar item"
        case .hover: "Hover panel"
        }
    }
}
