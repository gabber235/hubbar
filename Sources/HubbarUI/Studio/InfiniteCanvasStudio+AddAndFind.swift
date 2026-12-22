import HubbarCore
import SwiftUI

/// The one Add menu, Find or do anything, and going to a box: what makes each kind of thing, the
/// commands the palette offers, and the camera moves that bring a box into view.
extension InfiniteCanvasStudio {
    func toggleAddMenu() {
        withAnimation(.snappy(duration: 0.2)) {
            commandsOpen = false
            addMenuPlace = addMenuPlace == nil ? .toolbar : nil
            addMenuPage = .everything
        }
        if addMenuPlace != nil { KeyboardReach.enter(addMenuPage.firstRow, in: keeper.window) }
    }

    /// Opens the Add menu on the kinds of one thing, for what says that thing is missing.
    func openAddMenu(on page: StudioAddMenu.Page) {
        editor.notice = nil
        closePalette()
        // Closed first, so it opens on that page even when it stood open on another.
        closeAddMenu()
        withAnimation(.snappy(duration: 0.2)) {
            commandsOpen = false
            addMenuPage = page
            addMenuPlace = .toolbar
        }
        KeyboardReach.enter(page.firstRow, in: keeper.window)
    }

    /// A right click on empty canvas: the Add menu opens at the pointer, for that spot.
    func openAddMenu(at click: CGPoint) {
        withAnimation(.snappy(duration: 0.2)) {
            commandsOpen = false
            addMenuPage = .everything
            addMenuPlace = .spot(StudioAddSpot(click: click, viewport: camera.viewport))
        }
    }

    func closeAddMenu() {
        addMenuPlace = nil
    }

    /// The one Add menu, for the clicked spot when a right click opened it.
    func addMenuPanel(for spot: StudioAddSpot?) -> some View {
        StudioAddMenu(
            add: { add($0, at: spot?.world) },
            addSource: { choice in
                closeAddMenu()
                addSource(choice.kind, at: spot?.world)
            },
            addItem: { choice in
                closeAddMenu()
                addItem(choice, at: spot?.world ?? visibleCenter)
            },
            onCanvas: spot == nil ? [] : [
                StudioAction(title: "Paste", symbol: "doc.on.clipboard", shortcut: .paste, enabled: copies != nil, run: paste),
                StudioAction(title: "Pick everything", symbol: "checkmark.rectangle.stack", shortcut: .pickAll) { pick = .several(scene.stops.map(\.id)) },
                StudioAction(title: "Arrange", symbol: "rectangle.3.group", shortcut: .arrange, run: arrange),
                StudioAction(title: "Show everything", symbol: "arrow.up.left.and.arrow.down.right", shortcut: .everything, run: showEverything),
            ],
            close: closeAddMenu,
            page: addMenuPage
        )
        .environment(\.keyboardReach, true)
        .transition(.opacity)
    }

    func toggleCommands() {
        withAnimation(.snappy(duration: 0.2)) {
            closeAddMenu()
            commandsOpen.toggle()
        }
        if commandsOpen { keeper.keep() }
    }

    /// Makes one thing of `kind` and selects it. A block opens the block library instead, since
    /// a block needs a place to go. A box gets its top left at `spot` and an area or note its
    /// middle. The spot is where a right click on the canvas was, or else the middle of what the
    /// canvas shows (the toolbar, Command N, Find), so a new thing is always in view.
    func add(_ kind: StudioAddKind, at clicked: CanvasPoint? = nil) {
        closeAddMenu()
        let spot = clicked ?? visibleCenter
        switch kind {
        case .source:
            addSource(.cliProxy, at: spot)
        case .budget:
            let id = "pool-\(UUID().uuidString.prefix(6).lowercased())"
            let newBudget = Config.Budget(id: id, name: "New budget", steps: [.accounts([])])
            editor.notice = actions.replaceBudgets?(document.budgets + [newBudget])
            if editor.notice == nil { place(.pool(id), at: spot) }
            selection = .pool(id)
        case .menuBarItem:
            addItem(.budgets, at: spot)
        case .hoverPanel:
            let id = layout.addHoverPanel(
                name: "Hover \(layout.hoverPanels.count + 1)",
                trigger: .pool,
                blocks: [Block(.name, width: .wide), Block(.today, width: .wide)]
            )
            place(.hover(id), at: spot)
            selection = .hoverPanel(id)
        case .block:
            closePalette()
            withAnimation(.snappy(duration: 0.2)) { palettePlace = .toolbar }
            KeyboardReach.enter(.name, in: keeper.window)
        case .area:
            var id = ""
            editCanvas { id = $0.addArea(centeredOn: spot) }
            write(in: .area(id))
        case .note:
            var id = ""
            editCanvas { id = $0.addNote(centeredOn: spot) }
            write(in: .note(id))
        }
    }

