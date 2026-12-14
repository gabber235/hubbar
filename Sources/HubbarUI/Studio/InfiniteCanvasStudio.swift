import HubbarCore
import SwiftUI

/// The unified infinite canvas studio: sources, budgets, menu bar items (with multi-column or
/// swipeable menus) and hover panels sit together on one pan and zoom canvas, connected by live
/// wires. Clicking a box opens its editor in place beside it, and blocks are dragged within or
/// between columns, menu bars and hover panels, or added from the Add block panel.
public struct InfiniteCanvasStudio: View {
    private nonisolated static let rootSpace = "studio-root"
    nonisolated static let viewportSpace = "studio-viewport"

    @Binding var layout: HubbarCore.Layout
    let content: MenuContent
    /// The budgets as the config holds them; wires between sources and pools edit these.
    let configuredBudgets: [Config.Budget]
    let actions: StudioActions
    @State var selection: StudioSelection?
    @State var viewport = CanvasViewport()
    @State var viewportSize: CGSize = CGSize(width: 900, height: 760)
    @State private var panStart: CGSize?
    @State private var magnifyStart: CanvasViewport?
    @State private var draggingNode: (id: StudioNode, startPos: CanvasPoint, delta: CGSize)?
    /// The area or note being dragged. SwiftUI clears it when the drag ends or is cancelled, so a
    /// lost drag never leaves a stuck preview; the layout changes once, when the drag ends.
    @GestureState var organizerDrag: CanvasOrganizerDrag?
    /// The wire being dragged out of a port, in world coordinates.
    @State private var wireDrag: WireDrag?
    /// Wire edits, undo and the notice of a refused edit.
    @State var editor = StudioEditor()
    @State var nodeSizes: [StudioNode: CGSize] = [:]
    @State var activeTarget: SurfaceTarget?

    // Live block drag-and-drop state (in `rootSpace` coordinates).
    @State private var blockDrag: StudioBlockDrag?
    @State private var blockFrames: [String: CGRect] = [:]
    @State private var targetFrames: [SurfaceTarget: CGRect] = [:]
    /// Whether the Add block panel is open over the canvas.
    @State var paletteOpen = false
    /// Where the Add menu is open, if it is, and whether the Find or do anything palette is.
    @State var addMenuPlace: StudioAddMenuPlace?
    @State var commandsOpen = false
    /// Whether the person chose to start empty instead of from a starting point.
    @State var startDismissed = false
    /// This Mac's name, for the Machines starting point.
    let thisMac: String
    /// The spot a column's plus line opened the panel for, and where in the root space it sits.
    @State private var paletteInsert: StudioBlockDrag.DropTarget?
    @State private var paletteAnchor: CGPoint?
    /// Each menu's ghost column in the root space, by menu bar item id.
    @State private var ghostFrames: [String: CGRect] = [:]
    /// The open editor's size in world units, so the camera can bring all of it into view.
    @State var openEditorSize: CGSize = .zero
    /// Where the remove zone sits while a block is dragged, in the root space.
    @State private var removeZone: CGRect = .zero

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    public init(
        layout: Binding<HubbarCore.Layout>,
        content: MenuContent,
        configuredBudgets: [Config.Budget] = [],
        actions: StudioActions = .preview,
        selection: StudioSelection? = nil,
        activeTarget: SurfaceTarget? = nil,
        paletteOpen: Bool = false,
        paletteInsert: StudioBlockDrag.DropTarget? = nil,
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
        _paletteOpen = State(initialValue: paletteOpen)
        _paletteInsert = State(initialValue: paletteInsert)
        _addMenuPlace = State(initialValue: addMenuPlace)
        _commandsOpen = State(initialValue: commandsOpen)
        self.thisMac = thisMac
    }

    /// The height of the live menu bar strip across the top, above the canvas.
    public static let liveBarHeight: CGFloat = 48

