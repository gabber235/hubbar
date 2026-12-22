import HubbarCore
import SwiftUI

/// What floats over the canvas along its bottom edge, and the block that follows the pointer.
extension InfiniteCanvasStudio {
    /// The one bar along the bottom: take back, make, find, go somewhere, zoom. In a narrow window
    /// the places to go fold into a menu.
    func dock(_ scene: StudioScene) -> some View {
        // One bar that folds, rather than two of which the one that fits shows: on macOS 26 the
        // buttons of the shown one took no clicks.
        let names = scene.layout.canvas.views.map(\.name)
        let whole = measures.dock.flatMap { $0.names == names ? $0.width : nil } ?? 0
        let folded = whole > camera.size.width - 2 * Self.dockMargin
        return dockBar(scene, folded: folded)
            .background {
                // Measured anew for other names: as wide as the old ones, they would report no change.
                Color.clear
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                        if !folded { measures.dock = (names, width) }
                    }
                    .id(names)
            }
    }

    private func dockBar(_ scene: StudioScene, folded: Bool) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                IconButton("arrow.uturn.backward", "Undo (Command Z)", size: 28) { undoStep() }.disabled(!editor.history.canUndo)
                IconButton("arrow.uturn.forward", "Redo (Shift Command Z)", size: 28) { redoStep() }.disabled(!editor.history.canRedo)
            }
            separator
            Button { toggleAddMenu() } label: { Label("Add", systemImage: "plus") }
                .buttonStyle(.studio(.primary))
                .help("Add anything (Command N)")
            Button { toggleCommands() } label: { Label("Find", systemImage: "magnifyingglass") }
                .buttonStyle(.studio(.quiet))
                .help("Find a box or do anything (Command K)")
            Button { arrange() } label: { Label("Arrange", systemImage: "rectangle.3.group") }
                .buttonStyle(.studio(.quiet))
                .help("Tidy every box, left to right by what feeds what")
            separator
            viewsStrip(scene, folded: folded)
            separator
            HStack(spacing: 0) {
                IconButton("minus", "Zoom out (Command minus)", size: 28) { camera.zoom(by: 1 / Self.zoomStep) }
                Button { showEverything() } label: { ZoomLabel(camera: camera) }
                    .buttonStyle(.plain)
                    .help("Show everything (Command 1)")
                IconButton("plus", "Zoom in (Command plus)", size: 28) { camera.zoom(by: Self.zoomStep) }
            }
        }
        .padding(6)
        .fixedSize()
        .studioPanel()
        .findable("dock")
    }

    private var separator: some View {
        Rectangle().fill(Ground.edge).frame(width: 1, height: 18).padding(.horizontal, 2)
    }

    /// How much one press zooms: every press looks like the same step, near or far.
    static let zoomStep: CGFloat = 1.2

    /// Where a dragged block can be dropped to remove it.
    func removeZoneView(hot: Bool) -> some View {
        Label("Drop here to remove", systemImage: "trash")
            .font(Scale.body.weight(.medium))
            .foregroundStyle(hot ? Color.white : Palette.out)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(hot ? Palette.out : Ground.raised, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.out.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: hot ? [] : [5, 4])))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(StudioSpace.root)) } action: { frame in
                measures.removeZone = frame.offsetBy(dx: 0, dy: -Self.liveBarHeight)
            }
            .transition(.opacity)
    }

    private func viewsStrip(_ scene: StudioScene, folded: Bool) -> some View {
        CanvasViewsStrip(
            views: scene.layout.canvas.views,
            camera: camera,
            everything: CanvasViewport.fit(bounds: scene.bounds, in: camera.room).camera,
            folded: folded,
            open: { camera.fly(to: CanvasViewport(camera: $0)) },
            save: saveView,
            rename: { id, name in editCanvas { $0.renameView(id, to: name) } },
            remove: { id in editCanvas { $0.removeView(id) } }
        )
    }
}

/// The zoom in percent. It reads the camera itself, so zooming draws only this again.
private struct ZoomLabel: View {
    let camera: StudioCamera

    var body: some View {
        Text("\(camera.percent)%")
            .font(Scale.body.monospacedDigit())
            .frame(width: 42, height: 28)
            .contentShape(Rectangle())
    }
}

/// The dragged block under the pointer, as large as it is on the canvas.
struct LiftedBlockOverlay: View {
    let drag: StudioBlockDrag
    let content: MenuContent
    let drags: StudioDrags

    var body: some View {
        let scale = drag.isNew ? 1 : drags.camera.restingZoom
        LiftedStudioBlock(drag: drag, content: content)
            .scaleEffect(scale, anchor: .topLeading)
            .offset(x: drags.pointer.x - drag.grabOffset.x * scale, y: drags.pointer.y - drag.grabOffset.y * scale)
            .allowsHitTesting(false)
    }
}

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
        let block = drag.shown(on: surface)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Group {
            if !BlockView.shows(block, content, on: surface) {
                NoNumbers(block: block, surface: surface).padding(8).frame(width: surface == .menuBar ? nil : max(140, drag.size.width))
            } else if surface == .menuBar {
                BlockFace(block: block, surface: surface, content: content)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
            } else {
                BlockFace(block: block, surface: surface, content: content)
                    .padding(8)
                    .frame(width: max(140, drag.size.width), alignment: .leading)
            }
        }
        .background { shape.fill(Ground.raised.shadow(.drop(color: .black.opacity(0.3), radius: 18, y: 10))) }
        .overlay(shape.strokeBorder(Color.accentColor, lineWidth: 1.5))
        .scaleEffect(1.03)
        .opacity(drag.dropTarget == nil && !drag.isNew ? 0.72 : 1)
    }
}
