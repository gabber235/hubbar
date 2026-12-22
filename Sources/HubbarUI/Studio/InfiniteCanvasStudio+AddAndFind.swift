import HubbarCore
import SwiftUI

/// The one Add menu, Find or do anything, and going to a box: what makes each kind of thing, the
/// commands the palette offers, and the camera moves that bring a box into view.
extension InfiniteCanvasStudio {
    func toggleAddMenu() {
        withAnimation(.snappy(duration: 0.2)) {
            commandsOpen = false
            addMenuPlace = addMenuPlace == nil ? .toolbar : nil
        }
    }

    /// A right click on empty canvas: the Add menu opens at the pointer, for that spot.
    func openAddMenu(at click: CGPoint) {
        withAnimation(.snappy(duration: 0.2)) {
            commandsOpen = false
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
            close: closeAddMenu
        )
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
        case .area:
            var id = ""
            editCanvas { id = $0.addArea(centeredOn: spot) }
            selection = .area(id)
        case .note:
            var id = ""
            editCanvas { id = $0.addNote(centeredOn: spot) }
            selection = .note(id)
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
            items: layout.items,
            hoverPanels: layout.hoverPanels,
            links: links(in: layout),
            nodeSizes: scene.sizes
        )
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
            layout.canvas.replacePositions(with: arranged.positions)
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
        let holder: StudioSelection? = if case let .block(id) = selection {
            switch layout.locateAnywhere(id)?.target {
            case let .menuBar(itemID)?, let .column(itemID, _)?: .menuItem(itemID)
            case let .hover(panelID)?: .hoverPanel(panelID)
            case nil: nil
            }
        } else { selection }
        if let frame = holder.flatMap(scene.frame(of:)) { camera.fit(frame, closest: 1) }
    }

    /// A two finger double tap: the box under it comes close, and a second one shows everything
    /// again, as does one on the bare canvas.
    func smartZoom(at point: CGPoint) {
        let world = camera.viewport.worldPoint(for: point)
        let scene = scene
        guard let frame = scene.box(at: CGPoint(x: world.x, y: world.y)) else { return camera.fit(scene.bounds) }
        let close = CanvasViewport.fit(bounds: frame, in: camera.size, closest: 1)
        if CanvasViewsStrip.same(close.camera, camera.destination.camera) { camera.fit(scene.bounds) } else { camera.fly(to: close) }
    }

    /// The menu bar item being edited, itself or through one of its blocks.
    var selectedItemID: String? {
        switch selection {
        case let .menuItem(id): id
        case let .block(id):
            switch layout.locateAnywhere(id)?.target {
            case let .menuBar(itemID)?, let .column(itemID, _)?: itemID
            default: nil
            }
        default: nil
        }
    }

    /// Selects a box and slides the camera so the box sits in the middle of the canvas.
    func goTo(_ target: StudioSelection) {
        selection = target
        if let frame = scene.frame(of: target) { camera.fly(to: camera.destination.centered(on: frame, in: camera.size)) }
    }

    /// Everything Find or do anything offers: each box and saved view to go to, each kind to add,
    /// and the studio's own actions.
    var commands: [StudioCommand] {
        let scene = scene
        var found: [StudioCommand] = []
        func goTo(_ id: String, _ title: String, _ detail: String, _ symbol: String, _ target: StudioSelection) {
            found.append(StudioCommand(id: "go:\(id)", title: title, detail: detail, symbol: symbol, group: .goTo) {
                self.goTo(target)
            })
        }
        for source in scene.content.sources {
            goTo(StudioNode.source(source.id).id, source.displayName, "Source", "server.rack", .source(source.id))
        }
        for pool in scene.pools {
            goTo(StudioNode.pool(pool.id).id, pool.name, "Budget", "square.stack.3d.up", .pool(pool.id))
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
            found.append(StudioCommand(id: "add:\(kind.rawValue)", title: "Add a \(kind.title.lowercased())", detail: kind.summary, symbol: kind.symbol, group: .add) {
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

        found += [
            StudioCommand(id: "do:arrange", title: "Arrange", detail: "Tidy every box left to right by what feeds what", symbol: "sparkles.rectangle.stack", group: .act) {
                arrange()
            },
            StudioCommand(id: "do:everything", title: "Show everything", detail: "Fit all boxes in view (Command 1)", symbol: "arrow.up.left.and.arrow.down.right", group: .act) {
                showEverything()
            },
            StudioCommand(id: "do:selection", title: "Zoom to selection", detail: "Bring the selected box close (Command 2)", symbol: "viewfinder", group: .act) { showSelection() },
            StudioCommand(id: "do:full-size", title: "Zoom to 100%", detail: "Show boxes at their full size (Command 0)", symbol: "1.magnifyingglass", group: .act) { camera.zoom(to: 1) },
            StudioCommand(id: "do:save-view", title: "Save view", detail: "Keep where the canvas looks now", symbol: "plus.rectangle.on.rectangle", group: .act) {
                saveView()
            },
            StudioCommand(id: "do:undo", title: "Undo", detail: "Take back the last change", symbol: "arrow.uturn.backward", group: .act) { undoStep() },
            StudioCommand(id: "do:redo", title: "Redo", detail: "Make the change you took back again", symbol: "arrow.uturn.forward", group: .act) { redoStep() },
            StudioCommand(id: "do:zoom-in", title: "Zoom in", detail: "Look closer", symbol: "plus.magnifyingglass", group: .act) { camera.zoom(by: Self.zoomStep) },
            StudioCommand(id: "do:zoom-out", title: "Zoom out", detail: "See more", symbol: "minus.magnifyingglass", group: .act) { camera.zoom(by: 1 / Self.zoomStep) },
        ]
        return found
    }
}
