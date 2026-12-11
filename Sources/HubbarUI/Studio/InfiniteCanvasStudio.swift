import HubbarCore
import SwiftUI

/// The unified infinite canvas studio: Sources, Pools (with overflow chains), Menu Bar Items
/// (with multi-column or swipeable menus), and Named Hover Panels all sit together on one pan/zoom
/// canvas connected by live Bezier wires. Clicking any node opens its inline configuration in the
/// right inspector, and blocks can be dragged directly within or between columns, menu bars, hover
/// panels, and the right-hand palette.
public struct InfiniteCanvasStudio: View {
    private nonisolated static let rootSpace = "studio-root"
    private nonisolated static let viewportSpace = "studio-viewport"

    @Binding var layout: HubbarCore.Layout
    let content: MenuContent
    /// The budgets as the config holds them; wires between sources and pools edit these.
    let configuredBudgets: [Config.Budget]
    let actions: StudioActions
    @State private var selection: StudioSelection?
    @State private var viewport = CanvasViewport()
    @State private var viewportSize: CGSize = CGSize(width: 900, height: 760)
    @State private var panStart: CGSize?
    @State private var magnifyStart: CanvasViewport?
    @State private var draggingNode: (id: String, startPos: CanvasPoint, delta: CGSize)?
    /// The area or note being dragged; the layout changes when the drag ends.
    @State private var organizerDrag: CanvasOrganizerDrag?
    /// The wire being dragged out of a port, in world coordinates.
    @State private var wireDrag: WireDrag?
    /// Wire edits, undo and the notice of a refused edit.
    @State private var editor = StudioEditor()
    @State private var nodeSizes: [String: CGSize] = [:]
    @State private var activeTarget: SurfaceTarget?

    // Live block drag-and-drop state (in `rootSpace` coordinates).
    @State private var blockDrag: StudioBlockDrag?
    @State private var blockFrames: [String: CGRect] = [:]
    @State private var targetFrames: [SurfaceTarget: CGRect] = [:]
    @State private var canvasRectInRoot: CGRect = .zero

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    public init(
        layout: Binding<HubbarCore.Layout>,
        content: MenuContent,
        configuredBudgets: [Config.Budget] = [],
        actions: StudioActions = .preview,
        selection: StudioSelection? = nil
    ) {
        _layout = layout
        self.content = content
        self.configuredBudgets = configuredBudgets
        self.actions = actions
        _selection = State(initialValue: selection)
    }

