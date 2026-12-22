import HubbarCore
import SwiftUI

/// Everything that lies on the canvas: areas, wires, boxes, notes and the open editor.
extension InfiniteCanvasStudio {
    func world(_ scene: StudioScene, wires: [StudioLink]) -> some View {
        ZStack(alignment: .topLeading) {
            areas(scene)
            StudioWires(links: wires, scene: scene, selection: selection, drags: drags)
            StudioWireClicks(links: wires, scene: scene, drags: drags) { select(.link($0.id)) }
            boxes(scene)
            notes(scene)
            openEditor(scene, wires: wires)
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
                    selected: selection == .source(source.id),
                    portY: StudioScene.portY(node),
                    onSelect: { selection = .source(source.id) },
                    wire: wirePort(for: node)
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
                    selection: $selection,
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
                    selection: $selection,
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
    private func box(_ node: StudioNode, in scene: StudioScene, @ViewBuilder card: () -> some View) -> some View {
        card()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { [measures] size in measures.sizes[node] = size }
            .findable(node.id)
            .placed(in: scene) { $0.origin(node) }
            .canvasDrag(minimum: 5, boxDrag(.moveNode(node)))
    }

    private func areas(_ scene: StudioScene) -> some View {
        ForEach(scene.layout.canvas.areas) { area in
            LiveArea(area: area, drags: drags) { area in
                CanvasAreaView(
                    area: area,
                    selected: selection == .area(area.id),
                    drag: boxDrag,
                    select: { select(.area(area.id)) },
                    commitTitle: { title in editCanvas { $0.setTitle(title, ofArea: area.id) } },
                    retint: { tint in editCanvas { $0.setTint(tint, ofArea: area.id) } },
                    remove: {
                        editCanvas { $0.removeArea(area.id) }
                        if selection == .area(area.id) { selection = nil }
                    }
                )
            }
        }
    }

    private func notes(_ scene: StudioScene) -> some View {
        ForEach(scene.layout.canvas.notes) { note in
            CanvasNoteView(
                note: note,
                selected: selection == .note(note.id),
                drag: boxDrag,
                select: { select(.note(note.id)) },
                commit: { text in editCanvas { $0.setText(text, ofNote: note.id) } }
            )
            .placed(in: scene) { scene in
                let note = scene.layout.canvas.notes.first { $0.id == note.id } ?? note
                return CGPoint(x: note.x, y: note.y)
            }
        }
    }

    private func select(_ next: StudioSelection) {
        editor.notice = nil
        selection = next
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
                    selection: $selection,
                    activeTarget: $activeTarget,
                    content: content.with(layout),
                    budgets: document.budgets,
                    editBudgets: editBudgets,
                    actions: actions,
                    links: wires,
                    unlink: unlink,
                    removeSource: removeSource
                )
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