    public var body: some View {
        let shownLayout = shownLayout
        let preview = content.with(shownLayout)
        let wires = StudioCanvas.links(in: StudioDocument(budgets: configuredBudgets, layout: shownLayout), world: world)
        let dragCallbacks = StudioDragCallbacks(changed: blockDragChanged, ended: blockDragEnded)

        VStack(spacing: 0) {
            StudioLiveMenuBar(
                items: isEmptyStudio ? [] : shownLayout.items,
                content: preview,
                selectedItemID: selectedItemID,
                alerts: preview.alerts(budgets: configuredBudgets),
                openAlert: { goTo($0.target, preview: preview) },
                troubles: preview.troubles,
                openTrouble: { goTo(.source($0.id), preview: preview) }
            ) { id in
                goTo(.menuItem(id), preview: preview)
            }
            ZStack(alignment: .bottom) {
                if showsStart {
                    DotGridBackground(offset: viewport.pan, scale: viewport.zoom)
                    StudioStartView(thisMac: thisMac, setUp: { start($0) }, startEmpty: {
                        withAnimation(.snappy(duration: 0.2)) { startDismissed = true }
                    })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
                } else {
                    canvasStage(shownLayout: shownLayout, preview: preview, wires: wires, dragCallbacks: dragCallbacks)
                }
                VStack(spacing: 10) {
                    if let notice = editor.notice {
                        Label(notice, systemImage: "exclamationmark.circle")
                            .font(.callout)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.regularMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(Palette.out.opacity(0.5)))
                            .transition(.opacity)
                            .onTapGesture { editor.notice = nil }
                    }
                    if paletteOpen, paletteAnchor == nil {
                        palette(dragCallbacks: dragCallbacks)
                    }
                    if addMenuPlace == .toolbar {
                        addMenuPanel(for: nil)
                    }
                    if let drag = blockDrag, !drag.isNew {
                        removeZoneView(hot: drag.dropTarget == nil && removeZone.contains(drag.location))
                    }
                    if !showsStart {
                        viewsStrip(shownLayout: shownLayout, preview: preview)
                        floatingToolbar(preview: preview, wires: wires)
                    }
                }
                .padding(.bottom, 18)
            }
            .overlay(alignment: .topLeading) {
                if case let .spot(spot) = addMenuPlace {
                    let origin = spot.menuOrigin(in: viewportSize)
                    addMenuPanel(for: spot).offset(x: origin.x, y: origin.y)
                }
            }
            .overlay(alignment: .top) {
                if commandsOpen {
                    StudioCommandPalette(commands: commands(preview: preview, wires: wires)) { commandsOpen = false }
                        .padding(.top, 40)
                        .transition(.opacity)
                }
            }
        }
        .coordinateSpace(name: Self.rootSpace)
        .foregroundStyle(.primary)
        .overlay(alignment: .topLeading) {
            if paletteOpen, let paletteAnchor {
                // Under the plus line, kept inside the window.
                palette(dragCallbacks: dragCallbacks)
                    .offset(
                        x: max(16, min(paletteAnchor.x, viewportSize.width - StudioBlockPalette.width - 16)),
                        y: max(16, min(paletteAnchor.y + 4, viewportSize.height + Self.liveBarHeight - StudioBlockPalette.maxHeight - 16))
                    )
            }
        }
        .overlay(alignment: .topLeading) {
            if let drag = blockDrag {
                LiftedStudioBlock(drag: drag, content: preview)
                    .offset(
                        x: drag.location.x - drag.grabOffset.x,
                        y: drag.location.y - drag.grabOffset.y
                    )
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .onPreferenceChange(StudioBlockFramesKey.self) { blockFrames = $0 }
        .onPreferenceChange(StudioTargetFramesKey.self) { targetFrames = $0 }
        .onPreferenceChange(StudioGhostFramesKey.self) { ghostFrames = $0 }
        .onDeleteCommand { handleDelete() }
        .onExitCommand(perform: closeAll)
        .onChange(of: shownDocument) { old, new in
            editor.changed(from: old, to: new)
        }
    }

    /// The layout as drawn: with the block, area or note being dragged where the pointer has it.
    private var shownLayout: HubbarCore.Layout {
        var shown = blockDrag.map { $0.preview(of: layout) } ?? layout
        if let organizerDrag {
            shown.canvas = organizerDrag.apply(to: shown.canvas)
        }
        return shown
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
        StudioWorld(sources: content.sources, accounts: content.accounts, inUsePoolID: content.pool(.inUse)?.id)
    }

    var write: StudioWrite {
        StudioWrite(budgets: { actions.replaceBudgets?($0) }, layout: { layout = $0 })
    }

    /// Escape: drops a drag in progress and the notice, and closes what is selected or open.
    private func closeAll() {
        blockDrag = nil
        wireDrag = nil
        editor.notice = nil
        selection = nil
        closePalette()
        closeAddMenu()
        commandsOpen = false
    }

    func closePalette() {
        paletteOpen = false
        paletteInsert = nil
        paletteAnchor = nil
    }

    /// The Add a block panel: for the spot a plus line chose, else for Block in the Add menu.
    private func palette(dragCallbacks: StudioDragCallbacks) -> some View {
        StudioBlockPalette(
            layout: $layout,
            selection: $selection,
            activeTarget: activeTarget,
            insertAt: paletteInsert,
            dragCallbacks: dragCallbacks,
            draggingPaletteKind: blockDrag?.paletteKind,
            rootSpace: Self.rootSpace,
            close: closePalette
        )
        .transition(.opacity)
    }

    func undoStep() {
        if editor.undo(from: document, write: write) { selection = keptAfterHistoryStep }
    }

    func redoStep() {
        if editor.redo(from: document, write: write) { selection = keptAfterHistoryStep }
    }

    @discardableResult
    private func apply(_ result: Result<StudioDocument, StudioRefusal>) -> StudioDocument? {
        editor.apply(result, over: document, write: write)
    }

    func unlink(_ link: StudioLink) {
        if apply(StudioCanvas.disconnect(link, in: document, world: world)) != nil { selection = nil }
    }

    // MARK: Infinite Canvas Stage

    private func canvasStage(
        shownLayout: HubbarCore.Layout,
        preview: MenuContent,
        wires: [StudioLink],
        dragCallbacks: StudioDragCallbacks
    ) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                DotGridBackground(offset: viewport.pan, scale: viewport.zoom)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selection = nil
                        editor.notice = nil
                        if paletteAnchor != nil { closePalette() }
                    }
                    .gesture(panGesture)
                    .overlay { CanvasMenuClick(open: openAddMenu(at:)) }

