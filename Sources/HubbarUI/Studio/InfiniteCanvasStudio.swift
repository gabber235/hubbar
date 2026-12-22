import HubbarCore
import SwiftUI

/// The unified infinite canvas studio: sources, budgets, menu bar items (with multi-column or
/// swipeable menus) and hover panels sit together on one pan and zoom canvas, connected by live
/// wires. Clicking a box opens its editor in place beside it, and blocks are dragged within or
/// between columns, menu bars and hover panels, or added from the Add block panel.
public struct InfiniteCanvasStudio: View {
    @Binding var layout: HubbarCore.Layout
    let content: MenuContent
    /// The budgets as the config holds them; wires between sources and pools edit these.
    let configuredBudgets: [Config.Budget]
    let actions: StudioActions
    @State var selection: StudioSelection?
    /// What is being dragged, and the camera it follows.
    @State var drags = StudioDrags()
    @State var measures = StudioMeasures()
    /// Wire edits, undo and the notice of a refused edit.
    @State var editor = StudioEditor()
    /// The surface last edited, where a click in the block library adds.
    @State var activeTarget: SurfaceTarget?
    /// Where the Add block panel is open over the canvas, if it is.
    @State var palettePlace: StudioBlockPalettePlace?
    /// Where the Add menu is open, if it is, and whether the Find or do anything palette is.
    @State var addMenuPlace: StudioAddMenuPlace?
    @State var commandsOpen = false
    /// Keeps what is typed right after Command K for Find.
    @State var keeper = KeyKeeper()
    /// Whether the person chose to start empty instead of from a starting point.
    @State var startDismissed = false
    /// Whether the canvas has its size on screen.
    @State private var measured = false
    /// This Mac's name, for the Machines starting point.
    let thisMac: String
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    public init(
        layout: Binding<HubbarCore.Layout>,
        content: MenuContent,
        configuredBudgets: [Config.Budget] = [],
        actions: StudioActions = .preview,
        selection: StudioSelection? = nil,
        activeTarget: SurfaceTarget? = nil,
        palettePlace: StudioBlockPalettePlace? = nil,
        addMenuPlace: StudioAddMenuPlace? = nil,
        commandsOpen: Bool = false,
        thisMac: String = Host.current().localizedName ?? "This Mac"
    ) {
        _layout = layout
        self.content = content
        self.configuredBudgets = configuredBudgets
        self.actions = actions
        _selection = State(initialValue: selection)
        _activeTarget = State(initialValue: activeTarget)
        _palettePlace = State(initialValue: palettePlace)
        _addMenuPlace = State(initialValue: addMenuPlace)
        _commandsOpen = State(initialValue: commandsOpen)
        self.thisMac = thisMac
    }

    /// The height of the live menu bar strip across the top, above the canvas.
    public static let liveBarHeight: CGFloat = 48
    var camera: StudioCamera { drags.camera }

    public var body: some View {
        let scene = scene(of: drags.block.map { $0.preview(of: layout) } ?? layout)
        let wires = links(in: scene.layout)
        // The cards get these as bindings, which alone would not draw the canvas again.
        let _ = (selection, activeTarget)

        VStack(spacing: 0) {
            StudioLiveMenuBar(
                items: isEmptyStudio ? [] : scene.layout.items,
                content: scene.content,
                selectedItemID: selectedItemID,
                alerts: scene.content.alerts(budgets: configuredBudgets),
                openAlert: { goTo($0.target) },
                troubles: scene.content.troubles,
                openTrouble: { goTo(.source($0.id)) }
            ) { id in
                goTo(.menuItem(id))
            }
            ZStack(alignment: .bottom) {
                if showsStart {
                    CanvasGrid().background(Ground.canvas)
                    StudioStartView(thisMac: thisMac, setUp: { start($0) }, startEmpty: {
                        withAnimation(.snappy(duration: 0.2)) { startDismissed = true }
                    })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
                } else {
                    CanvasSurface(camera: camera, keeper: keeper, press: press, smartZoom: smartZoom(at:), tap: clearSelection, openMenu: openAddMenu(at:), content: world(scene, wires: wires))
                    .background(Ground.canvas)
                }
                panels(scene)
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                camera.size = size
                measured = true
                openCanvas()
            }
            .onChange(of: scene.nodes.allSatisfy { measures.sizes[$0] != nil }, initial: true) { openCanvas() }
            .overlay(alignment: .topLeading) {
                if case let .spot(spot) = addMenuPlace {
                    let origin = spot.menuOrigin(in: camera.size)
                    addMenuPanel(for: spot).offset(x: origin.x, y: origin.y)
                }
            }
            .overlay(alignment: .top) {
                if commandsOpen {
                    StudioCommandPalette(commands: commands) { commandsOpen = false }
                        .padding(.top, 40)
                        .transition(.opacity)
                }
            }
        }
        .coordinateSpace(name: StudioSpace.root)
        .foregroundStyle(.primary)
        .overlay(alignment: .topLeading) {
            if case let .plusLine(_, anchor) = palettePlace {
                // Under the plus line, kept inside the window.
                let origin = StayInside.origin(
                    of: CGSize(width: StudioBlockPalette.width, height: StudioBlockPalette.maxHeight),
                    at: CGPoint(x: anchor.x, y: anchor.y + 4),
                    in: CGSize(width: camera.size.width, height: camera.size.height + Self.liveBarHeight),
                    margin: 16
                )
                palette.offset(x: origin.x, y: origin.y)
            }
        }
        .overlay(alignment: .topLeading) {
            if let block = drags.block {
                LiftedBlockOverlay(drag: block, content: scene.content, drags: drags)
                    .offset(y: Self.liveBarHeight)
                    .transition(.opacity)
            }
        }
        .onDeleteCommand(perform: deleteSelection)
        .onExitCommand(perform: closeAll)
        .onChange(of: commandsOpen) { _, isOpen in
            if !isOpen { keeper.letGo() }
        }
        .onChange(of: reduceMotion, initial: true) { camera.setCalm(reduceMotion) }
        .onChange(of: shownDocument) { old, new in
            drags.settled()
            editor.changed(from: old, to: new)
        }
    }