    /// Makes a menu bar item with a useful strip and menu about what was chosen, and selects it.
    func addItem(_ choice: StudioItemChoice, at spot: CanvasPoint) {
        let blocks = choice.start?.blocks() ?? (menuBar: [], menu: [])
        let name = choice == .machines || choice == .credits ? choice.title : "Item \(layout.items.count + 1)"
        let id = layout.addMenuBarItem(name: name, menuBar: blocks.menuBar, blocks: blocks.menu)
        place(.item(id), at: spot)
        selection = .menuItem(id)
    }

    /// Puts a new box's top left at `spot`.
    func place(_ node: StudioNode, at spot: CanvasPoint) {
        layout.canvas[node] = spot
    }

    /// Tidies every box and brings them all into view.
    func arrange() {
        let scene = scene
        let arranged = StudioGraph.arrangedPositions(
            sources: scene.content.sources,
            pools: scene.pools,
            budgets: document.budgets,
            items: layout.items,
            hoverPanels: layout.hoverPanels,
            links: links(in: layout),
            nodeSizes: scene.sizes
        )
        var canvas = layout.canvas
        canvas.replacePositions(with: arranged.positions)
        if canvas != layout.canvas {
            editor.separateNextChange(saying: "Arranged \(arranged.positions.count) boxes")
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { layout.canvas = canvas }
        } else {
            editor.say("Already arranged")
        }
        camera.fit(arranged.bounds)
    }

    func showEverything() {
        camera.fit(scene.bounds)
    }

    /// The world point at the middle of what the canvas shows, where new things go.
    var visibleCenter: CanvasPoint {
        camera.viewport.worldPoint(for: camera.center)
    }

    /// Brings the selected box (or the box that holds the selected block) close.
    func showSelection() {
        let scene = scene
        if let frame = scene.bounds(of: pick.items.compactMap(scene.box(of:))) { camera.fit(frame, closest: 1) }
    }

    /// A two finger double tap: the box under it comes close, and a second one shows everything
    /// again, as does one on the bare canvas.
    func smartZoom(at point: CGPoint) {
        let world = camera.viewport.worldPoint(for: point)
        let scene = scene
        guard let frame = scene.box(at: CGPoint(x: world.x, y: world.y)) else { return camera.fit(scene.bounds) }
        let close = CanvasViewport.fit(bounds: frame, in: camera.room, closest: 1)
        if CanvasViewsStrip.same(close.camera, camera.destination.camera) { camera.fit(scene.bounds) } else { camera.fly(to: close) }
    }

    /// The menu bar item being edited, itself or through one of its blocks.
    var selectedItemID: String? {
        if case let .menuItem(id)? = pick.lead.flatMap(scene.box(of:)) { id } else { nil }
    }

    /// Selects a box and slides the camera so the box sits in the middle of the canvas.
    func goTo(_ target: StudioSelection) {
        selection = target
        if let frame = scene.frame(of: target) { camera.fly(to: camera.destination.centered(on: frame, in: camera.room)) }
    }