                // World-space canvas layer (wires underneath all live cards)
                ZStack(alignment: .topLeading) {
                    areasLayer(shownLayout.canvas.areas)
                    wiresLayer(wires: wires, shownLayout: shownLayout, preview: preview)

                    // 1. Source Nodes
                    ForEach(preview.sources) { source in
                        let node = StudioNode.source(source.id)
                        let pos = position(for: node, in: shownLayout, preview: preview)
                        SourceCanvasCard(
                            source: source,
                            health: preview.sourceHealth[source.id] ?? .idle,
                            accountCount: preview.accounts.filter { $0.sourceID == source.id }.count,
                            machine: preview.machines.first { $0.id == source.id },
                            stale: preview.staleWords(for: source.id),
                            selected: selection == .source(source.id),
                            portY: Self.portY(for: node),
                            onSelect: { selection = .source(source.id) },
                            wire: wirePort(for: node, in: shownLayout, preview: preview)
                        )
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { nodeSizes[node] = $0 }
                        .offset(x: pos.x, y: pos.y)
                        .gesture(nodeDragGesture(node: node, startPos: pos))
                    }

                    // 2. Budget cards, and pools of lone accounts
                    ForEach(cardPools(in: preview)) { pool in
                        poolNode(pool, shownLayout: shownLayout, preview: preview)
                    }

                    // 3. Menu Bar Item + Multi-Column / Swipeable Menu Nodes
                    ForEach(shownLayout.items) { entry in
                        let node = StudioNode.item(entry.id)
                        let pos = position(for: node, in: shownLayout, preview: preview)
                        MenuItemCanvasCard(
                            entry: entry,
                            content: preview,
                            selection: $selection,
                            activeTarget: $activeTarget,
                            drag: blockDrag,
                            highlightedTarget: blockDrag?.dropTarget?.target,
                            ghostHot: ghostTarget(of: blockDrag) == entry.id,
                            dragCallbacks: dragCallbacks,
                            rootSpace: Self.rootSpace,
                            portY: Self.portY(for: node),
                            edit: menuCardEdits(for: entry.id),
                            wire: wirePort(for: node, in: shownLayout, preview: preview)
                        )
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { nodeSizes[node] = $0 }
                        .offset(x: pos.x, y: pos.y)
                        .gesture(nodeDragGesture(node: node, startPos: pos))
                    }

                    // 4. Named Hover Submenu Panel Nodes
                    ForEach(shownLayout.hoverPanels) { panel in
                        let node = StudioNode.hover(panel.id)
                        let pos = position(for: node, in: shownLayout, preview: preview)
                        HoverPanelCanvasCard(
                            panel: panel,
                            content: preview,
                            selection: $selection,
                            activeTarget: $activeTarget,
                            drag: blockDrag,
                            highlightedTarget: blockDrag?.dropTarget?.target,
                            dragCallbacks: dragCallbacks,
                            rootSpace: Self.rootSpace,
                            portY: Self.portY(for: node),
                            wire: wirePort(for: node, in: shownLayout, preview: preview)
                        )
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { nodeSizes[node] = $0 }
                        .offset(x: pos.x, y: pos.y)
                        .gesture(nodeDragGesture(node: node, startPos: pos))
                    }

                    notesLayer(shownLayout.canvas.notes)
                    openEditor(shownLayout: shownLayout, preview: preview, wires: wires)
                }
                .scaleEffect(viewport.zoom, anchor: .topLeading)
                .offset(x: viewport.pan.width, y: viewport.pan.height)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .clipped()
            .coordinateSpace(name: Self.viewportSpace)
            .background {
                StudioUndoKeys(undo: undoStep, redo: redoStep, close: closeAll, find: toggleCommands, add: toggleAddMenu)
            }
            .background {
                CanvasEventMonitor(
                    onPan: { delta in
                        viewport = viewport.translated(by: delta)
                    },
                    onZoom: { factor, pointer in
                        viewport = viewport.zoomed(by: factor, around: pointer)
                    }
                )
            }
            .gesture(magnifyGesture(in: geometry.size))
            .onAppear { viewportSize = geometry.size }
            .onChange(of: geometry.size) { _, newSize in viewportSize = newSize }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: Live Bezier Wires Layer