    /// What floats over the canvas at its bottom edge, from the notice down to the toolbar.
    private func panels(_ scene: StudioScene) -> some View {
        VStack(spacing: 10) {
            if let notice = editor.notice {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Palette.out)
                    Text(notice).font(Scale.body).fixedSize(horizontal: false, vertical: true)
                    IconButton("xmark", "Close") { editor.notice = nil }
                }
                .padding(.leading, 14)
                .padding(.trailing, 8)
                .padding(.vertical, 8)
                .frame(maxWidth: 520)
                .fixedSize(horizontal: false, vertical: true)
                .studioPanel(corner: Corner.group)
                .transition(.opacity)
            }
            if palettePlace == .toolbar { palette }
            if addMenuPlace == .toolbar { addMenuPanel(for: nil) }
            if let block = drags.block, !block.isNew { removeZoneView(hot: drags.overRemoveZone) }
            if !showsStart {
                dock(scene)
            }
        }
        .padding(.horizontal, Self.dockMargin)
        .padding(.bottom, Self.dockMargin)
        // As wide as the canvas and never wider: a dock too wide for it would widen the canvas, and
        // so never find out that it has to fold.
        .frame(minWidth: 0, maxWidth: .infinity)
    }

    static let dockMargin: CGFloat = 16

    /// Looks at what there is once the window and every box have a size, before anyone moves it.
    private func openCanvas() {
        let scene = scene
        guard !showsStart, measured, scene.nodes.allSatisfy({ measures.sizes[$0] != nil }), camera.open(on: scene.bounds) else { return }
        revealEditor()
    }

    /// The Add a block panel: for the spot a plus line chose, else for Block in the Add menu.
    private var palette: some View {
        StudioBlockPalette(
            layout: $layout,
            selection: $selection,
            activeTarget: activeTarget,
            insertAt: palettePlace?.insertAt,
            dragCallbacks: blockDragCallbacks,
            dragging: drags.block?.paletteBlock,
            rootSpace: StudioSpace.root,
            close: closePalette
        )
        .transition(.opacity)
    }

    // MARK: What it shows and edits

    /// Where everything is, in the layout as it is now.
    var scene: StudioScene { scene(of: layout) }

    private func scene(of layout: HubbarCore.Layout) -> StudioScene {
        StudioScene(layout: layout, content: content, budgets: document.budgets, sizes: measures.sizes)
    }

    func links(in layout: HubbarCore.Layout) -> [StudioLink] {
        StudioCanvas.links(in: StudioDocument(budgets: configuredBudgets, layout: layout), world: world)
    }

    /// The document as this render's inputs hold it.
    private var shownDocument: StudioDocument {
        StudioDocument(budgets: configuredBudgets, layout: layout)
    }

    /// What the studio edits right now.
    var document: StudioDocument {
        editor.document(shown: shownDocument)
    }

    var world: StudioWorld {
        StudioWorld(
            sources: content.sources, accounts: content.accounts, inUsePoolID: content.pool(.inUse)?.id,
            firstMachineID: content.machines.first?.id, firstCreditID: content.credits.first?.sourceID
        )
    }

    var write: StudioWrite {
        StudioWrite(budgets: { actions.replaceBudgets?($0) }, layout: { layout = $0 })
    }

    @discardableResult
    func apply(_ result: Result<StudioDocument, StudioRefusal>) -> StudioDocument? {
        editor.apply(result, over: document, write: write)
    }

    func unlink(_ link: StudioLink) {
        if apply(StudioCanvas.disconnect(link, in: document, world: world)) != nil { selection = nil }
    }

    func undoStep() {
        if editor.undo(from: document, write: write) { selection = keptAfterHistoryStep }
    }

    func redoStep() {
        if editor.redo(from: document, write: write) { selection = keptAfterHistoryStep }
    }

    // MARK: Keys and clicks

    private func press(_ key: StudioUndoKey) {
        switch key {
        case .undo: undoStep()
        case .redo: redoStep()
        case .close: closeAll()
        case .find: toggleCommands()
        case .add: toggleAddMenu()
        case .delete: deleteSelection()
        case .zoomIn: camera.zoom(by: Self.zoomStep)
        case .zoomOut: camera.zoom(by: 1 / Self.zoomStep)
        case .fullSize: camera.zoom(to: 1)
        case .everything: showEverything()
        case .selection: showSelection()
        }
    }

    /// A click on nothing but canvas.
    private func clearSelection() {
        selection = nil
        editor.notice = nil
        if palettePlace?.insertAt != nil { closePalette() }
    }

    /// Escape: drops a drag in progress and the notice, and closes what is selected or open.
    private func closeAll() {
        drags.drop()
        editor.notice = nil
        selection = nil
        closePalette()
        closeAddMenu()
        commandsOpen = false
    }

    func closePalette() {
        palettePlace = nil
    }

    func menuCardEdits(for itemID: String) -> MenuCardEdits {
        MenuCardEdits(
            addColumn: {
                if let columnID = layout.addColumn(to: itemID) {
                    activeTarget = .column(itemID: itemID, columnID: columnID)
                }
            },
            removeColumn: { columnID in
                layout.removeColumn(columnID, from: itemID)
                if activeTarget == .column(itemID: itemID, columnID: columnID) { activeTarget = nil }
                if palettePlace?.insertAt?.target == .column(itemID: itemID, columnID: columnID) { closePalette() }
            },
            moveColumn: { columnID, offset in layout.moveColumn(columnID, in: itemID, by: offset) },
            togglePresentation: {
                if let index = layout.items.firstIndex(where: { $0.id == itemID }) {
                    layout.items[index].presentation = layout.items[index].presentation == .columns ? .pages : .columns
                }
            },
            openLibrary: openLibrary
        )
    }

    /// Opens the block library for one spot, under a point in the world.
    func openLibrary(for spot: StudioBlockDrag.DropTarget, under point: CGPoint) {
        let corner = drags.onScreen(point)
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            palettePlace = .plusLine(spot, anchor: CGPoint(x: corner.x, y: corner.y + Self.liveBarHeight))
        }
    }

    /// Makes a source of `kind` and selects it, with its card's top left where the canvas was
    /// clicked, or else in the middle of what the canvas shows.
    func addSource(_ kind: SourceConfig.Kind, at clicked: CanvasPoint? = nil) {
        let spot = clicked ?? visibleCenter
        let id = "\(kind.rawValue)-\(UUID().uuidString.prefix(5).lowercased())"
        let source: SourceConfig = switch kind {
        case .cliProxy: .cliProxy(id: id, url: URL(string: "https://cliproxy.example.net")!)
        case .antigravity: .antigravity(id: id)
        case .machine: SourceConfig(id: id, kind: .machine, name: "New Machine", options: ["url": "http://localhost:9410"])
        case .cloudCredits: SourceConfig(id: id, kind: .cloudCredits, name: "OpenRouter", options: ["provider": "openrouter"])
        default: SourceConfig(id: id, kind: kind)
        }
        let problem = actions.upsertSource?(source, [:])
        if problem == nil { place(.source(id), at: spot) }
        selection = .source(id)
    }

    /// Removes a source from the config, and its card's saved position with it. Removing a source
    /// is no undo step, so neither is dropping its position. False, with the reason shown, when the
    /// source stayed.
    func removeSource(_ id: String) -> Bool {
        guard let deleteSource = actions.deleteSource else { return false }
        if let problem = deleteSource(id) {
            editor.notice = problem
            return false
        }
        var tidied = document.layout
        tidied.canvas[.source(id)] = nil
        editor.tidy(tidied, over: document, write: write)
        return true
    }
    
    private func deleteSelection() {
        guard let selection else { return }
        switch selection {
        case let .block(id):
            layout.remove(id)
        case let .menuItem(id):
            layout.removeMenuBarItem(id)
        case let .hoverPanel(id):
            layout.removeHoverPanel(id)
        case let .source(id):
            guard removeSource(id) else { return }
        case let .pool(id):
            // A lone account's pool cannot go: every account has a pool.
            editBudgets { $0.deletingBudget(id) }
        case let .link(id):
            if let link = StudioCanvas.links(in: document, world: world).first(where: { $0.id == id }) {
                unlink(link)
            }
            return
        case let .area(id):
            editCanvas { $0.removeArea(id) }
        case let .note(id):
            editCanvas { $0.removeNote(id) }
        }
        self.selection = nil
    }
}