    /// Everything Find or do anything offers: each box and saved view to go to, each kind to add,
    /// and the studio's own actions.
    var commands: [StudioCommand] {
        let scene = scene
        var found = pickedCommands
        func goTo(_ id: String, _ title: String, _ detail: String, _ symbol: String, _ target: StudioSelection) {
            found.append(StudioCommand(id: "go:\(id)", title: title, detail: detail, symbol: symbol, group: .goTo) {
                self.goTo(target)
            })
        }
        for source in scene.content.sources {
            goTo(StudioNode.source(source.id).id, source.displayName, source.kind.word, source.kind.symbol, .source(source.id))
        }
        for pool in scene.pools {
            goTo(StudioNode.pool(pool.id).id, pool.name, scene.budgets.budget(pool.id) == nil ? "Account" : "Budget", "square.stack.3d.up", .pool(pool.id))
        }
        for item in layout.items {
            goTo(StudioNode.item(item.id).id, item.name, "Menu bar item", "menubar.rectangle", .menuItem(item.id))
        }
        for panel in layout.hoverPanels {
            goTo(StudioNode.hover(panel.id).id, panel.name, "Hover panel", "rectangle.on.rectangle", .hoverPanel(panel.id))
        }
        for area in layout.canvas.areas {
            goTo("area:\(area.id)", area.title.isEmpty ? "Area" : area.title, "Area", "rectangle.dashed", .area(area.id))
        }
        for note in layout.canvas.notes {
            let firstLine = note.text.split(separator: "\n").first.map(String.init) ?? ""
            goTo("note:\(note.id)", firstLine.isEmpty ? "Empty note" : firstLine, "Note", "note.text", .note(note.id))
        }
        for view in layout.canvas.views {
            found.append(StudioCommand(id: "view:\(view.id)", title: view.name, detail: "Saved view", symbol: "eye", group: .goTo) {
                camera.fly(to: CanvasViewport(camera: view.camera))
            })
        }

        for kind in StudioAddKind.allCases where kind != .source && kind != .menuBarItem {
            found.append(StudioCommand(id: "add:\(kind.rawValue)", title: "Add \(kind == .area ? "an" : "a") \(kind.title.lowercased())", detail: kind.summary, symbol: kind.symbol, group: .add) {
                add(kind)
            })
        }
        for choice in StudioItemChoice.allCases {
            found.append(StudioCommand(id: "add-item:\(choice.rawValue)", title: "Add a menu bar item: \(choice.title)", detail: choice.summary, symbol: choice.symbol, group: .add) {
                addItem(choice, at: visibleCenter)
            })
        }
        for choice in StudioSourceChoice.allCases {
            found.append(StudioCommand(id: "add-source:\(choice.kind.rawValue)", title: "Add a source: \(choice.title)", detail: choice.summary, symbol: choice.symbol, group: .add) {
                addSource(choice.kind)
            })
        }

        func act(_ title: String, _ detail: String, _ symbol: String, _ shortcut: Shortcut?, quiet: Bool = false, _ run: @escaping () -> Void) {
            found.append(StudioCommand(id: "do:\(title)", title: title, detail: detail, symbol: symbol, group: .act, shortcut: shortcut, quiet: quiet, run: run))
        }
        act("Shortcuts", "Every key and what it does", "keyboard", .shortcuts) { shortcutsOpen = true }
        act("Refresh", "Read every source now", "arrow.clockwise", .refresh, refresh)
        act("Arrange", "Tidy every box", "rectangle.3.group", .arrange, arrange)
        act("Show everything", "Fit it all in view", "arrow.up.left.and.arrow.down.right", .everything, showEverything)
        act("Zoom to selection", "Bring what is picked close", "viewfinder", .selection, showSelection)
        act("Zoom to 100%", "Full size", "1.magnifyingglass", .fullSize) { camera.zoom(to: 1) }
        act("Zoom in", "Closer", "plus.magnifyingglass", .zoomIn) { camera.zoom(by: Self.zoomStep) }
        act("Zoom out", "Further away", "minus.magnifyingglass", .zoomOut) { camera.zoom(by: 1 / Self.zoomStep) }
        act("Save view", "Keep where the canvas looks now", "plus.rectangle.on.rectangle", nil, saveView)
        act("Pick everything", "Every box, area and note", "checkmark.rectangle.stack", .pickAll) { pick = .several(scene.stops.map(\.id)) }
        act("Undo", "Take the last step back", "arrow.uturn.backward", .undo, undoStep)
        act("Redo", "Do it again", "arrow.uturn.forward", .redo, redoStep)
        for view in layout.canvas.views {
            act("Rename view \(view.name)", "Saved view", "pencil", nil, quiet: true) { renamingView = view.id }
            act("Remove view \(view.name)", "Saved view", "trash", nil, quiet: true) { editCanvas { $0.removeView(view.id) } }
        }
        return found
    }

    /// What can be done to what is picked, first in Find. Colors and the like are lines of their own.
    private var pickedCommands: [StudioCommand] {
        let name = pick.isSeveral ? "\(pick.items.count) picked" : pick.lead.map(scene.name(of:)) ?? ""
        return actions(for: pick.items).flatMap(\.self).filter(\.enabled).flatMap { action in
            action.choices.isEmpty ? [action] : action.choices.map { choice in
                StudioAction(title: "\(action.title): \(choice.title)", symbol: action.symbol, run: choice.run)
            }
        }.map { action in
            StudioCommand(id: "picked:\(action.title)", title: action.title, detail: name, symbol: action.symbol, group: .picked, shortcut: action.shortcut, run: action.run)
        }
    }
}