    private func wiresLayer(wires: [StudioLink], shownLayout: HubbarCore.Layout, preview: MenuContent) -> some View {
        let bounds = wireBounds(wires: wires, shownLayout: shownLayout, preview: preview)
        let origin = CGPoint(x: bounds.minX, y: bounds.minY)
        func path(for link: StudioLink) -> Path {
            let start = outputPort(for: link.from, in: shownLayout, preview: preview)
            let end = inputPort(for: link.to, in: shownLayout, preview: preview)
            return bezierPath(
                from: CGPoint(x: start.x - origin.x, y: start.y - origin.y),
                to: CGPoint(x: end.x - origin.x, y: end.y - origin.y),
                isLoopback: link.kind == .overflow
            )
        }
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                // Quiet wires: with a node selected, wires that do not touch it fade back.
                let emphasized = StudioSelection.emphasizedLinks(for: selection, in: wires)
                for link in wires {
                    let selected = selection == .link(link.id)
                    let faded = emphasized.map { !$0.contains(link.id) } ?? false
                    let (color, dashed) = wireStyle(link.kind)
                    let style = StrokeStyle(lineWidth: selected ? 4 : 2, lineCap: .round, dash: dashed ? [6, 5] : [])
                    let shade = selected ? Color.accentColor : color.opacity(faded ? 0.15 : 0.68)
                    context.stroke(path(for: link), with: .color(shade), style: style)
                }
                if let drag = wireDrag {
                    let start = CGPoint(x: drag.start.x - origin.x, y: drag.start.y - origin.y)
                    let end = CGPoint(x: drag.cursor.x - origin.x, y: drag.cursor.y - origin.y)
                    let color: Color = switch drag.verdict {
                    case .success?: Palette.used
                    case .failure?: Palette.out
                    case nil: Color.accentColor
                    }
                    context.stroke(bezierPath(from: start, to: end, isLoopback: false), with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [5, 4]))
                }
            }
            .allowsHitTesting(false)

            // Each wire is clickable along its line, so it can be selected and removed.
            ForEach(wires) { link in
                let line = path(for: link)
                line.stroke(Color.clear, lineWidth: 1)
                    .contentShape(line.strokedPath(StrokeStyle(lineWidth: 14, lineCap: .round)))
                    .onTapGesture {
                        editor.notice = nil
                        selection = .link(link.id)
                    }
                    .help("Click to select this link")
            }
        }
        .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
        .offset(x: bounds.minX, y: bounds.minY)
    }

    private func wireBounds(wires: [StudioLink], shownLayout: HubbarCore.Layout, preview: MenuContent) -> CGRect {
        var minX: CGFloat = 0
        var minY: CGFloat = 0
        var maxX: CGFloat = 1600
        var maxY: CGFloat = 1000
        func include(_ pt: CGPoint) {
            minX = min(minX, pt.x - 120)
            minY = min(minY, pt.y - 120)
            maxX = max(maxX, pt.x + 120)
            maxY = max(maxY, pt.y + 120)
        }
        for link in wires {
            include(outputPort(for: link.from, in: shownLayout, preview: preview))
            include(inputPort(for: link.to, in: shownLayout, preview: preview))
        }
        if let drag = wireDrag {
            include(drag.start)
            include(drag.cursor)
        }
        return CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
    }

    /// Fixed Y distance from the top edge of each card to the center of its input/output ports,
    /// shared verbatim by the card's `CanvasPort` overlays and the wire endpoints.
    static func portY(for node: StudioNode) -> CGFloat {
        if case .item = node { return 58 }
        return 44
    }

    func outputPort(for node: StudioNode, in shownLayout: HubbarCore.Layout, preview: MenuContent) -> CGPoint {
        let pos = position(for: node, in: shownLayout, preview: preview)
        let width = nodeSizes[node]?.width ?? estimatedWidth(for: node, in: shownLayout)
        return CGPoint(x: pos.x + width, y: pos.y + Self.portY(for: node))
    }

    func inputPort(for node: StudioNode, in shownLayout: HubbarCore.Layout, preview: MenuContent) -> CGPoint {
        let pos = position(for: node, in: shownLayout, preview: preview)
        return CGPoint(x: pos.x, y: pos.y + Self.portY(for: node))
    }

    func estimatedWidth(for node: StudioNode, in shownLayout: HubbarCore.Layout) -> CGFloat {
        switch node {
        case .source, .pool:
            return 244
        case let .item(id):
            if let entry = shownLayout.items.first(where: { $0.id == id }) {
                let cols = entry.presentation == .columns ? max(1, entry.columns.count) : 1
                let colWidths = entry.columns.prefix(cols).reduce(0.0) { $0 + max(240, $1.width) }
                let ghost = entry.presentation == .columns ? MenuItemCanvasCard.ghostSpace : 0
                return CGFloat(colWidths) + CGFloat(max(0, cols - 1)) * 12 + ghost + 28
            }
            return 348
        case let .hover(id):
            return CGFloat(max(240, shownLayout.hoverPanels.first(where: { $0.id == id })?.width ?? 300)) + 28
        }
    }

    private func bezierPath(from start: CGPoint, to end: CGPoint, isLoopback: Bool) -> Path {
        var path = Path()
        path.move(to: start)
        if isLoopback, abs(end.x - start.x) < 120 {
            let bow = max(48, abs(end.y - start.y) * 0.35)
            path.addCurve(
                to: end,
                control1: CGPoint(x: start.x + bow, y: start.y),
                control2: CGPoint(x: end.x - bow, y: end.y)
            )
        } else {
            let dx = max(55, abs(end.x - start.x) * 0.48)
            path.addCurve(
                to: end,
                control1: CGPoint(x: start.x + dx, y: start.y),
                control2: CGPoint(x: end.x - dx, y: end.y)
            )
        }
        return path
    }

    private func wireStyle(_ kind: StudioLink.Kind) -> (Color, Bool) {
        switch kind {
        case .members, .shows: (Palette.used, false)
        case .overflow: (Palette.tight, true)
        case .hover: (Palette.series(1), true)
        }
    }

    // MARK: Floating Creation & Zoom Dock

    private func floatingToolbar(preview: MenuContent, wires: [StudioLink]) -> some View {
        HStack(spacing: 8) {
            Button { undoStep() } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .buttonStyle(.plain)
            .disabled(!editor.history.canUndo)
            .help("Undo (Command Z)")

            Button { redoStep() } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .buttonStyle(.plain)
            .disabled(!editor.history.canRedo)
            .help("Redo (Shift Command Z)")

            Divider().frame(height: 16)

            Button { toggleAddMenu() } label: {
                // The whole label takes the click, the gap between icon and word too.
                Label("Add", systemImage: "plus").contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(addMenuPlace != nil ? Color.accentColor : Color.primary)
            .help("Add a source, budget, menu, hover panel, block, area or note (Command N)")

            Button { toggleCommands() } label: {
                Label("Find", systemImage: "magnifyingglass").contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(commandsOpen ? Color.accentColor : Color.primary)
            .help("Find a box or do anything (Command K)")

            Divider().frame(height: 16)

            Button { arrange(preview: preview, wires: wires) } label: {
                Label("Arrange", systemImage: "sparkles.rectangle.stack")
            }
            .buttonStyle(.plain)
            .help("Arrange and center all connected nodes")

            Divider().frame(height: 16)

            HStack(spacing: 4) {
                Button { zoom(by: -0.1) } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .buttonStyle(.plain)
                .help("Zoom out")

                Text("\(Int((viewport.zoom * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 38)
                    .onTapGesture { showEverything(preview: preview) }
                    .help("Fit canvas to view")

                Button { zoom(by: 0.1) } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .buttonStyle(.plain)
                .help("Zoom in")
            }
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10)))
        .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
    }

    /// Where a dragged block can be dropped to remove it.
    private func removeZoneView(hot: Bool) -> some View {
        Label("Drop here to remove the block", systemImage: "trash")
            .font(.callout.weight(.medium))
            .foregroundStyle(hot ? Color.white : Palette.out)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(hot ? Palette.out : Color(nsColor: .windowBackgroundColor), in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.out.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: hot ? [] : [5, 4])))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.rootSpace)) } action: { removeZone = $0 }
            .transition(.opacity)
    }

    // MARK: Gestures & Live Block Dragging

    private var panGesture: some Gesture {
        DragGesture(coordinateSpace: .named(Self.viewportSpace))
            .onChanged { value in
                if panStart == nil { panStart = viewport.pan }
                viewport.pan = CGSize(
                    width: (panStart?.width ?? 0) + value.translation.width,
                    height: (panStart?.height ?? 0) + value.translation.height
                )
            }
            .onEnded { _ in panStart = nil }
    }

    private func magnifyGesture(in size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if magnifyStart == nil { magnifyStart = viewport }
                let base = magnifyStart ?? viewport
                let anchor = CGPoint(
                    x: value.startAnchor.x * size.width,
                    y: value.startAnchor.y * size.height
                )
                viewport = base.zoomed(by: value.magnification, around: anchor)
            }
            .onEnded { _ in magnifyStart = nil }
    }

    func nodeDragGesture(node: StudioNode, startPos: CanvasPoint) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named(Self.viewportSpace))
            .onChanged { value in
                guard blockDrag == nil else { return }
                let base = draggingNode?.id == node ? draggingNode!.startPos : startPos
                draggingNode = (node, base, value.translation)
            }
            .onEnded { value in
                guard blockDrag == nil else {
                    draggingNode = nil
                    return
                }
                if let drag = draggingNode, drag.id == node {
                    let delta = viewport.worldDelta(forScreenDelta: value.translation)
                    layout.canvas[node] = CanvasPoint(
                        x: drag.startPos.x + delta.x,
                        y: drag.startPos.y + delta.y
                    )
                }
                draggingNode = nil
            }
    }

    private func blockDragChanged(_ source: StudioBlockDrag.Source, _ value: DragGesture.Value, _ frame: CGRect) {
        if blockDrag == nil {
            let started: StudioBlockDrag? = switch source {
            case let .existing(id, _):
                StudioBlockDrag(existingBlockID: id, in: layout, start: value.startLocation, frame: frame)
            case let .palette(kind):
                StudioBlockDrag(paletteKind: kind, start: value.startLocation, frame: frame)
            }
            guard let started else { return }
            blockDrag = started
            draggingNode = nil
            selection = nil
        }
        guard var current = blockDrag else { return }
        current.location = value.location
        let nextTarget = StudioBlockDrag.resolveDropTarget(
            for: current,
            at: value.location,
            in: layout,
            targetFrames: targetFrames,
            blockFrames: blockFrames
        )
        if nextTarget != current.dropTarget {
            withAnimation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.14)) {
                current.dropTarget = nextTarget
                blockDrag = current
            }
        } else {
            blockDrag = current
        }
    }

    private func blockDragEnded(_ source: StudioBlockDrag.Source, _ value: DragGesture.Value, _ frame: CGRect) {
        guard let current = blockDrag else { return }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.1)) {
            if let itemID = ghostTarget(of: current), let placed = current.applyAsNewColumn(in: itemID, to: layout) {
                // Dropped on a menu's ghost column: the block lands in a new column of its own.
                layout = placed.layout
                activeTarget = .column(itemID: itemID, columnID: placed.columnID)
                selection = nil
            } else if let drop = current.dropTarget {
                layout = current.apply(to: layout)
                activeTarget = drop.target
                // Placing a block is done once it lands; a click on it opens its editor.
                selection = nil
            } else if !current.isNew, removeZone.contains(value.location) {
                // Dropped on the remove zone under the canvas: the block goes.
                layout.remove(current.block.id)
                selection = nil
            }
            blockDrag = nil
        }
    }

    /// The menu whose ghost column a dragged block is over, when it is over no other spot.
    private func ghostTarget(of drag: StudioBlockDrag?) -> String? {
        guard let drag, drag.dropTarget == nil, Surface.menu.studioKinds.contains(drag.block.kind) else { return nil }
        return ghostFrames.first { $0.value.contains(drag.location) }?.key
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
                if paletteInsert?.target == .column(itemID: itemID, columnID: columnID) { closePalette() }
            },
            moveColumn: { columnID, offset in layout.moveColumn(columnID, in: itemID, by: offset) },
            togglePresentation: {
                if let index = layout.items.firstIndex(where: { $0.id == itemID }) {
                    layout.items[index].presentation = layout.items[index].presentation == .columns ? .pages : .columns
                }
            },
            openLibrary: { spot, point in
                withAnimation(.snappy(duration: 0.2)) {
                    paletteInsert = spot
                    paletteAnchor = point
                    paletteOpen = true
                }
            }
        )
    }

    func position(for node: StudioNode, in shownLayout: HubbarCore.Layout, preview: MenuContent) -> CanvasPoint {
        if let drag = draggingNode, drag.id == node {
            let delta = viewport.worldDelta(forScreenDelta: drag.delta)
            return CanvasPoint(x: drag.startPos.x + delta.x, y: drag.startPos.y + delta.y)
        }
        return shownLayout.canvas[node]
            ?? StudioGraph.defaultPosition(
                for: node,
                sources: preview.sources,
                pools: cardPools(in: preview),
                items: shownLayout.items,
                hoverPanels: shownLayout.hoverPanels
            )
    }

    func currentContentBounds(in shownLayout: HubbarCore.Layout, preview: MenuContent) -> CGRect {
        var rect: CGRect?
        for id in nodes(in: shownLayout, preview: preview) {
            let pos = position(for: id, in: shownLayout, preview: preview)
            let size = nodeSizes[id] ?? CGSize(width: estimatedWidth(for: id, in: shownLayout), height: 140)
            let nodeRect = CGRect(x: pos.x, y: pos.y, width: size.width, height: size.height)
            rect = rect.map { $0.union(nodeRect) } ?? nodeRect
        }
        let organizers = shownLayout.canvas.areas.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
            + shownLayout.canvas.notes.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: CanvasNoteView.estimatedHeight) }
        for frame in organizers {
            rect = rect.map { $0.union(frame) } ?? frame
        }
        return rect ?? .zero
    }

    /// Every node on the canvas, in drawing order.
    func nodes(in shownLayout: HubbarCore.Layout, preview: MenuContent) -> [StudioNode] {
        preview.sources.map { StudioNode.source($0.id) }
            + cardPools(in: preview).map { StudioNode.pool($0.id) }
            + shownLayout.items.map { StudioNode.item($0.id) }
            + shownLayout.hoverPanels.map { StudioNode.hover($0.id) }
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

    /// Every node's frame in world coordinates, in drawing order.
    private func nodeFrames(in shownLayout: HubbarCore.Layout, preview: MenuContent) -> [(node: StudioNode, frame: CGRect)] {
        nodes(in: shownLayout, preview: preview).map { node in
            let pos = position(for: node, in: shownLayout, preview: preview)
            let size = nodeSizes[node] ?? CGSize(width: estimatedWidth(for: node, in: shownLayout), height: 120)
            return (node, CGRect(x: pos.x, y: pos.y, width: size.width, height: size.height))
        }
    }

    func wirePort(for node: StudioNode, in shownLayout: HubbarCore.Layout, preview: MenuContent) -> WirePort {
        let verdict: Result<Void, StudioRefusal>? = if let drag = wireDrag, drag.target == node { drag.verdict } else { nil }
        return WirePort(
            space: Self.viewportSpace,
            changed: { value in
                let cursor = viewport.worldPoint(for: value.location)
                let point = CGPoint(x: cursor.x, y: cursor.y)
                let hit = StudioGraph.node(at: point, frames: nodeFrames(in: shownLayout, preview: preview))
                let target = hit == node ? nil : hit
                let verdict = target.map { target in
                    StudioCanvas.connect(node, to: target, in: document, world: world).map { _ in () }
                }
                editor.notice = nil
                selection = nil
                wireDrag = WireDrag(
                    from: node,
                    start: outputPort(for: node, in: shownLayout, preview: preview),
                    cursor: point,
                    target: target,
                    verdict: verdict
                )
            },
            ended: { _ in
                defer { wireDrag = nil }
                guard let drag = wireDrag, let target = drag.target else { return }
                if let next = apply(StudioCanvas.connect(drag.from, to: target, in: document, world: world)),
                   let made = StudioCanvas.links(in: next, world: world).first(where: { $0.from == drag.from && $0.to == target }) {
                    selection = .link(made.id)
                }
            },
            hoverVerdict: verdict
        )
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

    private func handleDelete() {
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

/// A wire being dragged out of a node's output dot, in world coordinates.
private struct WireDrag {
    let from: StudioNode
    let start: CGPoint
    let cursor: CGPoint
    /// The node under the pointer, other than the one the wire starts from.
    let target: StudioNode?
    /// Whether dropping on `target` would link, and if not, why.
    let verdict: Result<Void, StudioRefusal>?
}

// MARK: Lifted Drag Overlay

private struct LiftedStudioBlock: View {
    let drag: StudioBlockDrag
    let content: MenuContent

    var body: some View {
        let surface: Surface = drag.dropTarget?.target.surface ?? {
            switch drag.source {
            case let .existing(_, origin): origin.surface
            case .palette: .menu
            }
        }()
        var block = drag.block
        if drag.isNew {
            block.width = surface == .menuBar ? .compact : .regular
        }
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Group {
            if surface == .menuBar {
                Group {
                    if MenuBarItem.shows(block, content) {
                        MenuBarItem(block: block, content: content)
                    } else {
                        Text(BlockInfo.of(block.kind).title).foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
            } else {
                Group {
                    if BlockView.shows(block, content) {
                        BlockView(block: block, content: content)
                    } else {
                        Label(BlockInfo.of(block.kind).title, systemImage: BlockInfo.of(block.kind).symbol)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(8)
                .frame(width: max(140, drag.size.width), alignment: .leading)
            }
        }
        .background(.regularMaterial, in: shape)
        .overlay(shape.strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.24), radius: 18, y: 10)
        .scaleEffect(1.03)
        .opacity(drag.dropTarget == nil && !drag.isNew ? 0.72 : 1)
    }
}

// MARK: Canvas Node Cards

private struct DotGridBackground: View {
    let offset: CGSize
    let scale: CGFloat

    var body: some View {
        Canvas { context, size in
            let step = max(14, 24 * scale)
            let startX = (offset.width.truncatingRemainder(dividingBy: step) + step).truncatingRemainder(dividingBy: step)
            let startY = (offset.height.truncatingRemainder(dividingBy: step) + step).truncatingRemainder(dividingBy: step)
            var x = startX
            while x < size.width {
                var y = startY
                while y < size.height {
                    let dot = Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
                    context.fill(dot, with: .color(Color.primary.opacity(0.11)))
                    y += step
                }
                x += step
            }
        }
    }
}

/// A dot on a card's edge. Output dots start a wire when dragged; input dots only show where wires
/// arrive.
struct CanvasPort: View {
    let color: Color
    var wire: WirePort?
    @State private var hovering = false

    var body: some View {
        let dot = Circle()
            .fill(color)
            .frame(width: 12, height: 12)
            .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
            .shadow(color: color.opacity(0.4), radius: 3)
            .scaleEffect(hovering ? 1.35 : 1)
            .animation(.easeOut(duration: 0.12), value: hovering)
        if let wire {
            dot
                .padding(6)
                .contentShape(Circle())
                .onHover { hovering = $0 }
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .named(wire.space))
                        .onChanged(wire.changed)
                        .onEnded(wire.ended)
                )
                .help("Drag to another box to link it")
                .padding(-6)
        } else {
            dot.allowsHitTesting(false)
        }
    }
}

/// What a card needs to start a wire from its output dot and to show whether a wire being dragged
/// over it would link.
struct WirePort {
    let space: String
    let changed: (DragGesture.Value) -> Void
    let ended: (DragGesture.Value) -> Void
    /// While a wire hovers this card: success when it would link, failure with the reason when it
    /// would not. Nil when no wire is over the card.
    let hoverVerdict: Result<Void, StudioRefusal>?
}

extension View {
    func wireTarget(_ wire: WirePort) -> some View {
        overlay {
            if let verdict = wire.hoverVerdict {
                let ok = if case .success = verdict { true } else { false }
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(ok ? Palette.used : Palette.out, style: StrokeStyle(lineWidth: 3, dash: ok ? [] : [6, 4]))
                    .padding(-4)
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct SourceCanvasCard: View {
    let source: SourceConfig
    let health: SourceHealth
    let accountCount: Int
    /// The machine's last reading, for a machine source.
    var machine: MachineState? = nil
    /// How old the numbers are, shown while the source can't be read.
    var stale: String? = nil
    let selected: Bool
    let portY: CGFloat
    let onSelect: () -> Void
    let wire: WirePort

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.used)
                Text(source.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Circle().fill(statusColor).frame(width: 8, height: 8)
            }
            if source.enabled, let message = health.errorMessage {
                VStack(alignment: .leading, spacing: 3) {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Palette.out)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    if let stale {
                        Text(stale).foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
            } else {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack {
                Text(source.kind.rawValue)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                Spacer()
                if let snapshot = machine?.snapshot {
                    HStack(spacing: 8) {
                        Text(verbatim: "CPU \(snapshot.cpuPercent.percent)")
                        if let disk = snapshot.fullestDisk {
                            Text(verbatim: "Disk \(disk.usedPercent.percent)")
                                .foregroundStyle(disk.usedPercent >= 80 ? MachineDiskBlock.tone(disk.usedPercent).text : .secondary)
                        }
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                } else if accountCount > 0 {
                    Text("\(accountCount) tracked")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(width: 244)
        .background(Color(nsColor: .controlBackgroundColor), in: shape)
        .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: selected ? 2 : 1))
        .shadow(color: .black.opacity(selected ? 0.14 : 0.07), radius: selected ? 14 : 8, y: 4)
        .overlay(alignment: .topTrailing) {
            CanvasPort(color: Palette.used, wire: wire).offset(x: 5, y: portY - 5)
        }
        .wireTarget(wire)
        .contentShape(shape)
        .onTapGesture(perform: onSelect)
    }

    private var icon: String {
        switch source.kind {
        case .cliProxy: "server.rack"
        case .antigravity: "terminal"
        case .machine: "desktopcomputer"
        case .cloudCredits: "creditcard"
        default: "puzzlepiece.extension"
        }
    }

    private var statusColor: Color {
        if !source.enabled { return Color.secondary.opacity(0.35) }
        switch health {
        case .live: return Palette.used
        case .connecting: return Palette.tight
        case .failed: return Palette.out
        case .idle: return Color.secondary.opacity(0.5)
        }
    }

    private var subtitle: String {
        if let url = source.url { return url.host() ?? url.absoluteString }
        if source.kind == .antigravity { return source.cliPath ?? "Local agy CLI (self-bookkeeping)" }
        return source.enabled ? "Ready" : "Paused"
    }
}

struct PoolCanvasCard: View {
    let pool: Pool
    let content: MenuContent
    let selected: Bool
    let portY: CGFloat
    let onSelect: () -> Void
    let wire: WirePort

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(pool.short)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Palette.used.opacity(0.15), in: Capsule())
                    .foregroundStyle(Palette.used)
                Text(pool.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text(verbatim: PoolsBlock.answer(pool, content, "outlook"))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            PoolShape(pool: pool, content: content, look: .bar)
            HStack(spacing: 6) {
                Text("\(pool.accounts.count) account\(pool.accounts.count == 1 ? "" : "s")")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if let overflow = pool.overflow {
                    Label("→ \(overflow)", systemImage: "arrow.uturn.right")
                        .font(.caption2)
                        .foregroundStyle(Palette.tight)
                }
                Spacer()
            }
        }
        .padding(14)
        .frame(width: 244)
        .background(Color(nsColor: .controlBackgroundColor), in: shape)
        .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: selected ? 2 : 1))
        .shadow(color: .black.opacity(selected ? 0.14 : 0.07), radius: selected ? 14 : 8, y: 4)
        .overlay(alignment: .topLeading) {
            CanvasPort(color: Palette.used).offset(x: -5, y: portY - 5)
        }
        .overlay(alignment: .topTrailing) {
            CanvasPort(color: Palette.tight, wire: wire).offset(x: 5, y: portY - 5)
        }
        .wireTarget(wire)
        .contentShape(shape)
        .onTapGesture(perform: onSelect)
    }
}

private struct HoverPanelCanvasCard: View {
    let panel: HoverPanelLayout
    let content: MenuContent
    @Binding var selection: StudioSelection?
    @Binding var activeTarget: SurfaceTarget?
    let drag: StudioBlockDrag?
    let highlightedTarget: SurfaceTarget?
    let dragCallbacks: StudioDragCallbacks
    let rootSpace: String
    let portY: CGFloat
    let wire: WirePort

    var body: some View {
        let selected = selection == .hoverPanel(panel.id)
        let target = SurfaceTarget.hover(panelID: panel.id)
        let isDropHover = highlightedTarget == target
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let rows = BlockStack.rows(panel.blocks)

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.on.rectangle").foregroundStyle(Palette.series(1))
                Text(panel.name).font(.subheadline.weight(.semibold))
                Spacer()
                Text(panel.trigger.rawValue)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Palette.series(1))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Palette.series(1).opacity(0.12), in: Capsule())
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.first?.id) { index, row in
                    if index > 0 { Divider().padding(.vertical, 6) }
                    HStack(alignment: .top, spacing: 4) {
                        ForEach(row) { block in
                            StudioBlockChip(
                                block: block,
                                target: target,
                                content: content,
                                selected: selection == .block(block.id),
                                lifted: drag?.previewID == block.id,
                                held: drag?.heldID == block.id,
                                rootSpace: rootSpace,
                                dragCallbacks: dragCallbacks
                            ) {
                                selection = .block(block.id)
                                activeTarget = target
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                if panel.blocks.isEmpty {
                    Text("Drop blocks here")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, minHeight: 60)
                }
            }
            .padding(10)
            .frame(width: CGFloat(max(240, panel.width)))
            .background(
                (isDropHover ? Color.accentColor.opacity(0.07) : Color.primary.opacity(0.03)),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        (isDropHover || activeTarget == target) ? Color.accentColor : Color.primary.opacity(0.07),
                        lineWidth: (isDropHover || activeTarget == target) ? 1.5 : 1
                    )
            )
            .reportTargetFrame(target, in: rootSpace)
        }
        .padding(14)
        .frame(width: CGFloat(max(240, panel.width)) + 28, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: shape)
        .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: selected ? 2 : 1))
        .shadow(color: .black.opacity(selected ? 0.16 : 0.08), radius: selected ? 18 : 12, y: 6)
        .overlay(alignment: .topLeading) {
            CanvasPort(color: Palette.series(1)).offset(x: -5, y: portY - 5)
        }
        .wireTarget(wire)
        .contentShape(shape)
        .onTapGesture {
            activeTarget = target
            selection = .hoverPanel(panel.id)
        }
    }
}

