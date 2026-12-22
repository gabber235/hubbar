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
    /// A box to go to, from outside the studio. Cleared once it is in view.
    @Binding var goingTo: StudioSelection?
    /// What is picked, and whether its editor is open.
    @State var pick = StudioPick.nothing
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
    /// What the Add menu opens on.
    @State var addMenuPage = StudioAddMenu.Page.everything
    @State var commandsOpen = false
    /// The box Find offers links for, when it was opened to link one.
    @State var linking: StudioNode?
    /// Whether the list of shortcuts is open.
    @State var shortcutsOpen: Bool
    /// What Copy took, for Paste.
    @State var copies: StudioCopies?
    /// The saved view being renamed.
    @State var renamingView: String?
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
        goingTo: Binding<StudioSelection?> = .constant(nil),
        selection: StudioSelection? = nil,
        activeTarget: SurfaceTarget? = nil,
        palettePlace: StudioBlockPalettePlace? = nil,
        addMenuPlace: StudioAddMenuPlace? = nil,
        commandsOpen: Bool = false,
        shortcutsOpen: Bool = false,
        picked: [StudioSelection] = [],
        thisMac: String = Host.current().localizedName ?? "This Mac"
    ) {
        _layout = layout
        self.content = content
        self.configuredBudgets = configuredBudgets
        self.actions = actions
        _goingTo = goingTo
        _pick = State(initialValue: selection.map(StudioPick.open) ?? .several(picked))
        _shortcutsOpen = State(initialValue: shortcutsOpen)
        _activeTarget = State(initialValue: activeTarget)
        _palettePlace = State(initialValue: palettePlace)
        _addMenuPlace = State(initialValue: addMenuPlace)
        _commandsOpen = State(initialValue: commandsOpen)
        self.thisMac = thisMac
    }

    /// The height of the live menu bar strip across the top, above the canvas.
    public static let liveBarHeight: CGFloat = 48
    var camera: StudioCamera { drags.camera }

    /// What is open in an editor. Setting it picks and opens it, or lets everything go.
    var selection: StudioSelection? {
        get { pick.opened }
        nonmutating set { pick = newValue.map(StudioPick.open) ?? .nothing }
    }

    var opened: Binding<StudioSelection?> { Binding { selection } set: { selection = $0 } }

    public var body: some View {
        let scene = scene(of: drags.block.map { $0.preview(of: layout) } ?? layout)
        let wires = links(in: scene.layout)
        // The cards get these as bindings, which alone would not draw the canvas again.
        let _ = (pick, activeTarget)

        VStack(spacing: 0) {
            StudioLiveMenuBar(
                items: isEmptyStudio ? [] : scene.layout.items,
                content: scene.content,
                selectedItemID: selectedItemID,
                alerts: scene.content.alerts(budgets: configuredBudgets),
                openAlert: { goTo($0.target) },
                troubles: scene.content.troubles,
                openTrouble: { goTo(.source($0.id)) },
                menu: { id in
                    actions(for: [.menuItem(id)]).map { group in
                        group.map { action in
                            var action = action, run = action.run
                            action.run = {
                                pick = .one(.menuItem(id))
                                run()
                            }
                            return action
                        }
                    }
                }
            ) { id in
                goTo(.menuItem(id))
            }
            ZStack(alignment: .bottom) {
                if showsStart {
                    CanvasGrid().background(Ground.canvas)
                    StudioStartView(thisMac: thisMac, setUp: { start($0) }, startEmpty: {
                        withAnimation(.snappy(duration: 0.2)) { startDismissed = true }
                        openAddMenu(on: .everything)
                    })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .environment(\.keyboardReach, true)
                    .transition(.opacity)
                } else {
                    CanvasSurface(
                        camera: camera, smartZoom: smartZoom(at:), tap: clearSelection, openMenu: openAddMenu(at:),
                        dragBare: pickWithBox, dragBareEnded: { if drags.box != nil { drags.end() } }, contextMenu: contextMenu(at:),
                        content: world(scene, wires: wires)
                    )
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
                    StudioCommandPalette(prompt: linking.map { "Link \(scene.name(of: StudioSelection($0))) to" } ?? "Find or do anything", commands: linking.map(linkCommands) ?? commands) {
                        commandsOpen = false
                    }
                    .id(linking)
                    .padding(.top, 40)
                    .transition(.opacity)
                }
            }
            .overlay {
                if shortcutsOpen { StudioShortcutsPanel { shortcutsOpen = false }.transition(.opacity) }
            }
        }
        .background { ShortcutKeys(place: .studio, keeper: keeper, press: press) }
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
        .onDeleteCommand(perform: removePicked)
        .onExitCommand(perform: stepBack)
        .onChange(of: goingTo) { goWhereAsked() }
        .onChange(of: commandsOpen) { _, isOpen in
            guard !isOpen else { return }
            keeper.letGo()
            linking = nil
        }
        .onChange(of: reduceMotion, initial: true) { camera.setCalm(reduceMotion) }
        .onChange(of: shownDocument) { old, new in
            drags.settled()
            editor.changed(from: old, to: new)
            // What went is no longer picked, whoever took it away.
            let kept = pick.keeping { scene.exists($0, wires: wires) }
            if kept != pick { pick = kept }
        }
    }

    /// What floats over the canvas at its bottom edge, from the notice down to the toolbar.
    private func panels(_ scene: StudioScene) -> some View {
        VStack(spacing: 10) {
            if let notice = editor.notice {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Palette.out)
                    Text(notice).font(Scale.body).fixedSize(horizontal: false, vertical: true)
                    if let next = editor.nextPage {
                        Button(next.title) { openAddMenu(on: next) }.buttonStyle(.studio())
                    }
                    IconButton("xmark", "Close") { editor.notice = nil }
                }
                .padding(.leading, 14)
                .padding(.trailing, 8)
                .padding(.vertical, 8)
                .frame(maxWidth: 520)
                .fixedSize(horizontal: false, vertical: true)
                .studioPanel(corner: Corner.group)
                .findable("notice")
                .transition(.opacity)
            }
            if let word = editor.word, editor.notice == nil { wordLine(word) }
            if palettePlace == .toolbar { palette }
            if addMenuPlace == .toolbar { addMenuPanel(for: nil) }
            if let block = drags.block, !block.isNew { removeZoneView(hot: drags.overRemoveZone) }
            if !showsStart {
                dock(scene)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, Self.dockMargin)
    }

    /// What was just done, and the button that takes it back.
    private func wordLine(_ word: StudioWord) -> some View {
        HStack(spacing: 12) {
            Text(word.words).font(Scale.body).lineLimit(1)
            switch word.offer {
            case .undo:
                Button("Undo") { undoStep() }.buttonStyle(.studio(.quiet)).help("Undo", .undo)
            case .redo:
                Button("Redo") { redoStep() }.buttonStyle(.studio(.quiet)).help("Redo", .redo)
            case nil: EmptyView()
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, word.offer == nil ? 14 : 5)
        .padding(.vertical, word.offer == nil ? 9 : 4)
        .frame(maxWidth: 520)
        .fixedSize()
        .studioPanel(corner: Corner.group)
        .findable("word")
        .transition(.opacity)
    }

    private static let dockMargin: CGFloat = 16

    /// Looks at what there is once the window and every box have a size, before anyone moves it.
    private func openCanvas() {
        let scene = scene
        guard !showsStart, measured, scene.nodes.allSatisfy({ measures.sizes[$0] != nil }), camera.open(on: scene.bounds) else { return }
        revealEditor()
        goWhereAsked()
    }

    /// Goes to the box another part of the app asked for, once the canvas has its size.
    private func goWhereAsked() {
        guard let target = goingTo, camera.opened else { return }
        goingTo = nil
        if scene.frame(of: target) != nil { goTo(target) }
    }

    /// The Add a block panel: for the spot a plus line chose, else for Block in the Add menu.
    private var palette: some View {
        StudioBlockPalette(
            layout: $layout,
            selection: opened,
            activeTarget: activeTarget,
            insertAt: palettePlace?.insertAt,
            dragCallbacks: blockDragCallbacks,
            dragging: drags.block?.paletteBlock,
            rootSpace: StudioSpace.root,
            close: closePalette
        )
        .environment(\.keyboardReach, true)
        .transition(.opacity)
    }

    // MARK: What it shows and edits

    /// Where everything is, in the layout as it is now.
    var scene: StudioScene { scene(of: layout) }

    func scene(of layout: HubbarCore.Layout) -> StudioScene {
        var scene = StudioScene(layout: layout, content: content, budgets: document.budgets, sizes: measures.sizes)
        if case let .pool(id)? = selection, scene.budgets.budget(id) != nil { scene.open = .pool(id) }
        return scene
    }

    func links(in layout: HubbarCore.Layout) -> [StudioLink] {
        StudioCanvas.links(in: StudioDocument(budgets: configuredBudgets, layout: layout, sources: content.sources), world: world)
    }

    /// The document as this render's inputs hold it.
    private var shownDocument: StudioDocument {
        StudioDocument(budgets: configuredBudgets, layout: layout, sources: content.sources)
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
        StudioWrite(budgets: { actions.replaceBudgets?($0) }, layout: { layout = $0 }, sources: { sources, removed in
            guard let replaceSources = actions.replaceSources else { return .failure(StudioRefusal("Sources can't be changed here.")) }
            return replaceSources(sources, removed)
        })
    }

    @discardableResult
    func apply(_ result: Result<StudioDocument, StudioRefusal>) -> StudioDocument? {
        editor.apply(result, over: document, write: write)
    }

    func unlink(_ link: StudioLink) {
        let scene = scene
        editor.separateNextChange(saying: "Unlinked \(scene.name(of: StudioSelection(link.from))) from \(scene.name(of: StudioSelection(link.to)))")
        if apply(StudioCanvas.disconnect(link, in: document, world: world)) == nil { return editor.changeTogether() }
        if case .link? = pick.lead { pick = .nothing }
    }

    func undoStep() {
        let before = document
        if editor.undo(from: before, write: write) { keepAfterHistoryStep(from: before) }
    }

    func redoStep() {
        let before = document
        if editor.redo(from: before, write: write) { keepAfterHistoryStep(from: before) }
    }

    // MARK: Clicks

    /// A click on nothing but canvas.
    private func clearSelection() {
        selection = nil
        editor.notice = nil
        if palettePlace?.insertAt != nil { closePalette() }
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
}
