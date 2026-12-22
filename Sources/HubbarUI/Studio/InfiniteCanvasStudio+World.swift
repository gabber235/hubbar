import HubbarCore
import SwiftUI

/// Everything that lies on the canvas: areas, wires, boxes, notes and the open editor.
extension InfiniteCanvasStudio {
    func world(_ scene: StudioScene, wires: [StudioLink]) -> some View {
        ZStack(alignment: .topLeading) {
            areas(scene)
            StudioWires(links: wires, scene: scene, picked: pick.items, drags: drags)
            StudioWireClicks(links: wires, scene: scene, drags: drags) { click(.link($0.id)) }
            boxes(scene)
            notes(scene)
            openEditor(scene, wires: wires)
            PickingBox(drags: drags)
        }
        .onPreferenceChange(StudioBlockFramesKey.self) { [measures] frames in MainActor.assumeIsolated { measures.blocks = frames } }
        .onPreferenceChange(StudioTargetFramesKey.self) { [measures] frames in MainActor.assumeIsolated { measures.targets = frames } }
        .onPreferenceChange(StudioGhostFramesKey.self) { [measures] frames in MainActor.assumeIsolated { measures.ghosts = frames } }
        .environment(drags)
    }

    @ViewBuilder
    private func boxes(_ scene: StudioScene) -> some View {
        let content = scene.content
        ForEach(content.sources) { source in
            let node = StudioNode.source(source.id)
            box(node, in: scene) {
                SourceCanvasCard(
                    source: source,
                    health: content.sourceHealth[source.id] ?? .idle,
                    accountCount: content.accounts.filter { $0.sourceID == source.id }.count,
                    machine: content.machines.first { $0.id == source.id },
                    credit: content.credits.first { $0.sourceID == source.id },
                    stale: content.staleWords(for: source.id),
                    selected: pick.contains(.source(source.id)),
                    portY: StudioScene.portY(node),
                    onSelect: { click(.source(source.id)) },
                    wire: wirePort(for: node),
                    tryAgain: refresh,
                    openSettings: { fix(source.id) }
                )
            }
        }
        ForEach(scene.pools) { pool in
            let node = StudioNode.pool(pool.id)
            box(node, in: scene) { poolCard(pool, scene) }
                // The open card draws above every other box, so its editor is never covered.
                .zIndex(selection == .pool(pool.id) && scene.budgets.budget(pool.id) != nil ? 10 : 0)
        }
        ForEach(scene.layout.items) { entry in
            let node = StudioNode.item(entry.id)
            box(node, in: scene) {
                MenuItemCanvasCard(
                    entry: entry,
                    content: content,
                    pick: pick,
                    click: click,
                    activeTarget: $activeTarget,
                    drag: drags.block,
                    highlightedTarget: drags.block?.dropTarget?.target,
                    ghostHot: drags.ghost == entry.id,
                    dragCallbacks: blockDragCallbacks,
                    rootSpace: StudioSpace.world,
                    portY: StudioScene.portY(node),
                    edit: menuCardEdits(for: entry.id),
                    wire: wirePort(for: node)
                )
            }
        }
        ForEach(scene.layout.hoverPanels) { panel in
            let node = StudioNode.hover(panel.id)
            box(node, in: scene) {
                HoverPanelCanvasCard(
                    panel: panel,
                    content: content,
                    pick: pick,
                    click: click,
                    activeTarget: $activeTarget,
                    drag: drags.block,
                    highlightedTarget: drags.block?.dropTarget?.target,
                    dragCallbacks: blockDragCallbacks,
                    rootSpace: StudioSpace.world,
                    portY: StudioScene.portY(node),
                    wire: wirePort(for: node),
                    openLibrary: openLibrary
                )
            }
        }
    }