struct StudioBlockChip: View {
    let block: Block
    let target: SurfaceTarget
    let content: MenuContent
    let selected: Bool
    let lifted: Bool
    /// The block being dragged, kept hidden and folded where it was so its drag gesture lives on.
    var held = false
    let rootSpace: String
    let dragCallbacks: StudioDragCallbacks
    let onTap: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let surface = target.surface
        Group {
            if surface == .menuBar {
                Group {
                    if MenuBarItem.shows(block, content) {
                        MenuBarItem(block: block, content: content)
                    } else {
                        Text(BlockInfo.of(block.kind).title).foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
            } else {
                Group {
                    if BlockView.shows(block, content) {
                        BlockView(block: block, content: content)
                    } else {
                        Label(BlockInfo.of(block.kind).title, systemImage: BlockInfo.of(block.kind).symbol)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(6)
            }
        }
        .allowsHitTesting(false)
        .opacity(lifted ? 0 : 1)
        .background(
            shape.fill(
                lifted ? Color.accentColor.opacity(0.08)
                    : selected ? Color.accentColor.opacity(0.12)
                    : hovering ? Color.primary.opacity(0.05) : .clear
            )
        )
        .overlay {
            if lifted {
                shape.strokeBorder(Color.accentColor.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            } else if selected {
                shape.strokeBorder(Color.accentColor, lineWidth: 1.5)
            }
        }
        .contentShape(shape)
        .onHover { hovering = $0 }
        .onTapGesture(perform: onTap)
        .studioBlockDrag(.existing(id: block.id, origin: target), space: rootSpace, callbacks: dragCallbacks)
        .frame(width: held ? 0 : nil, height: held ? 0 : nil)
        .clipped()
        .opacity(held ? 0 : 1)
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: StudioBlockFramesKey.self, value: [block.id: geometry.frame(in: .named(rootSpace))])
            }
        }
    }
}

extension View {
    func reportTargetFrame(_ target: SurfaceTarget, in space: String) -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: StudioTargetFramesKey.self, value: [target: geometry.frame(in: .named(space))])
            }
        }
    }
}

