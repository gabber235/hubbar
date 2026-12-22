import AppKit
import HubbarCore
import SwiftUI

/// What each shortcut does, and how the pick goes from one thing to the next.
extension InfiniteCanvasStudio {
    func press(_ shortcut: Shortcut) {
        switch shortcut {
        case .goUp: go(.up)
        case .goDown: go(.down)
        case .goLeft: go(.left)
        case .goRight: go(.right)
        case .pickUp: go(.up, adding: true)
        case .pickDown: go(.down, adding: true)
        case .pickLeft: go(.left, adding: true)
        case .pickRight: go(.right, adding: true)
        case .moveUp: movePicked(.up)
        case .moveDown: movePicked(.down)
        case .moveLeft: movePicked(.left)
        case .moveRight: movePicked(.right)
        case .growUp: resizePicked(.up)
        case .growDown: resizePicked(.down)
        case .growLeft: resizePicked(.left)
        case .growRight: resizePicked(.right)
        case .stepIn: step(back: false)
        case .stepOut: step(back: true)
        case .pickAll: pickEverything()
        case .open: openPicked(renaming: false)
        case .rename: openPicked(renaming: true)
        case .close: stepBack()
        case .duplicate: duplicatePicked()
        case .copy: copyPicked()
        case .cut: cutPicked()
        case .paste: paste()
        case .delete: removePicked()
        case .link: startLinking()
        case .area: putInArea()
        case .add: toggleAddMenu()
        case .addBlock: addBlock()
        case .undo: undoStep()
        case .redo: redoStep()
        case .arrange: arrange()
        case .find: toggleCommands()
        case .shortcuts: shortcutsOpen.toggle()
        case .refresh: refresh()
        case .everything: showEverything()
        case .selection: showSelection()
        case .fullSize: camera.zoom(to: 1)
        case .zoomIn: camera.zoom(by: Self.zoomStep)
        case .zoomOut: camera.zoom(by: 1 / Self.zoomStep)
        case .menuUp, .menuDown, .menuPageLeft, .menuPageRight, .menuOpen, .menuClose, .menuStudio, .menuRefresh, .menuQuit: break
        }
    }

    private var window: NSWindow? { keeper.window }

    /// Whether a panel lies over the canvas and has the keyboard.
    var panelOpen: Bool { shortcutsOpen || commandsOpen || addMenuPlace != nil || palettePlace != nil }

    // MARK: Picking

    /// A click on something: it opens, or with Shift it is picked beside what already is.
    func click(_ item: StudioSelection) {
        editor.notice = nil
        if NSApp.currentEvent?.modifierFlags.contains(.shift) == true, item.isBox {
            pick = pick.toggling(item)
        } else if case .area = item {
            // An area holds other things and has little to edit, so a click only picks it.
            pick = .one(item)
        } else {
            selection = item
        }
    }

    /// Goes to the nearest thing that way: a block from a block, a box from a box.
    private func go(_ direction: StudioDirection, adding: Bool = false) {
        guard !panelOpen else { return }
        let scene = scene
        editor.notice = nil
        if case let .block(id)? = pick.lead, let box = scene.box(of: .block(id)) {
            guard !adding, let start = measures.blocks[id] else { return }
            let own = scene.blocks(of: box).compactMap { block in measures.blocks[block].map { (id: block, frame: $0) } }
            if let next = direction.next(from: start, in: own) { show(.one(.block(next))) }
            return
        }
        guard let lead = pick.lead, let start = scene.stops.first(where: { $0.id == lead })?.frame else { return pickNearest() }
        let ahead = adding ? scene.stops.filter { !pick.contains($0.id) } : scene.stops
        guard let next = direction.next(from: start, in: ahead) else { return }
        show(adding ? pick.toggling(next) : .one(next))
    }

    /// With nothing picked, the box nearest the top left of what the canvas shows.
    private func pickNearest() {
        let corner = camera.destination.worldPoint(for: .zero)
        let nearest = scene.stops.min {
            hypot($0.frame.minX - corner.x, $0.frame.minY - corner.y) < hypot($1.frame.minX - corner.x, $1.frame.minY - corner.y)
        }
        if let nearest { show(.one(nearest.id)) }
    }

    /// Tab: into the editor that is open, else into the card and through its blocks, else on to the
    /// next box.
    private func step(back: Bool) {
        if let window, KeyboardReach.holdsControl(in: window) || panelOpen || selection != nil || showsStart {
            return KeyboardReach.step(back: back, in: window)
        }
        guard let lead = pick.lead, !pick.isSeveral else { return pickNearest() }
        let scene = scene
        if let box = scene.box(of: lead) {
            let blocks = scene.blocks(of: box)
            if case let .block(id) = lead, let index = blocks.firstIndex(of: id) {
                let next = index + (back ? -1 : 1)
                return show(blocks.indices.contains(next) ? .one(.block(blocks[next])) : .one(box))
            }
            if !back, let first = blocks.first { return show(.one(.block(first))) }
        }
        let order = scene.stops.map(\.id)
        guard let index = order.firstIndex(of: lead) else { return pickNearest() }
        show(.one(order[(index + (back ? order.count - 1 : 1)) % order.count]))
    }