    /// A card in its place, measured and draggable.
    ///
    /// Picking something changes what the whole canvas is given. A card is drawn again only when what
    /// it shows changed, or the picked part of it.
    private func box(_ node: StudioNode, in scene: StudioScene, @ViewBuilder card: @escaping () -> some View) -> some View {
        KeptCard(shows: CardLook(node, in: scene, pick: pick, activeTarget: activeTarget), card: card)
            .equatable()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { [measures] size in measures.sizes[node] = size }
            .findable(node.id)
            .picked(pick.contains(StudioSelection(node)))
            .placed(in: scene) { $0.origin(node) }
            .canvasDrag(minimum: 5, boxDrag(.moveNode(node)))
    }

    private func areas(_ scene: StudioScene) -> some View {
        ForEach(scene.layout.canvas.areas) { area in
            LiveArea(area: area, drags: drags) { area in
                CanvasAreaView(
                    area: area,
                    selected: pick.contains(.area(area.id)),
                    open: selection == .area(area.id),
                    drag: boxDrag,
                    select: { click(.area(area.id)) },
                    rename: { selection = .area(area.id) },
                    close: { if selection == .area(area.id) { pick = .one(.area(area.id)) } },
                    commitTitle: { title in editCanvas { $0.setTitle(title, ofArea: area.id) } }
                )
            }
        }
    }

    private func notes(_ scene: StudioScene) -> some View {
        ForEach(scene.layout.canvas.notes) { note in
            CanvasNoteView(
                note: note,
                selected: pick.contains(.note(note.id)),
                open: selection == .note(note.id),
                drag: boxDrag,
                select: { click(.note(note.id)) },
                commit: { text in editCanvas { $0.setText(text, ofNote: note.id) } }
            )
            .placed(in: scene) { scene in
                let note = scene.layout.canvas.notes.first { $0.id == note.id } ?? note
                return CGPoint(x: note.x, y: note.y)
            }
        }
    }

    /// Applies a finished edit or a single action to the canvas as an undo step of its own, so it
    /// never joins a change made a moment before or after it.
    func editCanvas(_ change: (inout CanvasLayout) -> Void) {
        var canvas = layout.canvas
        change(&canvas)
        guard canvas != layout.canvas else { return }
        editor.separateNextChange()
        layout.canvas = canvas
    }

    /// Saves where the canvas looks as a view.
    func saveView() {
        editCanvas { _ = $0.saveView(camera.destination.camera) }
    }

    // MARK: The open editor

    /// The selection's editor, opened in place: beside the box it edits, beside the box that holds
    /// a selected block, or at the middle of a selected wire. It lies on the canvas, so what it
    /// edits stays in view next to it.
    @ViewBuilder
    private func openEditor(_ scene: StudioScene, wires: [StudioLink]) -> some View {
        if scene.editorSpot(for: selection, wires: wires, width: 1) != nil {
            EditorFrame(scene: scene, wires: wires, selection: selection, camera: camera, measures: measures) {
                StudioInspector(
                    layout: $layout,
                    selection: opened,
                    activeTarget: $activeTarget,
                    content: content.with(layout),
                    budgets: document.budgets,
                    editBudgets: editBudgets,
                    actions: actions,
                    links: wires,
                    unlink: unlink,
                    remove: removePicked
                )
                .environment(\.keyboardReach, true)
            }
            // Gone at once: closed by a drag, it would fade along with the drag's spring, and take the
            // clicks of what it covers long after it can be seen.
            .transition(.identity)
            // Above every box and wire, so nothing covers the editor.
            .zIndex(20)
        }
    }

    func revealEditor() {
        EditorFrame(scene: scene, wires: links(in: layout), selection: selection, camera: camera, measures: measures) { EmptyView() }.reveal(measures.editor)
    }
}

/// A card that is drawn again only when `shows` changed. What its buttons do is made once per
/// drawing, so it must read what the studio holds now rather than what it held then.
private struct KeptCard<Card: View>: View, Equatable {
    let shows: CardLook
    @ViewBuilder let card: () -> Card