/// Catches Command Z and Shift Command Z in the studio's window for the studio's own undo, Command K
/// and Command N for Find or do anything and the Add menu, and Escape to close what is open, which SwiftUI's exit command missed while no view held focus. A
/// text field being edited keeps the keys for its own undo and cancel. A key monitor reads the Shift key the press
/// really carries, which SwiftUI keyboard shortcuts on two buttons did not reliably do.
private struct StudioUndoKeys: NSViewRepresentable {
    var undo: () -> Void
    var redo: () -> Void
    var close: () -> Void
    var find: () -> Void
    var add: () -> Void

    func makeNSView(context: Context) -> KeyView {
        let view = KeyView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: KeyView, context: Context) {
        nsView.undo = undo
        nsView.redo = redo
        nsView.close = close
        nsView.find = find
        nsView.add = add
    }

    static func dismantleNSView(_ nsView: KeyView, coordinator: ()) {
        nsView.teardown()
    }

    final class KeyView: NSView {
        var undo: (() -> Void)?
        var redo: (() -> Void)?
        var close: (() -> Void)?
        var find: (() -> Void)?
        var add: (() -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil, monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    self?.handle(event) ?? event
                }
            } else if window == nil {
                teardown()
            }
        }

        isolated deinit {
            teardown()
        }

        func teardown() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window, let key = StudioUndoKey(event),
                  !(window.firstResponder is NSText) else { return event }
            switch key {
            case .undo: undo?()
            case .redo: redo?()
            case .close: close?()
            case .find: find?()
            case .add: add?()
            }
            return nil
        }
    }
}