    public var body: some View {
        let shownLayout = shownLayout
        let preview = content.with(shownLayout)
        let wires = StudioLinks.links(in: StudioDocument(budgets: configuredBudgets, layout: shownLayout), world: world)
        let dragCallbacks = StudioDragCallbacks(changed: blockDragChanged, ended: blockDragEnded)

        HStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                canvasStage(shownLayout: shownLayout, preview: preview, wires: wires, dragCallbacks: dragCallbacks)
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
                    viewsStrip(shownLayout: shownLayout, preview: preview)
                    floatingToolbar(preview: preview, wires: wires)
                }
                .padding(.bottom, 18)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.rootSpace)) } action: { canvasRectInRoot = $0 }

            Divider()

            StudioInspector(
                layout: $layout,
                selection: $selection,
                activeTarget: $activeTarget,
                content: content.with(layout),
                budgets: document.budgets,
                actions: actions,
                links: wires,
                unlink: unlink,
                dragCallbacks: dragCallbacks,
                draggingPaletteKind: blockDrag?.paletteKind,
                rootSpace: Self.rootSpace
            )
            .frame(width: 340)
            .clipped()
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, colorScheme)
        }
        .coordinateSpace(name: Self.rootSpace)
        .foregroundStyle(.primary)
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
        .onDeleteCommand { handleDelete() }
        .onExitCommand {
            blockDrag = nil
            wireDrag = nil
            editor.notice = nil
            selection = nil
        }
        .onChange(of: shownDocument) { old, new in
            editor.changed(from: old, to: new)
        }
    }

    /// The layout as drawn: with the block, area or note being dragged where the pointer has it.
    private var shownLayout: HubbarCore.Layout {
        var shown = blockDrag.map { $0.apply(to: layout) } ?? layout
        if let organizerDrag {
            shown.canvas = organizerDrag.apply(to: canvasForDrag(organizerDrag, in: shown))
        }
        return shown
    }

    /// The document as this render's inputs hold it.
    private var shownDocument: StudioDocument {
        StudioDocument(budgets: configuredBudgets, layout: layout)
    }

    /// What the studio edits right now.
    private var document: StudioDocument {
        editor.document(shown: shownDocument)
    }

    private var world: StudioWorld {
        StudioWorld(sources: content.sources, accounts: content.accounts, inUsePoolID: content.pool(.inUse)?.id)
    }

    private var write: StudioWrite {
        StudioWrite(budgets: { actions.replaceBudgets?($0) }, layout: { layout = $0 })
    }

    private func undoStep() {
        if editor.undo(from: document, write: write) { selection = nil }
    }

    private func redoStep() {
        if editor.redo(from: document, write: write) { selection = nil }
    }

    @discardableResult
    private func apply(_ result: Result<StudioDocument, StudioRefusal>) -> StudioDocument? {
        editor.apply(result, over: document, write: write)
    }

    private func unlink(_ link: StudioLink) {
        if apply(StudioLinks.disconnect(link, in: document, world: world)) != nil { selection = nil }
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
                    }
                    .gesture(panGesture)

                // World-space canvas layer (wires underneath all live cards)
                ZStack(alignment: .topLeading) {
                    areasLayer(shownLayout.canvas.areas)
                    wiresLayer(wires: wires, shownLayout: shownLayout, preview: preview)

                    // 1. Source Nodes
                    ForEach(preview.sources) { source in
                        let nodeID = "source:\(source.id)"
                        let pos = position(for: nodeID, in: shownLayout, preview: preview)
                        SourceCanvasCard(
                            source: source,
                            health: preview.sourceHealth[source.id] ?? .idle,
                            accountCount: preview.accounts.filter { $0.sourceID == source.id }.count,
                            selected: selection == .source(source.id),
                            portY: Self.portY(for: nodeID),
                            onSelect: { selection = .source(source.id) },
                            wire: wirePort(for: nodeID, in: shownLayout, preview: preview)
                        )
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { nodeSizes[nodeID] = $0 }
                        .offset(x: pos.x, y: pos.y)
                        .gesture(nodeDragGesture(nodeID: nodeID, startPos: pos))
                    }

                    // 2. Pool Nodes
                    ForEach(preview.pools) { pool in
                        let nodeID = "pool:\(pool.id)"
                        let pos = position(for: nodeID, in: shownLayout, preview: preview)
                        PoolCanvasCard(
                            pool: pool,
                            content: preview,
                            selected: selection == .pool(pool.id),
                            portY: Self.portY(for: nodeID),
                            onSelect: { selection = .pool(pool.id) },
                            wire: wirePort(for: nodeID, in: shownLayout, preview: preview)
                        )
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { nodeSizes[nodeID] = $0 }
                        .offset(x: pos.x, y: pos.y)
                        .gesture(nodeDragGesture(nodeID: nodeID, startPos: pos))
                    }

                    // 3. Menu Bar Item + Multi-Column / Swipeable Menu Nodes
                    ForEach(shownLayout.items) { entry in
                        let nodeID = "item:\(entry.id)"
                        let pos = position(for: nodeID, in: shownLayout, preview: preview)
                        MenuItemCanvasCard(
                            entry: entry,
                            content: preview,
                            selection: $selection,
                            activeTarget: $activeTarget,
                            draggingBlockID: blockDrag?.block.id,
                            highlightedTarget: blockDrag?.dropTarget?.target,
                            dragCallbacks: dragCallbacks,
                            rootSpace: Self.rootSpace,
                            portY: Self.portY(for: nodeID),
                            onAddColumn: {
                                let num = entry.columns.count + 1
                                _ = layout.addColumn(to: entry.id, title: "Column \(num)")
                            },
                            onTogglePresentation: {
                                if let idx = layout.items.firstIndex(where: { $0.id == entry.id }) {
                                    layout.items[idx].presentation = layout.items[idx].presentation == .columns ? .pages : .columns
                                }
                            },
                            wire: wirePort(for: nodeID, in: shownLayout, preview: preview)
                        )
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { nodeSizes[nodeID] = $0 }
                        .offset(x: pos.x, y: pos.y)
                        .gesture(nodeDragGesture(nodeID: nodeID, startPos: pos))
                    }

                    // 4. Named Hover Submenu Panel Nodes
                    ForEach(shownLayout.hoverPanels) { panel in
                        let nodeID = "hover:\(panel.id)"
                        let pos = position(for: nodeID, in: shownLayout, preview: preview)
                        HoverPanelCanvasCard(
                            panel: panel,
                            content: preview,
                            selection: $selection,
                            activeTarget: $activeTarget,
                            draggingBlockID: blockDrag?.block.id,
                            highlightedTarget: blockDrag?.dropTarget?.target,
                            dragCallbacks: dragCallbacks,
                            rootSpace: Self.rootSpace,
                            portY: Self.portY(for: nodeID),
                            wire: wirePort(for: nodeID, in: shownLayout, preview: preview)
                        )
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { nodeSizes[nodeID] = $0 }
                        .offset(x: pos.x, y: pos.y)
                        .gesture(nodeDragGesture(nodeID: nodeID, startPos: pos))
                    }

                    notesLayer(shownLayout.canvas.notes)
                }
                .scaleEffect(viewport.zoom, anchor: .topLeading)
                .offset(x: viewport.pan.width, y: viewport.pan.height)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .clipped()
            .coordinateSpace(name: Self.viewportSpace)
            .background {
                StudioUndoKeys(undo: undoStep, redo: redoStep)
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
            let start = outputPort(for: link.from.id, in: shownLayout, preview: preview)
            let end = inputPort(for: link.to.id, in: shownLayout, preview: preview)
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
            include(outputPort(for: link.from.id, in: shownLayout, preview: preview))
            include(inputPort(for: link.to.id, in: shownLayout, preview: preview))
        }
        if let drag = wireDrag {
            include(drag.start)
            include(drag.cursor)
        }
        return CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
    }

    /// Fixed Y distance from the top edge of each card to the center of its input/output ports,
    /// shared verbatim by the card's `CanvasPort` overlays and the wire endpoints.
    private static func portY(for nodeID: String) -> CGFloat {
        if nodeID.hasPrefix("item:") { return 58 }
        return 44
    }

    private func outputPort(for nodeID: String, in shownLayout: HubbarCore.Layout, preview: MenuContent) -> CGPoint {
        let pos = position(for: nodeID, in: shownLayout, preview: preview)
        let width = nodeSizes[nodeID]?.width ?? estimatedWidth(for: nodeID, in: shownLayout)
        return CGPoint(x: pos.x + width, y: pos.y + Self.portY(for: nodeID))
    }

    private func inputPort(for nodeID: String, in shownLayout: HubbarCore.Layout, preview: MenuContent) -> CGPoint {
        let pos = position(for: nodeID, in: shownLayout, preview: preview)
        return CGPoint(x: pos.x, y: pos.y + Self.portY(for: nodeID))
    }

    private func estimatedWidth(for nodeID: String, in shownLayout: HubbarCore.Layout) -> CGFloat {
        if nodeID.hasPrefix("source:") || nodeID.hasPrefix("pool:") { return 244 }
        if nodeID.hasPrefix("item:") {
            let id = String(nodeID.dropFirst(5))
            if let entry = shownLayout.items.first(where: { $0.id == id }) {
                let cols = entry.presentation == .columns ? max(1, entry.columns.count) : 1
                let colWidths = entry.columns.prefix(cols).reduce(0.0) { $0 + max(240, $1.width) }
                return CGFloat(colWidths) + CGFloat(max(0, cols - 1)) * 12 + 28
            }
            return 348
        }
        if nodeID.hasPrefix("hover:") {
            let id = String(nodeID.dropFirst(6))
            return CGFloat(max(240, shownLayout.hoverPanels.first(where: { $0.id == id })?.width ?? 300)) + 28
        }
        return 244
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

    // MARK: Areas, Notes & Saved Views

    private func areasLayer(_ areas: [CanvasArea]) -> some View {
        ForEach(areas) { area in
            CanvasAreaView(
                area: area,
                selected: selection == .area(area.id),
                handlers: organizerHandlers,
                select: { select(.area(area.id)) },
                title: Binding(
                    get: { area.title },
                    set: { title in update(\.areas, area.id) { $0.title = title } }
                ),
                retint: { tint in update(\.areas, area.id) { $0.tint = tint } },
                remove: {
                    layout.canvas.removeArea(area.id)
                    selection = nil
                }
            )
            .offset(x: area.x, y: area.y)
        }
    }

    private func notesLayer(_ notes: [CanvasNote]) -> some View {
        ForEach(notes) { note in
            CanvasNoteView(
                note: note,
                selected: selection == .note(note.id),
                handlers: organizerHandlers,
                select: { select(.note(note.id)) },
                text: Binding(
                    get: { note.text },
                    set: { text in update(\.notes, note.id) { $0.text = text } }
                )
            )
            .offset(x: note.x, y: note.y)
        }
    }

    private func select(_ next: StudioSelection) {
        editor.notice = nil
        selection = next
    }

    /// Edits the area or note with this id in the saved layout.
    private func update<Item: Identifiable>(
        _ list: WritableKeyPath<CanvasLayout, [Item]>,
        _ id: Item.ID,
        _ change: (inout Item) -> Void
    ) {
        guard let index = layout.canvas[keyPath: list].firstIndex(where: { $0.id == id }) else { return }
        change(&layout.canvas[keyPath: list][index])
    }

    private var organizerHandlers: CanvasOrganizerHandlers {
        CanvasOrganizerHandlers(
            space: Self.viewportSpace,
            changed: { kind, value in
                organizerDrag = CanvasOrganizerDrag(kind: kind, delta: viewport.worldDelta(forScreenDelta: value.translation))
            },
            ended: { kind, value in
                let drag = CanvasOrganizerDrag(kind: kind, delta: viewport.worldDelta(forScreenDelta: value.translation))
                layout.canvas = drag.apply(to: canvasForDrag(drag, in: layout))
                organizerDrag = nil
            }
        )
    }

    /// The canvas a drag starts from. Moving an area carries nodes by their saved spots, so every
    /// node the canvas draws gets its spot saved first, including nodes never dragged, which
    /// otherwise sit at a computed default spot and would stay behind.
    private func canvasForDrag(_ drag: CanvasOrganizerDrag, in shownLayout: HubbarCore.Layout) -> CanvasLayout {
        guard case .moveArea = drag.kind else { return shownLayout.canvas }
        var canvas = shownLayout.canvas
        for id in nodeIDs(in: shownLayout, preview: content) where canvas.positions[id] == nil {
            canvas.positions[id] = position(for: id, in: shownLayout, preview: content)
        }
        return canvas
    }

    /// The world point at the middle of what the canvas shows, where new areas and notes go.
    private var visibleCenter: CanvasPoint {
        viewport.worldPoint(for: CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2))
    }

    private func viewsStrip(shownLayout: HubbarCore.Layout, preview: MenuContent) -> some View {
        let bounds = currentContentBounds(in: shownLayout, preview: preview)
        let everything = bounds.width > 1 ? CanvasViewport.fit(bounds: bounds, in: viewportSize) : CanvasViewport()
        return CanvasViewsStrip(
            views: shownLayout.canvas.views,
            current: viewport.camera,
            everything: everything.camera,
            open: { camera in
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.35)) {
                    viewport = CanvasViewport(camera: camera)
                }
            },
            save: { layout.canvas.saveView(viewport.camera) },
            rename: { id, name in layout.canvas.renameView(id, to: name) },
            remove: { id in layout.canvas.removeView(id) }
        )
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10)))
        .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
    }

    // MARK: Floating Creation & Zoom Dock

    private func floatingToolbar(preview: MenuContent, wires: [StudioLink]) -> some View {
        let centerAnchor = CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2)
        return HStack(spacing: 8) {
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

            Menu {
                Button("CLIProxy Hub", systemImage: "server.rack") { addSource(.cliProxy) }
                Button("Antigravity CLI (agy)", systemImage: "terminal") { addSource(.antigravity) }
                Button("Machine Agent (hubbar-node)", systemImage: "desktopcomputer") { addSource(.machine) }
                Button("Cloud Credits Provider", systemImage: "creditcard") { addSource(.cloudCredits) }
            } label: {
                Label("Source", systemImage: "plus.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Divider().frame(height: 16)

            Button {
                let id = "pool-\(UUID().uuidString.prefix(6).lowercased())"
                let newBudget = Config.Budget(id: id, name: "New Pool", steps: [.accounts([])])
                editor.notice = actions.replaceBudgets?(document.budgets + [newBudget])
                selection = .pool(id)
            } label: {
                Label("Pool", systemImage: "square.stack.3d.up")
            }
            .buttonStyle(.plain)

            Button {
                let count = layout.items.count + 1
                let id = layout.addMenuBarItem(
                    name: "Item \(count)",
                    menuBar: [Block(kind: .name, width: .compact), Block(kind: .outlook, width: .regular)],
                    blocks: [Block(kind: .outlook, width: .wide), Block(kind: .pools, width: .wide)]
                )
                selection = .menuItem(id)
            } label: {
                Label("Menu Bar Item", systemImage: "menubar.rectangle")
            }
            .buttonStyle(.plain)

            Button {
                let count = layout.hoverPanels.count + 1
                let id = layout.addHoverPanel(
                    name: "Hover \(count)",
                    trigger: .pool,
                    blocks: [Block(kind: .name, width: .wide), Block(kind: .today, width: .wide)]
                )
                selection = .hoverPanel(id)
            } label: {
                Label("Hover Panel", systemImage: "rectangle.on.rectangle")
            }
            .buttonStyle(.plain)

            Divider().frame(height: 16)

            Button {
                selection = .area(layout.canvas.addArea(centeredOn: visibleCenter))
            } label: {
                Label("Area", systemImage: "rectangle.dashed")
            }
            .buttonStyle(.plain)
            .help("Add an area to group boxes")

            Button {
                selection = .note(layout.canvas.addNote(centeredOn: visibleCenter))
            } label: {
                Label("Note", systemImage: "note.text")
            }
            .buttonStyle(.plain)
            .help("Add a sticky note")

            Divider().frame(height: 16)

            Button {
                let arranged = StudioGraph.arrangedPositions(
                    sources: preview.sources,
                    pools: preview.pools,
                    items: layout.items,
                    hoverPanels: layout.hoverPanels,
                    links: wires,
                    nodeSizes: nodeSizes
                )
                withAnimation(.snappy(duration: 0.3)) {
                    layout.canvas.positions = arranged.positions
                    viewport = CanvasViewport.fit(bounds: arranged.bounds, in: viewportSize)
                }
            } label: {
                Label("Arrange", systemImage: "sparkles.rectangle.stack")
            }
            .buttonStyle(.plain)
            .help("Arrange and center all connected nodes")

            Divider().frame(height: 16)

            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        viewport = viewport.zoomed(to: viewport.zoom - 0.1, around: centerAnchor)
                    }
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .buttonStyle(.plain)
                .help("Zoom out")

                Text("\(Int((viewport.zoom * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 38)
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.15)) {
                            let bounds = currentContentBounds(in: layout, preview: preview)
                            viewport = bounds.width > 1
                                ? CanvasViewport.fit(bounds: bounds, in: viewportSize)
                                : CanvasViewport()
                        }
                    }
                    .help("Fit canvas to view")

                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        viewport = viewport.zoomed(to: viewport.zoom + 0.1, around: centerAnchor)
                    }
                } label: {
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

    private func nodeDragGesture(nodeID: String, startPos: CanvasPoint) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named(Self.viewportSpace))
            .onChanged { value in
                guard blockDrag == nil else { return }
                let base = draggingNode?.id == nodeID ? draggingNode!.startPos : startPos
                draggingNode = (nodeID, base, value.translation)
            }
            .onEnded { value in
                guard blockDrag == nil else {
                    draggingNode = nil
                    return
                }
                if let drag = draggingNode, drag.id == nodeID {
                    let delta = viewport.worldDelta(forScreenDelta: value.translation)
                    layout.canvas.positions[nodeID] = CanvasPoint(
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
            if let drop = current.dropTarget {
                layout = current.apply(to: layout)
                activeTarget = drop.target
                selection = .block(current.block.id)
            } else if !current.isNew, !canvasRectInRoot.contains(value.location) {
                // Dragged out onto the right inspector palette: remove block.
                layout.remove(current.block.id)
                selection = nil
            }
            blockDrag = nil
        }
    }

    private func position(for nodeID: String, in shownLayout: HubbarCore.Layout, preview: MenuContent) -> CanvasPoint {
        if let drag = draggingNode, drag.id == nodeID {
            let delta = viewport.worldDelta(forScreenDelta: drag.delta)
            return CanvasPoint(x: drag.startPos.x + delta.x, y: drag.startPos.y + delta.y)
        }
        return shownLayout.canvas.positions[nodeID]
            ?? StudioGraph.defaultPosition(
                for: nodeID,
                sources: preview.sources,
                pools: preview.pools,
                items: shownLayout.items,
                hoverPanels: shownLayout.hoverPanels
            )
    }

    private func currentContentBounds(in shownLayout: HubbarCore.Layout, preview: MenuContent) -> CGRect {
        var rect: CGRect?
        for id in nodeIDs(in: shownLayout, preview: preview) {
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

    /// Every node's canvas id, in drawing order.
    private func nodeIDs(in shownLayout: HubbarCore.Layout, preview: MenuContent) -> [String] {
        preview.sources.map { "source:\($0.id)" }
            + preview.pools.map { "pool:\($0.id)" }
            + shownLayout.items.map { "item:\($0.id)" }
            + shownLayout.hoverPanels.map { "hover:\($0.id)" }
    }

    private func addSource(_ kind: SourceConfig.Kind) {
        let id = "\(kind.rawValue)-\(UUID().uuidString.prefix(5).lowercased())"
        let source: SourceConfig = switch kind {
        case .cliProxy: .cliProxy(id: id, url: URL(string: "https://cliproxy.example.net")!)
        case .antigravity: .antigravity(id: id)
        case .machine: SourceConfig(id: id, kind: .machine, name: "New Machine", options: ["url": "http://localhost:9410"])
        case .cloudCredits: SourceConfig(id: id, kind: .cloudCredits, name: "OpenRouter", options: ["provider": "openrouter"])
        default: SourceConfig(id: id, kind: kind)
        }
        _ = actions.upsertSource?(source, [:])
        selection = .source(id)
    }

    /// Every node's frame in world coordinates, in drawing order.
    private func nodeFrames(in shownLayout: HubbarCore.Layout, preview: MenuContent) -> [(node: StudioNode, frame: CGRect)] {
        nodeIDs(in: shownLayout, preview: preview).compactMap { id in
            guard let node = StudioNode(id: id) else { return nil }
            let pos = position(for: id, in: shownLayout, preview: preview)
            let size = nodeSizes[id] ?? CGSize(width: estimatedWidth(for: id, in: shownLayout), height: 120)
            return (node, CGRect(x: pos.x, y: pos.y, width: size.width, height: size.height))
        }
    }

    private func wirePort(for nodeID: String, in shownLayout: HubbarCore.Layout, preview: MenuContent) -> WirePort {
        let node = StudioNode(id: nodeID)
        let verdict: Result<Void, StudioRefusal>? = if let drag = wireDrag, drag.target == node { drag.verdict } else { nil }
        return WirePort(
            space: Self.viewportSpace,
            changed: { value in
                guard let node else { return }
                let cursor = viewport.worldPoint(for: value.location)
                let point = CGPoint(x: cursor.x, y: cursor.y)
                let hit = StudioGraph.node(at: point, frames: nodeFrames(in: shownLayout, preview: preview))
                let target = hit == node ? nil : hit
                let verdict = target.map { target in
                    StudioLinks.connect(node, to: target, in: document, world: world).map { _ in () }
                }
                editor.notice = nil
                selection = nil
                wireDrag = WireDrag(
                    from: node,
                    start: outputPort(for: nodeID, in: shownLayout, preview: preview),
                    cursor: point,
                    target: target,
                    verdict: verdict
                )
            },
            ended: { _ in
                defer { wireDrag = nil }
                guard let drag = wireDrag, let target = drag.target else { return }
                if let next = apply(StudioLinks.connect(drag.from, to: target, in: document, world: world)),
                   let made = StudioLinks.links(in: next, world: world).first(where: { $0.from == drag.from && $0.to == target }) {
                    selection = .link(made.id)
                }
            },
            hoverVerdict: verdict
        )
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
            actions.deleteSource?(id)
        case let .pool(id):
            actions.deleteBudget?(id)
        case let .link(id):
            if let link = StudioLinks.links(in: document, world: world).first(where: { $0.id == id }) {
                unlink(link)
            }
            return
        case let .area(id):
            layout.canvas.removeArea(id)
        case let .note(id):
            layout.canvas.removeNote(id)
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
private struct CanvasPort: View {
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

private extension View {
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
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack {
                Text(source.kind.rawValue)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                Spacer()
                if accountCount > 0 {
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
        if case let .failed(msg) = health { return msg }
        if let url = source.url { return url.host() ?? url.absoluteString }
        if source.kind == .antigravity { return source.cliPath ?? "Local agy CLI (self-bookkeeping)" }
        return source.enabled ? "Ready" : "Paused"
    }
}

private struct PoolCanvasCard: View {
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

private struct MenuItemCanvasCard: View {
    let entry: MenuBarEntry
    let content: MenuContent
    @Binding var selection: StudioSelection?
    @Binding var activeTarget: SurfaceTarget?
    let draggingBlockID: String?
    let highlightedTarget: SurfaceTarget?
    let dragCallbacks: StudioDragCallbacks
    let rootSpace: String
    let portY: CGFloat
    let onAddColumn: () -> Void
    let onTogglePresentation: () -> Void
    let wire: WirePort

    @State private var activePage = 0

    var body: some View {
        let selected = selection == .menuItem(entry.id)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let clampedPage = min(max(activePage, 0), max(0, entry.columns.count - 1))
        let displayedCols: [(offset: Int, element: MenuColumn)] = if entry.presentation == .pages, !entry.columns.isEmpty {
            [(clampedPage, entry.columns[clampedPage])]
        } else {
            Array(entry.columns.enumerated())
        }
        let innerWidth = displayedCols.reduce(0.0) { $0 + max(240, $1.element.width) } + Double(max(0, displayedCols.count - 1)) * 12
        let menuBarTarget = SurfaceTarget.menuBar(itemID: entry.id)

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "menubar.rectangle").foregroundStyle(.secondary)
                Text(entry.name).font(.subheadline.weight(.semibold))
                Spacer()
                Button(action: onTogglePresentation) {
                    Label(entry.presentation == .columns ? "Columns" : "Swipe Pages", systemImage: entry.presentation == .columns ? "rectangle.split.2x1" : "rectangle.stack")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button(action: onAddColumn) {
                    Image(systemName: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Add a column or page")
            }

            HStack(spacing: 4) {
                ForEach(entry.menuBar) { block in
                    StudioBlockChip(
                        block: block,
                        target: menuBarTarget,
                        content: content,
                        selected: selection == .block(block.id),
                        lifted: draggingBlockID == block.id,
                        rootSpace: rootSpace,
                        dragCallbacks: dragCallbacks
                    ) {
                        selection = .block(block.id)
                        activeTarget = menuBarTarget
                    }
                }
                if entry.menuBar.isEmpty {
                    Text("Drag or click blocks to add to menu bar")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .frame(minWidth: 200, alignment: .leading)
            .background(
                (highlightedTarget == menuBarTarget ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.05)),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        (highlightedTarget == menuBarTarget || activeTarget == menuBarTarget) ? Color.accentColor : Color.clear,
                        lineWidth: 1.5
                    )
            )
            .reportTargetFrame(menuBarTarget, in: rootSpace)
            .onTapGesture {
                activeTarget = menuBarTarget
                selection = .menuItem(entry.id)
            }

            if entry.presentation == .pages, entry.columns.count > 1 {
                HStack(spacing: 4) {
                    ForEach(Array(entry.columns.enumerated()), id: \.element.id) { index, column in
                        Button {
                            activePage = index
                            activeTarget = .column(itemID: entry.id, columnID: column.id)
                        } label: {
                            Text(column.title?.isEmpty == false ? column.title! : "Page \(index + 1)")
                                .font(.caption2.weight(index == clampedPage ? .semibold : .regular))
                                .foregroundStyle(index == clampedPage ? .primary : .secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(index == clampedPage ? Color.primary.opacity(0.12) : Color.clear))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(alignment: .top, spacing: 12) {
                ForEach(displayedCols, id: \.element.id) { index, column in
                    let colTarget = SurfaceTarget.column(itemID: entry.id, columnID: column.id)
                    let isDropHover = highlightedTarget == colTarget
                    VStack(alignment: .leading, spacing: 6) {
                        if entry.presentation == .columns, entry.columns.count > 1 {
                            Text(column.title?.isEmpty == false ? column.title! : "Column \(index + 1)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        let rows = BlockStack.rows(column.blocks)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.first?.id) { rowIndex, row in
                                if rowIndex > 0 { Divider().padding(.vertical, 6) }
                                HStack(alignment: .top, spacing: 4) {
                                    ForEach(row) { block in
                                        StudioBlockChip(
                                            block: block,
                                            target: colTarget,
                                            content: content,
                                            selected: selection == .block(block.id),
                                            lifted: draggingBlockID == block.id,
                                            rootSpace: rootSpace,
                                            dragCallbacks: dragCallbacks
                                        ) {
                                            selection = .block(block.id)
                                            activeTarget = colTarget
                                        }
                                    }
                                }
                                .fixedSize(horizontal: false, vertical: true)
                            }
                            if column.blocks.isEmpty {
                                Text("Drop blocks here or click in the palette")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .frame(maxWidth: .infinity, minHeight: 72)
                            }
                        }
                        .padding(10)
                        .frame(width: CGFloat(max(240, column.width)))
                        .background(
                            (isDropHover ? Color.accentColor.opacity(0.07) : Color.primary.opacity(0.03)),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(
                                    (isDropHover || activeTarget == colTarget) ? Color.accentColor : Color.primary.opacity(0.07),
                                    lineWidth: (isDropHover || activeTarget == colTarget) ? 1.5 : 1
                                )
                        )
                        .reportTargetFrame(colTarget, in: rootSpace)
                        .onTapGesture {
                            activeTarget = colTarget
                            selection = .menuItem(entry.id)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: CGFloat(innerWidth) + 28, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: shape)
        .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: selected ? 2 : 1))
        .shadow(color: .black.opacity(selected ? 0.16 : 0.08), radius: selected ? 18 : 12, y: 6)
        .overlay(alignment: .topLeading) {
            CanvasPort(color: Palette.used).offset(x: -5, y: portY - 5)
        }
        .overlay(alignment: .topTrailing) {
            CanvasPort(color: Palette.series(1), wire: wire).offset(x: 5, y: portY - 5)
        }
        .wireTarget(wire)
        .contentShape(shape)
        .onTapGesture {
            selection = .menuItem(entry.id)
        }
    }
}

private struct HoverPanelCanvasCard: View {
    let panel: HoverPanelLayout
    let content: MenuContent
    @Binding var selection: StudioSelection?
    @Binding var activeTarget: SurfaceTarget?
    let draggingBlockID: String?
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
                                lifted: draggingBlockID == block.id,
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

private struct StudioBlockChip: View {
    let block: Block
    let target: SurfaceTarget
    let content: MenuContent
    let selected: Bool
    let lifted: Bool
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
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: StudioBlockFramesKey.self, value: [block.id: geometry.frame(in: .named(rootSpace))])
            }
        }
    }
}

private extension View {
    func reportTargetFrame(_ target: SurfaceTarget, in space: String) -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: StudioTargetFramesKey.self, value: [target: geometry.frame(in: .named(space))])
            }
        }
    }
}

/// Catches Command Z and Shift Command Z in the studio's window for the studio's own undo. A text
/// field being edited keeps the keys for its own undo. A key monitor reads the Shift key the press
/// really carries, which SwiftUI keyboard shortcuts on two buttons did not reliably do.
private struct StudioUndoKeys: NSViewRepresentable {
    var undo: () -> Void
    var redo: () -> Void

    func makeNSView(context: Context) -> KeyView {
        let view = KeyView()
        view.undo = undo
        view.redo = redo
        return view
    }

    func updateNSView(_ nsView: KeyView, context: Context) {
        nsView.undo = undo
        nsView.redo = redo
    }

    static func dismantleNSView(_ nsView: KeyView, coordinator: ()) {
        nsView.teardown()
    }

    final class KeyView: NSView {
        var undo: (() -> Void)?
        var redo: (() -> Void)?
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
            }
            return nil
        }
    }
}