    var body: some View { card() }

    nonisolated static func == (one: KeptCard, other: KeptCard) -> Bool { one.shows == other.shows }
}

/// Everything a card on the canvas is drawn from, apart from the drag, which each card follows on
/// its own.
struct CardLook: Equatable {
    let content: MenuContent
    let budgets: [Config.Budget]
    /// The part of the pick that is in this card.
    let pick: StudioPick
    let activeTarget: SurfaceTarget?

    init(_ node: StudioNode, in scene: StudioScene, pick: StudioPick, activeTarget: SurfaceTarget?) {
        content = scene.shown
        budgets = scene.budgets
        let own = Set([StudioSelection(node)] + scene.blocks(of: StudioSelection(node)).map { .block($0) })
        self.pick = pick.keeping(own.contains)
        self.activeTarget = switch (activeTarget, node) {
        case let (.menuBar(id)?, .item(own)) where id == own: activeTarget
        case let (.column(id, _)?, .item(own)) where id == own: activeTarget
        case let (.hover(id)?, .hover(own)) where id == own: activeTarget
        default: nil
        }
    }
}

/// Holds the open editor in its place, at a size that can be read. A view of its own, because it
/// follows the zoom the canvas rests at, and the boxes must not be drawn again for that.
private struct EditorFrame<Content: View>: View {
    let scene: StudioScene
    let wires: [StudioLink]
    let selection: StudioSelection?
    let camera: StudioCamera
    let measures: StudioMeasures
    @ViewBuilder let content: Content

    private static var margin: CGFloat { 20 }

    var body: some View {
        let shape = Corner.shape(Corner.card)
        content
            .frame(width: width)
            .frame(maxHeight: height)
            .fixedSize(horizontal: false, vertical: true)
            .clipShape(shape)
            .findable("editor")
            .studioPanel()
            .readable(at: camera.restingZoom)
            // A click beside a control stays in the editor, rather than reaching the canvas.
            .contentShape(shape)
            .onTapGesture {}
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                measures.editor = size
                reveal(size)
            }
            .onChange(of: selection) { reveal(measures.editor) }
            .placed(in: scene) { spot(in: $0) ?? .zero }
    }

    /// Slides the camera so the editor is in view, clear of the toolbar.
    func reveal(_ size: CGSize) {
        guard let spot = spot(in: scene) else { return }
        camera.reveal(CGRect(origin: spot, size: size), margin: Self.margin)
    }

    private func spot(in scene: StudioScene) -> CGPoint? {
        scene.editorSpot(for: selection, wires: wires, width: width * readableScale(at: camera.restingZoom))
    }

    /// What a wire says is one line, so its editor is small and the wire stays in view.
    private var width: CGFloat {
        if case .link = selection { 250 } else { 340 }
    }

    /// As tall as the canvas shows, so an editor is only cut where the window is.
    private var height: CGFloat {
        let shown = (camera.room.height - 2 * Self.margin) / camera.restingZoom / readableScale(at: camera.restingZoom)
        return min(900, max(360, shown))
    }
}

/// The box drawn around things to pick them.
private struct PickingBox: View {
    let drags: StudioDrags

    var body: some View {
        if let box = drags.box {
            Rectangle()
                .fill(Color.accentColor.opacity(0.08))
                .overlay(Rectangle().strokeBorder(Color.accentColor, lineWidth: 1.5))
                .frame(width: box.width, height: box.height)
                .offset(x: box.minX, y: box.minY)
                .allowsHitTesting(false)
        }
    }
}

/// An area as a drag leaves it, in its place.
private struct LiveArea<Content: View>: View {
    let area: CanvasArea
    let drags: StudioDrags
    @ViewBuilder let content: (CanvasArea) -> Content

    var body: some View {
        let live = drags.canvas?.areas.first { $0.id == area.id } ?? area
        content(live).offset(x: live.x, y: live.y)
    }
}