    /// Picks something with the keyboard, and brings it into view.
    func show(_ next: StudioPick) {
        pick = next
        guard let lead = next.lead else { return }
        let scene = scene
        if case let .block(id) = lead {
            activeTarget = layout.locateAnywhere(id)?.target
            // On a page that is not shown yet it has no place: then its card is what comes into view.
            if let frame = measures.blocks[id] { return camera.reveal(frame, margin: 40) }
        }
        if let frame = scene.box(of: lead).flatMap(scene.frame(of:)) { camera.reveal(frame, margin: 40) }
    }

    private func pickEverything() {
        guard !panelOpen else { return }
        if case let .block(id)? = pick.lead, let box = scene.box(of: .block(id)) { return pick = .one(box) }
        pick = .several(scene.stops.map(\.id))
    }

    /// A drag on the bare canvas with Shift held draws a box, and picks what it touches. False when
    /// the drag moves the canvas instead.
    func pickWithBox(from start: CGPoint, to point: CGPoint) -> Bool {
        guard drags.box != nil || (!camera.isPanning && NSApp.currentEvent?.modifierFlags.contains(.shift) == true) else { return drags.dropped }
        drags.drag(from: start, to: point) { [drags, scene] start, now in
            let box = CGRect(x: min(start.x, now.x), y: min(start.y, now.y), width: abs(now.x - start.x), height: abs(now.y - start.y))
            drags.box = box
            let touched = StudioPick.several(scene.boxes(in: box))
            if touched != pick { pick = touched }
        }
        return true
    }

    // MARK: Opening and closing

    /// Return: opens what is picked and hands its editor the keyboard. A box opens on its first
    /// control, and to be renamed on its name.
    func openPicked(renaming: Bool) {
        guard !panelOpen, let lead = pick.lead, !pick.isSeveral else { return }
        if selection != lead { selection = lead }
        // An area and a note are their own text field.
        let isText = switch lead {
        case .area, .note: true
        default: renaming
        }
        KeyboardReach.enter(isText ? .name : .firstControl, in: window)
    }

    /// Opens an area or a note just made, with the keyboard in its text.
    func write(in item: StudioSelection) {
        selection = item
        KeyboardReach.enter(.name, in: window)
    }

    /// Escape: one step back at a time. A drag in progress, then what lies over the canvas, then the
    /// open editor, then a block for its card, and at last the pick itself.
    func stepBack() {
        if drags.isDragging { return drags.drop() }
        let hadNotice = editor.notice != nil || editor.word != nil
        editor.notice = nil
        editor.hush()
        if shortcutsOpen { return shortcutsOpen = false }
        if commandsOpen { return commandsOpen = false }
        if addMenuPlace != nil { return closeAddMenu() }
        if palettePlace != nil { return closePalette() }
        if let opened = selection {
            if let window { KeyboardReach.leave(window) }
            return pick = .one(opened)
        }
        if case .block? = pick.lead, let box = pick.lead.flatMap(scene.box(of:)) { return pick = .one(box) }
        if pick.isEmpty, hadNotice { return }
        pick = .nothing
    }

    // MARK: Moving

    /// How far one press moves a box: the distance between two dots of the canvas.
    private static let nudge: Double = 24

    /// Option and an arrow: a block goes to the next place in its card, a box over the canvas.
    func movePicked(_ direction: StudioDirection) {
        guard !panelOpen, let lead = pick.lead else { return }
        if case let .block(id) = lead { return moveBlock(id, direction) }
        let scene = scene
        let kind = CanvasOrganizerDrag.Kind.moveGroup(CanvasGroup(pick.items))
        let delta = CanvasPoint(x: direction.step.x * Self.nudge, y: direction.step.y * Self.nudge)
        layout.canvas = CanvasOrganizerDrag(kind: kind, delta: delta, unsavedSpots: scene.unsavedSpots(movedBy: kind)).apply(to: layout.canvas)
        if let frame = self.scene.bounds(of: pick.items) { camera.reveal(frame, margin: 40) }
    }

    private func moveBlock(_ id: String, _ direction: StudioDirection) {
        guard let at = layout.locateAnywhere(id) else { return }
        let along = at.target.surface == .menuBar ? direction == .left || direction == .right : direction == .up || direction == .down
        let forward = direction == .down || direction == .right
        editor.separateNextChange()
        let before = layout
        if along {
            layout.move(id, to: at.target, at: forward ? at.index + 2 : max(0, at.index - 1))
        } else if case let .column(itemID, columnID) = at.target, let columns = layout.items.first(where: { $0.id == itemID })?.columns,
                  let index = columns.firstIndex(where: { $0.id == columnID }) {
            // Sideways it goes to the next column, and up from the first place to nothing.
            guard direction == .left || direction == .right, columns.indices.contains(index + (forward ? 1 : -1)) else { return }
            let target = SurfaceTarget.column(itemID: itemID, columnID: columns[index + (forward ? 1 : -1)].id)
            layout.move(id, to: target, at: at.index)
            activeTarget = target
        }
        if layout == before { editor.changeTogether() }
    }

    /// Option Shift and an arrow: makes a picked area larger or smaller.
    private func resizePicked(_ direction: StudioDirection) {
        guard case let .area(id)? = pick.lead, !pick.isSeveral else { return }
        layout.canvas = layout.canvas.resizingArea(id, by: CanvasPoint(x: direction.step.x * Self.nudge, y: direction.step.y * Self.nudge))
    }
}
